#!/usr/bin/env node
"use strict";

const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const product = require("./lib/product");
const { binaryNames, packageInputs, NOTICE_NAME, withArtifactStage, verifySmoke } = require("./lib/publication");
const { acquireTarget } = require("./lib/target-lock");

const REPO_ROOT = path.resolve(__dirname, "..");
const VALID_OS = new Set(["macos", "win", "linux"]);
const VALID_ARCH = new Set(["arm64", "x64"]);

function fail(message) {
  throw new Error(message);
}

function hostOs() {
  switch (process.platform) {
    case "darwin":
      return "macos";
    case "win32":
      return "win";
    case "linux":
      return "linux";
    default:
      return process.platform;
  }
}

function hostArch() {
  // x64 Node.js runs emulated on Windows ARM64 and then reports x64. The
  // build itself happens in MSYS2 (CLANGARM64), so use the real CPU:
  // PROCESSOR_IDENTIFIER stays "ARMv8 ..." even inside emulated processes.
  if (process.platform === "win32" && /^ARM/i.test(process.env.PROCESSOR_IDENTIFIER || "")) {
    return "arm64";
  }
  const arch = os.arch();
  if (arch === "arm64") {
    return "arm64";
  }
  if (arch === "x64" || arch === "ia32") {
    return "x64";
  }
  return arch;
}

function binDir(targetOs, arch) {
  if (product.libmpv) return path.join(REPO_ROOT, "bin", "libmpv", targetOs, arch);
  return path.join(REPO_ROOT, "bin", targetOs, arch);
}

function parseArgs(argv) {
  const parsed = {
    command: "",
    os: "",
    arch: "",
    useHardcoded: false,
  };

  const rest = [...argv];
  parsed.command = rest.shift() || "";
  if (parsed.command === "--help" || parsed.command === "-h") {
    parsed.command = "help";
  }

  while (rest.length > 0) {
    const arg = rest.shift();
    if (arg === "--os") {
      parsed.os = rest.shift();
      if (!parsed.os || parsed.os.startsWith("-")) fail("--os requires a value.");
    } else if (arg === "--arch") {
      parsed.arch = rest.shift();
      if (!parsed.arch || parsed.arch.startsWith("-")) fail("--arch requires a value.");
    } else if (arg === "--use-hardcoded") {
      parsed.useHardcoded = true;
    } else if (arg === "--help" || arg === "-h") {
      parsed.command = "help";
    } else {
      fail(`Unknown argument: ${arg}`);
    }
  }

  return parsed;
}

function ffmpegReleaseVersion() {
  const releaseFile = path.join(REPO_ROOT, "ffmpeg_src", "RELEASE");
  if (!fileExists(releaseFile)) {
    fail("Missing ffmpeg_src/RELEASE.");
  }
  return fs.readFileSync(releaseFile, "utf8").trim();
}

function packageVersion() {
  return JSON.parse(fs.readFileSync(path.join(REPO_ROOT, "package.json"), "utf8")).version;
}

function assertReleaseVersion() {
  const ffmpegVersion = ffmpegReleaseVersion();
  const pkgVersion = packageVersion();
  if (ffmpegVersion !== pkgVersion) {
    fail(`package.json version (${pkgVersion}) must match ffmpeg_src/RELEASE (${ffmpegVersion}).`);
  }
  console.log(`🎬 Release version ${pkgVersion} (FFmpeg ${ffmpegVersion})`);
}

function printHelp() {
  console.log(`Usage: node scripts/cli.js <command> [--os macos|win|linux] [--arch arm64|x64] [--use-hardcoded]

Commands:
  build   Compile ffmpeg and ffprobe for one OS/arch, then pack a 7z
  pack    Create dist/ffmpeg_<os>_<arch>.7z from already-built binaries
  setup   Install local host tools (mac / Debian / Windows)
  reset   Remove repository src_cache, bin, work, and dist directories

When --os or --arch is omitted, the current machine is used.
`);
}

