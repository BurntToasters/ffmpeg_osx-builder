#!/usr/bin/env node
"use strict";

const { spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const product = require("./lib/product");
const { withArtifactStage, verifySmoke } = require("./lib/publication");
const { acquireTarget } = require("./lib/target-lock");

const REPO_ROOT = path.resolve(__dirname, "..");
const DOCKERFILE_RELATIVE = "docker/dbuild.Dockerfile";
const ARCHES = ["arm64", "x64"];
const PLATFORMS = {
  arm64: "linux/arm64",
  x64: "linux/amd64",
};

function imageName(arch) {
  const hash = crypto.createHash("sha256");
  for (const relative of [DOCKERFILE_RELATIVE, "scripts/setup/deb.sh"]) {
    hash.update(relative);
    hash.update("\0");
    hash.update(fs.readFileSync(path.join(REPO_ROOT, relative)));
    hash.update("\0");
  }
  return `ffmpeg-osx-builder:dbuild-linux-${arch}-${hash.digest("hex").slice(0, 12)}`;
}

function fail(message) {
  throw new Error(message);
}

function usage() {
  console.log(`Usage:
  node scripts/dbuild-linux.js preflight
  node scripts/dbuild-linux.js build --arch arm64|x64 --jobs N [--use-hardcoded]

preflight builds/checks one local Ubuntu 24.04 image for each Linux platform and
then executes Node in both images. build runs the existing Linux npm build and
smoke test in the selected image; work and source-download caches persist in
target-specific Docker volumes while bin/ and dist/ stay on the host.
`);
}

function parseArgs(argv) {
  const args = [...argv];
  const command = args.shift() || "";
  if (command === "-h" || command === "--help") {
    return { command: "help" };
  }

  const parsed = {
    command,
    arch: "",
    jobs: "",
    useHardcoded: false,
  };

  while (args.length > 0) {
    const arg = args.shift();
    if (arg === "-h" || arg === "--help") {
      return { command: "help" };
    }
    if (arg === "--use-hardcoded") {
      parsed.useHardcoded = true;
      continue;
    }

    let name = arg;
    let value = "";
    const equals = arg.indexOf("=");
    if (equals >= 0) {
      name = arg.slice(0, equals);
      value = arg.slice(equals + 1);
    }

    if (name === "--arch" || name === "--jobs") {
      if (!value) {
        value = args.shift() || "";
      }
      if (!value || value.startsWith("--")) {
        fail(`${name} requires a value.`);
      }
      parsed[name === "--arch" ? "arch" : "jobs"] = value;
      continue;
    }

    fail(`Unknown argument: ${arg}`);
  }

  if (parsed.command === "preflight") {
    if (parsed.arch || parsed.jobs || parsed.useHardcoded) {
      fail("preflight does not accept build options.");
    }
    return parsed;
  }

  if (parsed.command !== "build") {
    fail(`Unknown command '${parsed.command}'.`);
  }
  if (!ARCHES.includes(parsed.arch)) {
    fail(`--arch must be arm64 or x64 (received '${parsed.arch || "nothing"}').`);
  }
  if (!/^[1-9]\d*$/.test(parsed.jobs)) {
    fail(`--jobs must be a positive integer (received '${parsed.jobs || "nothing"}').`);
  }
  const jobs = Number(parsed.jobs);
  if (!Number.isSafeInteger(jobs)) {
    fail(`--jobs is too large: ${parsed.jobs}.`);
  }
  parsed.jobs = jobs;
  return parsed;
}

function requireMacArm64() {
  if (process.platform !== "darwin" || !isArm64MacHost()) {
    fail(
      `Linux Docker builds must run from a macOS arm64 host (detected ${process.platform}/${os.arch()}).`,
    );
  }
}

function isArm64MacHost() {
  if (process.platform !== "darwin") {
    return false;
  }
  if (os.arch() === "arm64") {
    return true;
  }

  // A Node binary launched through Rosetta reports x64 even though Docker
  // Desktop is running on an Apple Silicon host.
  const result = spawnSync("sysctl", ["-in", "hw.optional.arm64"], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "ignore"],
  });
  return result.status === 0 && (result.stdout || "").trim() === "1";
}

function dockerResult(args) {
  return spawnSync("docker", args, {
    cwd: REPO_ROOT,
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
  });
}

function runDocker(args, label) {
  const result = spawnSync("docker", args, {
    cwd: REPO_ROOT,
    stdio: "inherit",
  });
  if (result.error) {
    fail(`Could not run Docker for ${label}: ${result.error.message}`);
  }
  if (result.status !== 0) {
    const status = result.status === null ? 1 : result.status;
    fail(`${label} failed with exit code ${status}.`);
  }
}

function imagePlatform(image) {
  const result = dockerResult([
    "image",
    "inspect",
    "--format",
    "{{.Os}}/{{.Architecture}}",
    image,
  ]);
  if (result.error || result.status !== 0) {
    return "";
  }
  return String(result.stdout || "").trim().split(/\r?\n/, 1)[0];
}

function ensureImage(arch) {
  const platform = PLATFORMS[arch];
  const image = imageName(arch);
  console.log(`🐳 Refreshing local ${platform} image ${image}...`);
  runDocker(
    [
      "build",
      "--pull",
      "--platform",
      platform,
      "--file",
      DOCKERFILE_RELATIVE,
      "--tag",
      image,
      ".",
    ],
    `Docker image build for ${platform}`,
  );

  const actual = imagePlatform(image);
  if (actual !== platform) {
    fail(`Docker image ${image} is ${actual || "unavailable"}; expected ${platform}.`);
  }
}

