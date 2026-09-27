#!/usr/bin/env node
"use strict";

const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const REPO_ROOT = path.resolve(__dirname, "..");
const VALID_OS = new Set(["macos", "win", "linux"]);
const VALID_ARCH = new Set(["arm64", "x64"]);

function fail(message) {
  console.error(`❌ ${message}`);
  process.exit(1);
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

function archiveOsName(targetOs) {
  return targetOs === "macos" ? "macOS" : targetOs;
}

function archiveName(targetOs, arch) {
  return `ffmpeg_${archiveOsName(targetOs)}_${arch}.7z`;
}

function binDir(targetOs, arch) {
  return path.join(REPO_ROOT, "bin", targetOs, arch);
}

function binaryNames(targetOs) {
  if (targetOs === "win") {
    return ["ffmpeg.exe", "ffprobe.exe"];
  }
  return ["ffmpeg", "ffprobe"];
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
      parsed.os = rest.shift() || "";
    } else if (arg === "--arch") {
      parsed.arch = rest.shift() || "";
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
  reset   Remove src_cache, bin, work, dist, and eject a macOS ramdisk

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
    process.exit(result.status ?? 1);
  }
}

function buildScriptPath(targetOs) {
  return path.join(REPO_ROOT, "scripts", targetOs === "macos" ? "macos" : targetOs === "linux" ? "linux" : "windows", "build.sh");
}

function resolveWorkRoot(targetOs) {
  const configured = process.env.WORK_ROOT || (process.env.RUNNER_TEMP
    ? path.join(process.env.RUNNER_TEMP, "ffmpeg-build")
    : "");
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

function runBuild(targetOs, arch, useHardcoded, mode) {
  const workRoot = resolveWorkRoot(targetOs);
  const env = {
    ...process.env,
    FFMPEG_REPO_DIR: REPO_ROOT,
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
    const scriptMsys = toMsysPath(script);
    const command = [
      "set -euo pipefail",
      `cd '${repoMsys}'`,
      `export FFMPEG_REPO_DIR='${repoMsys}'`,
      `export FFMPEG_BUILD_OS='${targetOs}'`,
      `export FFMPEG_BUILD_ARCH='${arch}'`,
      `export FFMPEG_USE_HARDCODED='${useHardcoded ? "1" : "0"}'`,
      workRoot ? `export WORK_ROOT='${workRoot}'` : "true",
      `exec bash '${scriptMsys}'${useHardcoded ? " --use-hardcoded" : ""}`,
    ].join(" && ");

    run(bash, ["--login", "-c", command], {
      env: msysLaunchEnv(env, msystem),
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

function packOne(targetOs, arch) {
  const directory = binDir(targetOs, arch);
  const names = binaryNames(targetOs);
  for (const name of names) {
    if (!fileExists(path.join(directory, name))) {
      fail(`Missing ${name} in ${directory}`);
    }
  }

  const distDir = path.join(REPO_ROOT, "dist");
  fs.mkdirSync(distDir, { recursive: true });
  const archive = path.join(distDir, archiveName(targetOs, arch));
  if (fileExists(archive)) {
    fs.rmSync(archive);
  }

  const sevenZip = findSevenZip();
  const env = { ...process.env };
  const p7zip = /^(.*)[\\/]usr[\\/]lib[\\/]p7zip[\\/]7z\.exe$/i.exec(sevenZip);
  if (p7zip) {
    // MSYS2's 7z.exe needs msys-2.0.dll and friends from <root>\usr\bin.
    const pathKey = Object.keys(env).find((key) => key.toUpperCase() === "PATH") || "PATH";
    env[pathKey] = `${path.join(p7zip[1], "usr", "bin")}${path.delimiter}${env[pathKey] || ""}`;
  }
  run(sevenZip, ["a", "-t7z", "-mx=9", archive, ...names], { cwd: directory, env });
  console.log(`📦 Wrote ${path.relative(REPO_ROOT, archive)}`);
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
    const msystem = hostArch() === "arm64" ? "CLANGARM64" : "MINGW64";
    const scriptMsys = toMsysPath(script);
    const repoMsys = toMsysPath(REPO_ROOT);
    run(bash, ["--login", "-c", `cd '${repoMsys}' && exec bash '${scriptMsys}'`], {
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

  if (process.platform === "darwin") {
    for (const volume of ["tempdisk", "tempdisk-arm64", "tempdisk-x64"]) {
      const mount = `/Volumes/${volume}`;
      const mounted = spawnSync("sh", ["-c", `df | grep -q ${mount}`], { stdio: "ignore" });
      if (mounted.status === 0) {
        console.log(`⏏ Ejecting ${mount}...`);
        spawnSync("diskutil", ["eject", mount], { stdio: "inherit" });
      }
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
      packOne(target.os, target.arch);
      return;
    }
    const targets = discoveredTargets();
    if (targets.length === 0) {
      fail("No built binaries found under bin/<os>/<arch>.");
    }
    for (const target of targets) {
      packOne(target.os, target.arch);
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

  runBuild(target.os, target.arch, parsed.useHardcoded, mode);
  packOne(target.os, target.arch);
}

main();