function resolveTarget(parsed) {
  const targetOs = parsed.os || hostOs();
  const arch = parsed.arch || hostArch();

  if (!VALID_OS.has(targetOs)) {
    fail(`Unsupported OS '${targetOs}'. Use macos, win, or linux.`);
  }
  if (!VALID_ARCH.has(arch)) {
    fail(`Unsupported arch '${arch}'. Use arm64 or x64.`);
  }

  return { os: targetOs, arch };
}

function assertHostCanBuild(targetOs, arch) {
  const currentOs = hostOs();
  const currentArch = hostArch();

  if (targetOs !== currentOs) {
    fail(`Cannot build ${targetOs}/${arch} on ${currentOs}/${currentArch}. Run this target on a native ${targetOs} machine.`);
  }

  if (targetOs === "macos" && arch === "x64" && currentArch === "arm64") {
    return "rosetta";
  }

  // Windows 11 on ARM runs x64 programs under its built-in emulation, so the
  // MSYS2 MINGW64 toolchain produces real x64 binaries there (slowly).
  if (targetOs === "win" && arch === "x64" && currentArch === "arm64") {
    console.log("↻ Building win/x64 on an arm64 PC: MINGW64 runs under Windows' x64 emulation.");
    return "native";
  }

  if (arch !== currentArch) {
    fail(`Cannot build ${targetOs}/${arch} on ${currentOs}/${currentArch}.`);
  }

  return "native";
}

function toMsysPath(windowsPath) {
  const resolved = path.resolve(windowsPath);
  const match = /^([A-Za-z]):[\\/](.*)$/.exec(resolved);
  if (!match) {
    return resolved.replace(/\\/g, "/");
  }
  return `/${match[1].toLowerCase()}/${match[2].replace(/\\/g, "/")}`;
}

function fileExists(candidate) {
  try {
    return fs.existsSync(candidate);
  } catch {
    return false;
  }
}

function msysBashCandidates() {
  return [
    process.env.MSYS2_BASH,
    process.env.MSYSTEM && process.env.SHELL,
    "C:\\msys64\\usr\\bin\\bash.exe",
    "D:\\msys64\\usr\\bin\\bash.exe",
    "C:\\tools\\msys64\\usr\\bin\\bash.exe",
  ].filter(Boolean);
}

function findMsysBash() {
  for (const candidate of msysBashCandidates()) {
    if (fileExists(candidate)) {
      return candidate;
    }
  }
  fail("MSYS2 bash was not found. Install MSYS2 from https://www.msys2.org/ or set MSYS2_BASH.");
}

function findSevenZip() {
  const names = process.platform === "win32"
    ? ["7z.exe", "7zz.exe", "7za.exe"]
    : ["7zz", "7z", "7za"];

  for (const name of names) {
    const result = spawnSync(name, ["--help"], { encoding: "utf8" });
    if (result.status === 0 || result.status === 1) {
      return name;
    }
  }

  const extra = [];
  if (process.platform === "win32") {
    // MSYS2's p7zip installs /usr/bin/7z as a shell script; the real binary
    // lives in usr\lib\p7zip.
    const msysRoots = ["C:\\msys64", "D:\\msys64", "C:\\tools\\msys64"];
    if (process.env.MSYS2_BASH) {
      msysRoots.unshift(path.resolve(path.dirname(process.env.MSYS2_BASH), "..", ".."));
    }
    extra.push(
      "C:\\Program Files\\7-Zip\\7z.exe",
      "C:\\Program Files (x86)\\7-Zip\\7z.exe",
      ...msysRoots.flatMap((root) => [
        path.join(root, "usr", "lib", "p7zip", "7z.exe"),
        path.join(root, "usr", "bin", "7z.exe"),
      ]),
    );
  }
  for (const candidate of extra) {
    if (fileExists(candidate)) {
      return candidate;
    }
  }

  fail("7-Zip CLI not found. Install 7zz/7z (Homebrew sevenzip, p7zip, or 7-Zip).");
}

