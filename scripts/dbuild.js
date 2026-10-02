#!/usr/bin/env node
"use strict";

const { spawn, spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { loadDbuildEnv } = require("./lib/dbuild-env");

const REPO_ROOT = path.resolve(__dirname, "..");
const DIST_DIR = path.join(REPO_ROOT, "dist");
const DBUILD_ROOT = path.join(REPO_ROOT, "work", "dbuild");
const LOG_DIR = path.join(DBUILD_ROOT, "logs");

const WAVE_ONE = [
  { id: "macos-arm64", os: "macos", arch: "arm64" },
  { id: "macos-x64", os: "macos", arch: "x64" },
  { id: "linux-arm64", os: "linux", arch: "arm64" },
  { id: "linux-x64", os: "linux", arch: "x64" },
];

const WINDOWS_TARGETS = [
  { id: "win-arm64", os: "win", arch: "arm64" },
  { id: "win-x64", os: "win", arch: "x64" },
];

const ALL_TARGETS = [...WAVE_ONE, ...WINDOWS_TARGETS];

// These are the only outputs a dbuild run is allowed to remove. In
// particular, do not remove bin/, work/, or dist/ as a whole: dependency
// prefixes and source caches are deliberately persistent between runs.
const OLD_OUTPUTS = [
  "dist/ffmpeg_macOS_arm64.7z",
  "dist/ffmpeg_macOS_x64.7z",
  "dist/ffmpeg_linux_arm64.7z",
  "dist/ffmpeg_linux_x64.7z",
  "dist/ffmpeg_win_arm64.7z",
  "dist/ffmpeg_win_x64.7z",
  "dist/dbuild-report.json",
];

const PASSTHROUGH_ENV = [
  "DBUILD_WINDOWS_VM",
  "DBUILD_TRANSFER_HOST",
  "DBUILD_TRANSFER_GUEST",
];

function errorMessage(error) {
  if (error instanceof Error) {
    return error.message;
  }
  return String(error);
}

function fail(message) {
  throw new Error(message);
}

function parseArgs(argv) {
  const options = { useHardcoded: false };
  for (const arg of argv) {
    if (arg === "--use-hardcoded") {
      options.useHardcoded = true;
    } else if (arg === "--help" || arg === "-h") {
      options.help = true;
    } else {
      fail(`Unknown argument: ${arg}`);
    }
  }
  return options;
}

function printHelp() {
  console.log("Usage: npm run dbuild [-- --use-hardcoded]");
  console.log("Build all six native targets from an Apple Silicon macOS host.");
}

function fileExists(candidate) {
  try {
    return fs.existsSync(candidate);
  } catch {
    return false;
  }
}

function gitOutput(args) {
  const result = spawnSync("git", args, {
    cwd: REPO_ROOT,
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
  });
  if (result.error) {
    fail(`git ${args.join(" ")} failed: ${result.error.message}`);
  }
  if (result.status !== 0) {
    const detail = (result.stderr || "").trim();
    fail(`git ${args.join(" ")} failed${detail ? `: ${detail}` : ""}`);
  }
  return (result.stdout || "").trim();
}

function currentCommit() {
  return gitOutput(["rev-parse", "HEAD"]);
}

function assertCleanWorktree() {
  const status = gitOutput(["status", "--porcelain=v1", "--untracked-files=all"]);
  if (status) {
    fail("dbuild requires a clean, committed worktree. Commit or stash all changes first.");
  }
}

function releaseVersion() {
  const releasePath = path.join(REPO_ROOT, "ffmpeg_src", "RELEASE");
  const packagePath = path.join(REPO_ROOT, "package.json");
  if (!fileExists(releasePath)) {
    fail("Missing ffmpeg_src/RELEASE.");
  }
  if (!fileExists(packagePath)) {
    fail("Missing package.json.");
  }
  let packageJson;
  try {
    packageJson = JSON.parse(fs.readFileSync(packagePath, "utf8"));
  } catch (error) {
    fail(`Unable to read package.json: ${errorMessage(error)}`);
  }
  const ffmpegVersion = fs.readFileSync(releasePath, "utf8").trim();
  const packageVersion = typeof packageJson.version === "string" ? packageJson.version : "";
  if (!ffmpegVersion || !packageVersion || ffmpegVersion !== packageVersion) {
    fail(`package.json version (${packageVersion || "missing"}) must match ffmpeg_src/RELEASE (${ffmpegVersion || "missing"}).`);
  }
  return packageVersion;
}

function assertSourceTree() {
  if (!fileExists(path.join(REPO_ROOT, "ffmpeg_src", "configure"))) {
    fail("Missing ffmpeg_src/configure.");
  }
}

function isArm64Host() {
  // Keep the orchestrator itself native. The Linux helper uses the same
  // check, and running this script through Rosetta would make its Docker and
  // VM preflights report a different architecture than the coordinator.
  return process.platform === "darwin" && process.arch === "arm64";
}

function assertMacArm64Host() {
  if (!isArm64Host()) {
    fail("dbuild must run on an arm64 macOS host.");
  }
}

function executableWorks(command, args = ["--version"], acceptedStatuses = [0]) {
  const result = spawnSync(command, args, {
    cwd: REPO_ROOT,
    stdio: "ignore",
  });
  return !result.error && acceptedStatuses.includes(result.status);
}

function assertMacTools() {
  const required = [
    "bash",
    "clang",
    "git",
    "curl",
    "cmake",
    "nasm",
    "autoconf",
    "automake",
    "make",
    "perl",
    "tar",
    "pkg-config",
    "python3",
    "gperf",
  ];
  const missing = required.filter((command) => !executableWorks(command));
  if (!executableWorks("glibtoolize") && !executableWorks("libtoolize")) {
    missing.push("glibtoolize/libtoolize");
  }
  if (!executableWorks("otool", ["-L", "/usr/bin/true"])) {
    missing.push("otool");
  }
  if (!["7zz", "7z", "7za"].some((command) => executableWorks(command, ["--help"], [0, 1]))) {
    missing.push("7zz/7z");
  }
  if (missing.length > 0) {
    fail(`Missing macOS host tools: ${missing.join(", ")}`);
  }
}

function assertRosetta() {
  const result = spawnSync("arch", ["-x86_64", "/usr/bin/true"], {
    cwd: REPO_ROOT,
    stdio: "ignore",
  });
  if (result.error || result.status !== 0) {
    fail("Rosetta is required for the macOS x64 build (arch -x86_64 failed).");
  }
}

function deleteKnownOutputs() {
  for (const relativePath of OLD_OUTPUTS) {
    const absolutePath = path.join(REPO_ROOT, relativePath);
    if (!fileExists(absolutePath)) {
      continue;
    }
    const stat = fs.lstatSync(absolutePath);
    if (!stat.isFile()) {
      fail(`Refusing to remove non-file output: ${relativePath}`);
    }
    fs.rmSync(absolutePath, { force: true });
  }
}

function positiveInteger(name, value) {
  if (!/^[1-9][0-9]*$/.test(String(value))) {
    fail(`${name} must be a positive integer (got '${value}').`);
  }
  const numeric = Number(value);
  if (!Number.isSafeInteger(numeric)) {
    fail(`${name} is too large: ${value}.`);
  }
  return numeric;
}

function buildJobs() {
  if (process.env.DBUILD_JOBS_PER_TARGET !== undefined) {
    return positiveInteger("DBUILD_JOBS_PER_TARGET", process.env.DBUILD_JOBS_PER_TARGET);
  }
  if (process.env.FFMPEG_BUILD_JOBS !== undefined) {
    return positiveInteger("FFMPEG_BUILD_JOBS", process.env.FFMPEG_BUILD_JOBS);
  }
  const logicalCpus = Math.max(1, os.cpus().length);
  return Math.max(1, Math.floor((logicalCpus - 2) / 4));
}

function archiveName(target) {
  const osName = target.os === "macos" ? "macOS" : target.os;
  return `ffmpeg_${osName}_${target.arch}.7z`;
}

function archivePath(target) {
  return path.join(DIST_DIR, archiveName(target));
}

function relativePath(candidate) {
  return path.relative(REPO_ROOT, candidate).split(path.sep).join("/");
}

function targetWorkRoot(target, workBase) {
  return path.join(workBase, target.id);
}

function targetSourceCache(target, cacheBase) {
  return path.join(cacheBase, target.id);
}

function targetEnvironment(target, jobs, workBase, cacheBase) {
  const environment = {
    ...process.env,
    FFMPEG_REUSE_DEPS: "1",
    FFMPEG_BUILD_JOBS: String(jobs),
    FFMPEG_REPO_DIR: REPO_ROOT,
    WORK_ROOT: targetWorkRoot(target, workBase),
    FFMPEG_SRC_CACHE: targetSourceCache(target, cacheBase),
  };
  for (const name of PASSTHROUGH_ENV) {
    if (process.env[name] !== undefined) {
      environment[name] = process.env[name];
    }
  }
  if (target.os === "macos") {
    // Explicitly disable the optional ramdisk path. Each architecture needs a
    // stable prefix/cache directory that survives a later dbuild invocation.
    environment.FFMPEG_FORCE_DISK = "1";
  }
  return environment;
}

function lineForwarder(stream, label, destinations, logStreams) {
  if (!stream) {
    return Promise.resolve();
  }
  stream.setEncoding("utf8");
  return new Promise((resolve) => {
    let pending = "";
    const writeLine = (line) => {
      const rendered = `[${label}] ${line}`;
      const output = `${rendered}\n`;
      for (const logStream of logStreams) {
        logStream.write(output);
      }
      for (const destination of destinations) {
        destination.write(output);
      }
    };
    stream.on("data", (chunk) => {
      pending += chunk;
      const lines = pending.split(/\r?\n/);
      pending = lines.pop() || "";
      for (const line of lines) {
        writeLine(line);
      }
    });
    stream.on("end", () => {
      if (pending) {
        writeLine(pending);
      }
      resolve();
    });
  });
}

function runLogged(label, command, args, options = {}) {
  const logNames = options.logNames || [`${label}.log`];
  fs.mkdirSync(LOG_DIR, { recursive: true });
  const logStreams = logNames.map((name) => fs.createWriteStream(path.join(LOG_DIR, name), { flags: "w" }));
  let child;
  try {
    child = spawn(command, args, {
      cwd: REPO_ROOT,
      env: options.env || process.env,
      stdio: ["ignore", "pipe", "pipe"],
    });
  } catch (error) {
    for (const stream of logStreams) {
      stream.end();
    }
    return Promise.resolve({ code: null, signal: null, error });
  }

  const stdoutDone = lineForwarder(child.stdout, label, [process.stdout], logStreams);
  const stderrDone = lineForwarder(child.stderr, label, [process.stderr], logStreams);

  return new Promise((resolve) => {
    let spawnError = null;
    child.once("error", (error) => {
      spawnError = error;
    });
    child.once("close", async (code, signal) => {
      await Promise.all([stdoutDone, stderrDone]);
      await Promise.all(logStreams.map((stream) => new Promise((done) => stream.end(done))));
      resolve({ code, signal, error: spawnError });
    });
  });
}

function processResultMessage(result) {
  if (result.error) {
    return result.error.message;
  }
  if (result.signal) {
    return `terminated by ${result.signal}`;
  }
  return `exited with status ${result.code}`;
}

function assertProcessSucceeded(result, description) {
  if (result.error || result.code !== 0) {
    fail(`${description} ${processResultMessage(result)}`);
  }
}

function runHelperPreflight(scriptName, environment) {
  const scriptPath = path.join(REPO_ROOT, "scripts", scriptName);
  if (!fileExists(scriptPath)) {
    fail(`Missing ${relativePath(scriptPath)}.`);
  }
  const result = spawnSync(process.execPath, [path.join("scripts", scriptName), "preflight"], {
    cwd: REPO_ROOT,
    env: environment,
    stdio: "inherit",
  });
  if (result.error) {
    fail(`${scriptName} preflight failed: ${result.error.message}`);
  }
  if (result.status !== 0) {
    fail(`${scriptName} preflight exited with status ${result.status}.`);
  }
}

function buildCommand(target, useHardcoded) {
  if (target.os === "macos") {
    return [
      process.execPath,
      ["scripts/cli.js", "build", "--os", "macos", "--arch", target.arch]
        .concat(useHardcoded ? ["--use-hardcoded"] : []),
    ];
  }
  return [
    process.execPath,
    [
      "scripts/dbuild-linux.js",
      "build",
      "--arch",
      target.arch,
      "--jobs",
      "__JOBS__",
    ].concat(useHardcoded ? ["--use-hardcoded"] : []),
  ];
}

function sha256File(candidate) {
  return new Promise((resolve, reject) => {
    const hash = crypto.createHash("sha256");
    const input = fs.createReadStream(candidate);
    input.on("error", reject);
    input.on("data", (chunk) => hash.update(chunk));
    input.on("end", () => resolve(hash.digest("hex")));
  });
}

async function verifyArchive(target, startedAtMs) {
  const absolutePath = archivePath(target);
  if (!fileExists(absolutePath)) {
    fail(`Missing current-run archive ${relativePath(absolutePath)}.`);
  }
  const stat = fs.statSync(absolutePath);
  if (!stat.isFile() || stat.size <= 0) {
    fail(`Invalid current-run archive ${relativePath(absolutePath)}.`);
  }
  // Old archives are removed before a run. ctime is used rather than mtime so
  // a transfer that preserves the producer's timestamp is still accepted.
  if (stat.ctimeMs + 1000 < startedAtMs) {
    fail(`Archive ${relativePath(absolutePath)} predates this dbuild run.`);
  }
  return { path: relativePath(absolutePath), sha256: await sha256File(absolutePath) };
}

async function runMacSmoke(target, environment) {
  const scriptPath = path.join("scripts", "smoke-test.sh");
  const result = await runLogged(
    `${target.id}-smoke`,
    "/bin/bash",
    [scriptPath, target.os, target.arch],
    { env: environment, logNames: [`${target.id}-smoke.log`] },
  );
  assertProcessSucceeded(result, `${target.id} smoke test`);
}

function markTargetFailure(state, error) {
  state.status = "failed";
  state.error = errorMessage(error);
  if (state.smoke === "not-run") {
    state.smoke = "failed";
  }
}

async function runTarget(target, state, options) {
  const startedAtMs = Date.now();
  state.started_at = new Date(startedAtMs).toISOString();
  state.status = "running";
  let failure = null;
  try {
    const [command, argsTemplate] = buildCommand(target, options.useHardcoded);
    const args = argsTemplate.map((arg) => (arg === "__JOBS__" ? String(options.jobs) : arg));
    const result = await runLogged(
      target.id,
      command,
      args,
      { env: targetEnvironment(target, options.jobs, options.workBase, options.cacheBase) },
    );
    assertProcessSucceeded(result, `${target.id} build`);

    if (target.os === "macos") {
      await runMacSmoke(target, targetEnvironment(target, options.jobs, options.workBase, options.cacheBase));
    }
    // Linux and Windows helpers run their smoke checks in the native guest.
    state.smoke = "passed";
  } catch (error) {
    failure = error;
  }
  try {
    const archive = await verifyArchive(target, startedAtMs);
    state.archive = archive.path;
    state.sha256 = archive.sha256;
  } catch (error) {
    failure ||= error;
  }
  if (failure) {
    markTargetFailure(state, failure);
  } else {
    state.status = "success";
  }
  state.finished_at = new Date().toISOString();
  state.duration_ms = Date.now() - startedAtMs;
  return state;
}

async function runWaveOne(states, options) {
  const settled = await Promise.allSettled(
    WAVE_ONE.map((target) => runTarget(target, states[target.id], options)),
  );
  const rejected = settled.filter((result) => result.status === "rejected");
  if (rejected.length > 0) {
    for (const result of rejected) {
      console.error(`❌ Wave 1 target failed unexpectedly: ${errorMessage(result.reason)}`);
    }
  }
  return WAVE_ONE.every((target) => states[target.id].status === "success");
}

function markWindowsNotStarted(states) {
  for (const target of WINDOWS_TARGETS) {
    const state = states[target.id];
    state.error = "not started because a Wave 1 target failed";
  }
}

async function runWindowsWave(states, options) {
  const startedAtMs = Date.now();
  for (const target of WINDOWS_TARGETS) {
    states[target.id].started_at = new Date(startedAtMs).toISOString();
    states[target.id].status = "running";
  }

  const environment = {
    ...process.env,
    FFMPEG_REUSE_DEPS: "1",
    FFMPEG_BUILD_JOBS: String(options.jobs),
    FFMPEG_REPO_DIR: REPO_ROOT,
    WORK_ROOT: path.join(options.workBase, "windows"),
    FFMPEG_SRC_CACHE: path.join(options.cacheBase, "windows"),
    DBUILD_LOG_DIR: LOG_DIR,
    DBUILD_WINDOWS_RESULT: path.join(options.workBase, "windows-result.json"),
  };
  for (const name of PASSTHROUGH_ENV) {
    if (process.env[name] !== undefined) {
      environment[name] = process.env[name];
    }
  }
  const args = ["scripts/dbuild-windows.js", "wave", "--jobs", String(options.jobs)];
  if (options.useHardcoded) {
    args.push("--use-hardcoded");
  }

  let helperError = null;
  const resultPath = environment.DBUILD_WINDOWS_RESULT;
  if (fileExists(resultPath)) {
    if (!fs.lstatSync(resultPath).isFile()) {
      fail(`Refusing to remove non-file Windows result: ${relativePath(resultPath)}`);
    }
    fs.rmSync(resultPath, { force: true });
  }
  try {
    const result = await runLogged(
      "windows-wave",
      process.execPath,
      args,
      {
        env: environment,
        logNames: ["windows-wave.log"],
      },
    );
    if (result.error || result.code !== 0) {
      helperError = new Error(`Windows wave ${processResultMessage(result)}`);
    }
  } catch (error) {
    helperError = error;
  }

  let helperTargets = {};
  if (fileExists(resultPath)) {
    try {
      const parsed = JSON.parse(fs.readFileSync(resultPath, "utf8"));
      helperTargets = parsed && typeof parsed.targets === "object" ? parsed.targets : {};
    } catch (error) {
      helperError ||= new Error(`Invalid Windows result file: ${errorMessage(error)}`);
    }
  }

  for (const target of WINDOWS_TARGETS) {
    const state = states[target.id];
    const helperTarget = helperTargets[target.id];
    let failure = helperTarget && helperTarget.success
      ? null
      : new Error(helperTarget && helperTarget.error
        ? helperTarget.error
        : helperError
          ? errorMessage(helperError)
          : "Windows helper returned no target result");
    state.smoke = helperTarget && helperTarget.success ? "passed" : "failed";
    try {
      const archive = await verifyArchive(target, startedAtMs);
      state.archive = archive.path;
      state.sha256 = archive.sha256;
    } catch (error) {
      failure ||= error;
    }
    if (failure) {
      markTargetFailure(state, failure);
    } else {
      state.status = "success";
    }
    state.finished_at = new Date().toISOString();
    state.duration_ms = Date.now() - startedAtMs;
  }
  const allTargetsSucceeded = WINDOWS_TARGETS.every(
    (target) => states[target.id].status === "success",
  );
  // A helper-level failure can happen after both guest builds have produced
  // valid artifacts (for example, VM shutdown cleanup).  Keep those target
  // results successful in the report, but never let the coordinator report a
  // successful dbuild when the helper itself exited nonzero.
  if (allTargetsSucceeded && helperError) {
    throw helperError;
  }
  return allTargetsSucceeded;
}

function makeTargetState(target) {
  return {
    target: target.id,
    status: "not-started",
    duration_ms: 0,
    smoke: "not-run",
    archive: null,
    expected_archive: `dist/${archiveName(target)}`,
    sha256: null,
  };
}

function makeReport(startedAt, commit, version) {
  const targets = {};
  for (const target of ALL_TARGETS) {
    targets[target.id] = makeTargetState(target);
  }
  return {
    commit,
    version,
    started_at: startedAt,
    finished_at: null,
    success: false,
    targets,
  };
}

function writeReport(report) {
  fs.mkdirSync(DIST_DIR, { recursive: true });
  const reportPath = path.join(DIST_DIR, "dbuild-report.json");
  if (fileExists(reportPath) && !fs.lstatSync(reportPath).isFile()) {
    fail("Refusing to overwrite non-file dist/dbuild-report.json.");
  }
  const temporary = path.join(
    DIST_DIR,
    `.dbuild-report.json.${process.pid}.${crypto.randomBytes(6).toString("hex")}.tmp`,
  );
  try {
    fs.writeFileSync(temporary, `${JSON.stringify(report, null, 2)}\n`);
    fs.renameSync(temporary, reportPath);
  } catch (error) {
    try {
      const temporaryStat = fs.lstatSync(temporary);
      if (temporaryStat.isFile() || temporaryStat.isSymbolicLink()) {
        fs.unlinkSync(temporary);
      }
    } catch (cleanupError) {
      if (cleanupError.code !== "ENOENT") {
        throw new Error(`${errorMessage(error)}; report temp cleanup failed: ${errorMessage(cleanupError)}`);
      }
    }
    throw error;
  }
}

async function main(argv = process.argv.slice(2)) {
  const options = parseArgs(argv);
  if (options.help) {
    printHelp();
    return 0;
  }

  const startedAtMs = Date.now();
  const startedAt = new Date(startedAtMs).toISOString();
  let commit = null;
  let version = null;
  try {
    commit = currentCommit();
  } catch (error) {
    console.error(`⚠️ Unable to record commit: ${errorMessage(error)}`);
  }
  try {
    version = releaseVersion();
  } catch (error) {
    console.error(`⚠️ Unable to record version: ${errorMessage(error)}`);
  }
  const report = makeReport(startedAt, commit, version);
  let failure = null;

  try {
    loadDbuildEnv(REPO_ROOT);
    assertMacArm64Host();
    assertCleanWorktree();
    version = releaseVersion();
    report.version = version;
    assertSourceTree();
    assertRosetta();
    assertMacTools();

    const jobs = buildJobs();
    const workBase = path.resolve(process.env.WORK_ROOT || DBUILD_ROOT);
    const cacheBase = path.resolve(
      process.env.FFMPEG_SRC_CACHE || path.join(REPO_ROOT, "src_cache", "dbuild"),
    );
    const runOptions = {
      jobs,
      useHardcoded: options.useHardcoded,
      workBase,
      cacheBase,
    };

    // Docker and VM checks happen before the first expensive compile.
    const preflightEnvironment = {
      ...process.env,
      FFMPEG_REUSE_DEPS: "1",
    };
    runHelperPreflight("dbuild-linux.js", preflightEnvironment);
    runHelperPreflight("dbuild-windows.js", preflightEnvironment);

    // Preserve prior artifacts when preflight fails. Once every host is
    // ready, remove only known outputs so existence proves a current run.
    deleteKnownOutputs();

    console.log(`🚀 dbuild Wave 1 (${jobs} jobs per target): ${WAVE_ONE.map((target) => target.id).join(", ")}`);
    const waveOneSucceeded = await runWaveOne(report.targets, runOptions);
    if (!waveOneSucceeded) {
      markWindowsNotStarted(report.targets);
      failure = new Error("Wave 1 failed; Windows wave was not started.");
    } else {
      console.log(`🚀 dbuild Wave 2 (${jobs} requested per Windows target): win-arm64, win-x64`);
      const windowsSucceeded = await runWindowsWave(report.targets, runOptions);
      if (!windowsSucceeded) {
        failure = new Error("Windows wave failed.");
      }
    }
  } catch (error) {
    failure = error instanceof Error ? error : new Error(errorMessage(error));
  } finally {
    report.finished_at = new Date().toISOString();
    report.success = !failure && ALL_TARGETS.every((target) => report.targets[target.id].status === "success");
    if (failure) {
      report.error = errorMessage(failure);
    }
    try {
      writeReport(report);
    } catch (error) {
      console.error(`❌ Unable to write dist/dbuild-report.json: ${errorMessage(error)}`);
      if (!failure) {
        failure = error;
      }
    }
  }

  if (failure) {
    console.error(`❌ dbuild failed: ${errorMessage(failure)}`);
    return 1;
  }
  console.log("✅ dbuild completed successfully.");
  return 0;
}

module.exports = {
  ALL_TARGETS,
  OLD_OUTPUTS,
  WAVE_ONE,
  WINDOWS_TARGETS,
  buildJobs,
  main,
  parseArgs,
  verifyArchive,
};

if (require.main === module) {
  main().then((status) => {
    process.exitCode = status;
  }).catch((error) => {
    console.error(`❌ dbuild failed: ${errorMessage(error)}`);
    process.exitCode = 1;
  });
}