function checkDockerDaemon() {
  console.log("🐳 Checking the Docker daemon...");
  runDocker(["info", "--format", "{{.ServerVersion}}"], "Docker daemon check");
}

function verifyImageExecution(arch) {
  const platform = PLATFORMS[arch];
  const image = imageName(arch);
  console.log(`🐳 Verifying ${platform} execution with ${image}...`);
  runDocker(
    ["run", "--rm", "--platform", platform, image, "node", "--version"],
    `Docker ${platform} execution check`,
  );
}

function runPreflight() {
  const dockerfile = path.join(REPO_ROOT, DOCKERFILE_RELATIVE);
  if (!fs.existsSync(dockerfile)) {
    fail(`Missing ${DOCKERFILE_RELATIVE}.`);
  }

  checkDockerDaemon();

  for (const arch of ARCHES) {
    ensureImage(arch);
    verifyImageExecution(arch);
  }

  console.log("✅ Docker preflight passed for linux/arm64 and linux/amd64.");
}

function volumeName(arch, kind) {
  return `ffmpeg-osx-builder-dbuild-linux-${arch}-${kind}`;
}

function mountArgs(arch, stage, binaries) {
  const sources = [
    "package.json", "DISTRIBUTION.md", "scripts", "ffmpeg_src", "verify-source-archive.py",
    "source-checksums.sha256", "source-git-locks.txt",
    ...(product.libmpv ? ["libmpv"] : []),
  ];
  const bin = path.posix.join("bin", ...(product.libmpv ? ["libmpv"] : []), "linux", arch);
  // Dependency builds receive only their inputs and the published outputs.
  // Keep host Git metadata, .env, workspaces and unrelated files off the mount.
  const bind = (name, readOnly) => [
    "--volume", `${path.join(REPO_ROOT, name)}:/workspace/${name}${readOnly ? ":ro" : ""}`,
  ];
  return [
    ...sources.flatMap((name) => bind(name, true)),
    "--volume", `${binaries}:/workspace/${bin}`,
    "--volume", `${stage}:/workspace/dist`,
    "--mount",
    `type=volume,source=${volumeName(arch, "work")},target=/build`,
    "--mount",
    `type=volume,source=${volumeName(arch, "src-cache")},target=/workspace/src_cache`,
  ];
}

function envArgs(arch, jobs) {
  const values = {
    FFMPEG_REPO_DIR: "/workspace",
    FFMPEG_BUILD_OS: "linux",
    FFMPEG_BUILD_ARCH: arch,
    FFMPEG_BUILD_JOBS: String(jobs),
    FFMPEG_REUSE_DEPS: "1",
    FFMPEG_FORCE_DISK: "1",
    FFMPEG_SRC_CACHE: "/workspace/src_cache",
    WORK_ROOT: product.libmpv ? "/build/libmpv" : "/build",
    DBUILD_PRODUCT: product.name,
  };
  return Object.entries(values).flatMap(([key, value]) => ["--env", `${key}=${value}`]);
}

function runBuild(parsed) {
  const dockerfile = path.join(REPO_ROOT, DOCKERFILE_RELATIVE);
  if (!fs.existsSync(dockerfile)) {
    fail(`Missing ${DOCKERFILE_RELATIVE}.`);
  }

  const { arch, jobs } = parsed;
  // The top-level dbuild preflight checks both platforms. Keep standalone
  // builds safe too, while checking only this target to avoid two concurrent
  // Linux builds racing to create the other platform's image.
  checkDockerDaemon();
  ensureImage(arch);
  verifyImageExecution(arch);

  const platform = PLATFORMS[arch];
  const image = imageName(arch);
  const dist = path.join(REPO_ROOT, "dist");
  fs.mkdirSync(dist, { recursive: true });
  const lock = acquireTarget(REPO_ROOT, "linux", arch);
  let stage;
  try {
    stage = fs.mkdtempSync(path.join(dist, ".linux-pack-"));
    withArtifactStage("linux", lock.dir, (binaries, publish) => {
      const common = [
        "run",
        "--rm",
        "--platform",
        platform,
        ...mountArgs(arch, stage, binaries),
        ...envArgs(arch, jobs),
        image,
      ];

      const npmArgs = ["npm", "run", `build:linux:${arch}`];
      if (parsed.useHardcoded) {
        npmArgs.push("--", "--use-hardcoded");
      }
      console.log(`🔨 Building Linux ${arch} with ${jobs} job(s)...`);
      runDocker([...common, ...npmArgs], `Linux ${arch} build`);

      const name = product.archiveName("linux", arch);
      const archive = path.join(stage, name);
      const entry = fs.lstatSync(archive, { throwIfNoEntry: false });
      if (!entry?.isFile() || entry.size === 0) {
        fail(`Build completed but the host archive is missing or empty: ${archive}`);
      }
      console.log(`🧪 Running the Linux ${arch} smoke test...`);
      verifySmoke(archive, () => runDocker(
        [...common, "bash", product.smokeScript, "linux", arch],
        `Linux ${arch} smoke test`,
      ));
      publish(archive, path.join(dist, name));
      console.log(`📦 Host archive ready: dist/${name}`);
    });
  } finally {
    try {
      if (stage) fs.rmSync(stage, { recursive: true, force: true });
    } finally {
      lock.release();
    }
  }
}

function main() {
  const parsed = parseArgs(process.argv.slice(2));
  if (parsed.command === "help") {
    usage();
    return;
  }
  requireMacArm64();
  if (parsed.command === "preflight") {
    runPreflight();
    return;
  }
  runBuild(parsed);
}

try {
  main();
} catch (error) {
  console.error(`❌ ${error.message}`);
  process.exitCode = 1;
}