function run(command, args, options = {}) {
  const result = spawnSync(command, args, {
    stdio: "inherit",
    cwd: REPO_ROOT,
    ...options,
  });
  if (result.error) {
    fail(result.error.message);
  }
  if (result.status !== 0) {
    const error = new Error(`${command} exited with ${result.status ?? result.signal}.`);
    error.exitCode = result.status ?? 1;
    throw error;
  }
}

function buildScriptPath(targetOs) {
  return path.join(REPO_ROOT, "scripts", targetOs === "macos" ? "macos" : targetOs === "linux" ? "linux" : "windows", "build.sh");
}

function resolveWorkRoot(targetOs) {
  const configured = process.env.WORK_ROOT;
  if (!configured) {
    return "";
  }
  return targetOs === "win" ? toMsysPath(configured) : configured;
}

function msysLaunchEnv(baseEnv, msystem) {
  const env = {
    ...baseEnv,
    MSYSTEM: msystem,
    CHERE_INVOKING: "1",
    MSYS2_PATH_TYPE: "minimal",
  };
  // Never hand bash SHELLOPTS/BASHOPTS via the environment: bash then keeps
  // them exported, so `set -euo pipefail` leaks nounset into every child
  // ./configure (`_as_can_reexec: unbound variable`). Scripts are LF-only
  // (.gitattributes), so igncr is not needed.
  delete env.SHELLOPTS;
  delete env.BASHOPTS;
  return env;
}

function runBuild(targetOs, arch, useHardcoded, mode, staging) {
  const workRoot = resolveWorkRoot(targetOs);
  const env = {
    ...process.env,
    FFMPEG_REPO_DIR: REPO_ROOT,
    FFMPEG_ARTIFACT_DIR: targetOs === "win" ? toMsysPath(staging) : staging,
    FFMPEG_BUILD_OS: targetOs,
    FFMPEG_BUILD_ARCH: arch,
    FFMPEG_USE_HARDCODED: useHardcoded ? "1" : "0",
  };
  if (workRoot) {
    env.WORK_ROOT = workRoot;
  }

  const script = buildScriptPath(targetOs);
  const extraArgs = useHardcoded ? ["--use-hardcoded"] : [];

  if (targetOs === "win") {
    const bash = findMsysBash();
    const msystem = arch === "arm64" ? "CLANGARM64" : "MINGW64";
    const repoMsys = toMsysPath(REPO_ROOT);
    run(bash, ["--login", "-c", 'cd -- "$1" && shift && exec bash "$@"',
      "ffmpeg-build", repoMsys, toMsysPath(script), ...extraArgs], {
      env: msysLaunchEnv({ ...env, FFMPEG_REPO_DIR: repoMsys }, msystem),
    });
    return;
  }

  if (mode === "rosetta") {
    const bash = findBash("x64");
    console.log(`↻ Running macOS x64 build under Rosetta (arch -x86_64 ${bash})...`);
    run("arch", ["-x86_64", bash, script, ...extraArgs], { env });
    return;
  }

  run(findBash(arch), [script, ...extraArgs], { env });
}

function findBash(targetArch) {
  if (process.platform === "darwin") {
    const candidates = targetArch === "x64"
      ? ["/usr/local/bin/bash", "/bin/bash"]
      : ["/opt/homebrew/bin/bash", "/usr/local/bin/bash", "/bin/bash"];
    for (const candidate of candidates) {
      if (fileExists(candidate)) {
        return candidate;
      }
    }
    return "/bin/bash";
  }
  return "bash";
}

function packOne(targetOs, arch, directory, publish) {
  const names = packageInputs(targetOs);
  for (const name of names) {
    const entry = fs.lstatSync(path.join(directory, name), { throwIfNoEntry: false });
    if (!entry?.isFile() || entry.size === 0) {
      if (name === NOTICE_NAME) fail(`Rebuild ${product.name} for ${targetOs}/${arch} to generate its ${NOTICE_NAME}.`);
      fail(`Missing, empty, or non-regular packaging input: ${path.join(directory, name)}`);
    }
  }

  const verifier = path.join(REPO_ROOT, "scripts", "verify-build-receipt.py");
  if (process.platform === "win32") {
    const msystem = hostArch() === "arm64" ? "CLANGARM64" : "MINGW64";
    run(findMsysBash(), ["--login", "-c", 'exec python3 "$@"', "verify-notices",
      toMsysPath(verifier), toMsysPath(directory), product.name, targetOs, arch],
      { env: msysLaunchEnv(process.env, msystem) });
  } else {
    run("python3", [verifier, directory, product.name, targetOs, arch]);
  }
  const distDir = path.join(REPO_ROOT, "dist");
  fs.mkdirSync(distDir, { recursive: true });
  const archive = path.join(distDir, product.archiveName(targetOs, arch));

  const sevenZip = findSevenZip();
  const env = { ...process.env };
  const p7zip = /^(.*)[\\/]usr[\\/]lib[\\/]p7zip[\\/]7z\.exe$/i.exec(sevenZip);
  if (p7zip) {
    // MSYS2's 7z.exe needs msys-2.0.dll and friends from <root>\usr\bin.
    const pathKey = Object.keys(env).find((key) => key.toUpperCase() === "PATH") || "PATH";
    env[pathKey] = `${path.join(p7zip[1], "usr", "bin")}${path.delimiter}${env[pathKey] || ""}`;
  }
  const stage = fs.mkdtempSync(path.join(distDir, ".pack-"));
  const candidate = path.join(stage, path.basename(archive));
  try {
    const noticeDir = path.join(stage, "notices");
    fs.mkdirSync(noticeDir);
    const notices = ["DISTRIBUTION.md", product.libmpv ? "ffmpeg_src/COPYING.LGPLv2.1" : "ffmpeg_src/COPYING.GPLv2"];
    if (product.libmpv) notices.push("libmpv/Copyright");
    for (const source of notices) {
      fs.copyFileSync(path.join(REPO_ROOT, source), path.join(noticeDir, path.basename(source)));
    }
    // Native 7-Zip can select an ARM64 filter that MSYS2 p7zip cannot extract.
    const archiveOptions = product.libmpv || (targetOs === "win" && arch === "arm64") ? ["-mf=off"] : [];
    const operations = [
      [directory, ["a", "-t7z", "-mx=9", ...archiveOptions, candidate, ...names]],
      [noticeDir, ["a", "-t7z", "-mx=9", ...archiveOptions, candidate, ...notices.map((file) => path.basename(file))]],
      [stage, ["t", candidate]],
    ];
    for (const [cwd, args] of operations) {
      const result = spawnSync(sevenZip, args, { cwd, env, stdio: "inherit" });
      if (result.error || result.status !== 0) {
        throw result.error || new Error(`7-Zip failed during ${args[0]} (status ${result.status ?? result.signal}).`);
      }
    }
    if (publish) publish(candidate, archive);
    else fs.renameSync(candidate, archive);
  } finally {
    fs.rmSync(stage, { recursive: true, force: true });
  }
  console.log(`📦 Wrote ${path.relative(REPO_ROOT, archive)}`);
}

function buildAndPublish(target, mode, useHardcoded, directory) {
  withArtifactStage(target.os, directory, (stage, publish) => {
    runBuild(target.os, target.arch, useHardcoded, mode, stage);
    packOne(target.os, target.arch, stage, (candidate, archive) => {
      if (target.os === "macos" && process.env.FFMPEG_SMOKE_RECEIPT) {
        verifySmoke(candidate, () => run("/bin/bash", [product.smokeScript, target.os, target.arch], {
          env: { ...process.env, FFMPEG_SMOKE_ARCHIVE: candidate, FFMPEG_SMOKE_BIN: stage },
        }));
      }
      publish(candidate, archive);
    });
  });
}

function packExisting(target) {
  const lock = acquireTarget(REPO_ROOT, target.os, target.arch);
  try {
    packOne(target.os, target.arch, lock.dir);
  } finally {
    lock.release();
  }
}

function discoveredTargets() {
  const targets = [];
  for (const targetOs of VALID_OS) {
    for (const arch of VALID_ARCH) {
      const names = binaryNames(targetOs);
      if (names.every((name) => fileExists(path.join(binDir(targetOs, arch), name)))) {
        targets.push({ os: targetOs, arch });
      }
    }
  }
  return targets;
}

function setupFlavor(parsed) {
  if (parsed.os === "macos") {
    return "mac";
  }
  if (parsed.os === "linux") {
    return "deb";
  }
  if (parsed.os === "win") {
    return "win";
  }
  switch (hostOs()) {
    case "macos":
      return "mac";
    case "linux":
      return "deb";
    case "win":
      return "win";
    default:
      fail(`No setup script for ${hostOs()}.`);
  }
}

function runSetup(parsed) {
  const flavor = setupFlavor(parsed);
  const expectedHost = flavor === "mac" ? "macos" : flavor === "deb" ? "linux" : "win";
  if (hostOs() !== expectedHost) {
    fail(`npm run setup:${flavor} must run on ${expectedHost} (this machine is ${hostOs()}).`);
  }

  const script = path.join(REPO_ROOT, "scripts", "setup", `${flavor}.sh`);
  if (flavor === "win") {
    const bash = findMsysBash();
    const arch = parsed.arch || hostArch();
    if (!VALID_ARCH.has(arch)) fail(`Unsupported Windows setup architecture: ${arch}`);
    assertHostCanBuild("win", arch);
    const msystem = arch === "arm64" ? "CLANGARM64" : "MINGW64";
    const scriptMsys = toMsysPath(script);
    const repoMsys = toMsysPath(REPO_ROOT);
    run(bash, ["--login", "-c", 'cd -- "$1" && exec bash "$2"', "ffmpeg-setup", repoMsys, scriptMsys], {
      env: msysLaunchEnv(process.env, msystem),
    });
    const choco = spawnSync("choco", ["install", "7zip", "-y"], { stdio: "inherit" });
    if (choco.status !== 0) {
      console.log("ℹ️  7-Zip via Chocolatey was skipped. Install 7-Zip if npm run pack cannot find 7z.");
    }
    return;
  }

  run(findBash(hostArch()), [script]);
}

function resetRepo() {
  for (const directory of ["src_cache", "bin", "work", "dist"]) {
    const full = path.join(REPO_ROOT, directory);
    if (fileExists(full)) {
      console.log(`🗑️ Removing ${directory}/...`);
      fs.rmSync(full, { recursive: true, force: true });
    }
  }

  console.log("✨ Repository reset complete!");
}

function main() {
  const parsed = parseArgs(process.argv.slice(2));
  if (!parsed.command || parsed.command === "help") {
    printHelp();
    process.exit(parsed.command ? 0 : 2);
  }

  if (parsed.command === "setup") {
    runSetup(parsed);
    return;
  }

  if (parsed.command === "reset") {
    resetRepo();
    return;
  }

  if (parsed.command === "pack") {
    if (parsed.os || parsed.arch) {
      const target = resolveTarget(parsed);
      packExisting(target);
      return;
    }
    const targets = discoveredTargets();
    if (targets.length === 0) {
      fail("No built binaries found under bin/<os>/<arch>.");
    }
    for (const target of targets) {
      packExisting(target);
    }
    return;
  }

  if (parsed.command !== "build") {
    fail(`Unknown command '${parsed.command}'.`);
  }

  const target = resolveTarget(parsed);
  const mode = assertHostCanBuild(target.os, target.arch);

  if (!fileExists(path.join(REPO_ROOT, "ffmpeg_src", "configure"))) {
    fail("Missing ./ffmpeg_src. Clone or vendor FFmpeg there first.");
  }
  assertReleaseVersion();

  const lock = acquireTarget(REPO_ROOT, target.os, target.arch);
  try {
    buildAndPublish(target, mode, parsed.useHardcoded, lock.dir);
  } finally {
    lock.release();
  }
}

try {
  main();
} catch (error) {
  console.error(`❌ ${error.message}`);
  process.exitCode = error.exitCode || 1;
}
