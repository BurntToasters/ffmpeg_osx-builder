#!/usr/bin/env node
"use strict";

/*
 * Run the two native Windows builds in the local Parallels VM.  This file is
 * intentionally independent of the normal build CLI: the VM is a shared,
 * mutable resource, so all guest paths and lifecycle changes are explicit.
 */

const { spawn, spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { loadDbuildEnv } = require("./lib/dbuild-env");
const product = require("./lib/product");
const { acquireTarget } = require("./lib/target-lock");

const REPO_ROOT = path.resolve(__dirname, "..");
const PRLCTL = process.env.DBUILD_PRLCTL || "prlctl";
const OWNER_TEXT = "ffmpeg-osx-builder-dbuild-v1";
const DEFAULT_VM = "Debug-Win";
const DEFAULT_GUEST_STAGE = "C:\\Mac\\Home\\Downloads\\ffmpeg-dbuild";
const DEFAULT_GUEST_WORK_ROOT = "C:\\Users\\Public\\Documents\\ffmpeg-dbuild";
const TARGETS = [
  {
    arch: "arm64",
    msystem: "CLANGARM64",
    label: "win-arm64",
    buildScript: "build:win:arm64",
  },
  {
    arch: "x64",
    msystem: "MINGW64",
    label: "win-x64",
    buildScript: "build:win:x64",
  },
];

function usage() {
  return `Usage:
  node scripts/dbuild-windows.js preflight
  node scripts/dbuild-windows.js wave --jobs N [--use-hardcoded]

Environment:
  DBUILD_WINDOWS_VM       Parallels VM name (default: Debug-Win)
  DBUILD_TRANSFER_HOST    host side of the shared staging folder
  DBUILD_TRANSFER_GUEST   guest side of the shared staging folder
  DBUILD_GUEST_WORK_ROOT  local guest cache/build root (default: C:\\Users\\Public\\Documents\\ffmpeg-dbuild)
`;
}

function commandError(command, args, result) {
  const detail = [result && result.stdout, result && result.stderr]
    .filter((part) => part)
    .join("\n")
    .trim();
  const suffix = detail ? `: ${detail}` : "";
  return new Error(`${command} ${args.join(" ")} failed (exit ${result && result.status}${suffix})`);
}

function runSync(command, args, options = {}) {
  const result = spawnSync(command, args, {
    cwd: options.cwd || REPO_ROOT,
    env: options.env || process.env,
    encoding: "utf8",
    maxBuffer: options.maxBuffer || 16 * 1024 * 1024,
    stdio: options.stdio || ["ignore", "pipe", "pipe"],
  });
  if (result.error) {
    throw new Error(`Could not run ${command}: ${result.error.message}`);
  }
  return result;
}

function runChecked(command, args, options = {}) {
  const result = runSync(command, args, options);
  if (result.status !== 0) {
    throw commandError(command, args, result);
  }
  return result;
}

function textOf(result) {
  return [result && result.stdout, result && result.stderr]
    .filter((part) => part)
    .join("\n");
}

function delay(milliseconds) {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

function assertMacArm64() {
  if (process.platform !== "darwin" || process.arch !== "arm64") {
    throw new Error(
      `dbuild-windows runs only on a macOS arm64 host (found ${process.platform}/${process.arch}).`,
    );
  }
  const [nodeMajor, nodeMinor, nodePatch] = process.versions.node.split(".").map((part) => Number.parseInt(part, 10));
  const supportedNode =
    (nodeMajor === 24 && (nodeMinor > 22 || (nodeMinor === 22 && nodePatch >= 1))) ||
    nodeMajor > 26 ||
    (nodeMajor === 26 && nodeMinor >= 13);
  if (!supportedNode) {
    throw new Error(`Node.js ^24.22.1 || >=26.13.0 is required (found ${process.versions.node}).`);
  }
}

function safeString(value, label) {
  if (typeof value !== "string" || value.length === 0) {
    throw new Error(`${label} must not be empty.`);
  }
  if (/[\0\r\n]/.test(value)) {
    throw new Error(`${label} contains a NUL or newline.`);
  }
  return value;
}

function psLiteral(value, label) {
  safeString(value, label);
  return `'${value.replace(/'/g, "''")}'`;
}

function winJoin(root, ...parts) {
  return path.win32.join(root, ...parts);
}

function optionsFromEnv() {
  const vm = safeString(process.env.DBUILD_WINDOWS_VM || DEFAULT_VM, "DBUILD_WINDOWS_VM");
  const hostConfigured = process.env.DBUILD_TRANSFER_HOST || path.join(os.homedir(), "Downloads", "ffmpeg-dbuild");
  const hostStage = path.resolve(safeString(hostConfigured, "DBUILD_TRANSFER_HOST"));
  const guestStage = safeString(
    process.env.DBUILD_TRANSFER_GUEST || DEFAULT_GUEST_STAGE,
    "DBUILD_TRANSFER_GUEST",
  );
  const guestWorkRoot = safeString(
    process.env.DBUILD_GUEST_WORK_ROOT || DEFAULT_GUEST_WORK_ROOT,
    "DBUILD_GUEST_WORK_ROOT",
  );
  const hostLogDir = path.resolve(
    process.env.DBUILD_LOG_DIR || path.join(hostStage, "work", "dbuild", "logs"),
  );
  const resultPath = process.env.DBUILD_WINDOWS_RESULT
    ? path.resolve(process.env.DBUILD_WINDOWS_RESULT)
    : "";
  return { vm, hostStage, guestStage, guestWorkRoot, hostLogDir, resultPath };
}

function parseArgs(argv) {
  const args = [...argv];
  const command = args.shift() || "";
  const parsed = { command, jobs: null, useHardcoded: false };

  if (command === "--help" || command === "-h") {
    parsed.command = "help";
  }

  while (args.length > 0) {
    const arg = args.shift();
    if (arg === "--use-hardcoded") {
      parsed.useHardcoded = true;
      continue;
    }
    if (arg === "--jobs" || arg.startsWith("--jobs=")) {
      if (parsed.jobs !== null) {
        throw new Error("--jobs may be specified only once.");
      }
      const value = arg === "--jobs" ? args.shift() : arg.slice("--jobs=".length);
      if (!value || !/^[1-9][0-9]*$/.test(value)) {
        throw new Error("--jobs must be a positive integer.");
      }
      parsed.jobs = Number(value);
      if (!Number.isSafeInteger(parsed.jobs) || parsed.jobs < 1) {
        throw new Error("--jobs is outside the supported integer range.");
      }
      continue;
    }
    if (arg === "--help" || arg === "-h") {
      parsed.command = "help";
      continue;
    }
    throw new Error(`Unknown argument: ${arg}`);
  }

  if (parsed.command === "preflight" && (parsed.jobs !== null || parsed.useHardcoded)) {
    throw new Error("preflight does not accept wave options.");
  }
  if (parsed.command === "wave" && parsed.jobs === null) {
    throw new Error("wave requires --jobs N.");
  }
  if (!parsed.command) {
    throw new Error("A command is required.\n\n" + usage());
  }
  if (parsed.command !== "preflight" && parsed.command !== "wave" && parsed.command !== "help") {
    throw new Error(`Unknown command '${parsed.command}'.\n\n${usage()}`);
  }
  return parsed;
}

function checkPrlctlExecutable() {
  const result = spawnSync(PRLCTL, ["--version"], {
    encoding: "utf8",
    maxBuffer: 2 * 1024 * 1024,
    stdio: ["ignore", "pipe", "pipe"],
  });
  if (result.error) {
    throw new Error(`prlctl is not executable: ${result.error.message}`);
  }
  // Some Parallels versions return 1 for --version.  Spawn success proves the
  // executable exists; VM-specific commands below provide the real check.
  console.log(`🖥️  Using ${PRLCTL}${result.status === 0 ? "" : " (version command returned nonzero)"}`);
}

function prlSync(args, { allowFailure = false } = {}) {
  const result = runSync(PRLCTL, args, { maxBuffer: 32 * 1024 * 1024 });
  if (!allowFailure && result.status !== 0) {
    throw commandError(PRLCTL, args, result);
  }
  return result;
}

function parseVmState(output) {
  const lower = output.toLowerCase();
  if (/\b(stopped|shut[ -]?down|not[ -]?running|suspended|paused|off)\b/.test(lower)) {
    return "stopped";
  }
  if (/\b(running|started|working)\b/.test(lower)) {
    return "running";
  }
  return null;
}

function vmState(vm) {
  const status = prlSync(["status", vm], { allowFailure: true });
  const statusText = textOf(status);
  const directState = parseVmState(statusText);
  if (status.status === 0 && directState) {
    return directState;
  }

  const list = prlSync(["list", "--all"], { allowFailure: true });
  const lines = textOf(list).split(/\r?\n/);
  const normalizedVm = vm.toLowerCase();
  for (const line of lines) {
    if (!line.toLowerCase().includes(normalizedVm)) {
      continue;
    }
    const listedState = parseVmState(line);
    if (listedState) {
      return listedState;
    }
    if (list.status === 0) {
      throw new Error(`Found VM '${vm}', but could not determine whether it is running.`);
    }
  }

  if (status.status !== 0 && list.status !== 0) {
    throw new Error(`Parallels VM '${vm}' was not found.\n${textOf(status)}\n${textOf(list)}`.trim());
  }
  throw new Error(`Parallels VM '${vm}' was not found in prlctl output.`);
}

function guestPowerShellArgs(vm, script) {
  const encoded = Buffer.from(script, "utf16le").toString("base64");
  // --current-user is required for C:\\Mac\\Home shared folders.  The
  // encoded command keeps all user paths out of both host and guest shells.
  return [
    "exec",
    vm,
    "--current-user",
    "powershell.exe",
    "-NoLogo",
    "-NoProfile",
    "-NonInteractive",
    "-ExecutionPolicy",
    "Bypass",
    "-EncodedCommand",
    encoded,
  ];
}

function guestSync(vm, script, { allowFailure = false } = {}) {
  return prlSync(guestPowerShellArgs(vm, script), { allowFailure });
}

function stageGuestScript(options, script) {
  const name = `.dbuild-script-${process.pid}-${crypto.randomBytes(8).toString("hex")}.ps1`;
  const hostScript = path.join(options.hostStage, name);
  const guestScript = winJoin(options.guestStage, name);
  // Parallels rejects long guest command lines with a misleading session
  // error. Keep only a short launcher in argv, with the body in a shared file.
  const launcher = [
    "$ErrorActionPreference = 'Stop'",
    `& ${psLiteral(guestScript, "guest script path")}`,
    "if ($null -ne $LASTEXITCODE) { exit $LASTEXITCODE }",
  ].join("; ");
  const args = guestPowerShellArgs(options.vm, launcher);
  // Windows PowerShell 5.1 needs the UTF-8 BOM for non-ASCII paths in scripts.
  fs.writeFileSync(hostScript, `\ufeff${script}`, { encoding: "utf8", flag: "wx" });
  return {
    args,
    cleanup() { fs.rmSync(hostScript, { force: true }); },
  };
}

function guestFileSync(options, script) {
  const staged = stageGuestScript(options, script);
  try {
    return prlSync(staged.args);
  } finally {
    staged.cleanup();
  }
}

const GUEST_PROBE_SCRIPT = [
  "$ErrorActionPreference = 'Stop'",
  "Write-Output 'dbuild-guest-ok'",
].join("; ");

async function waitForGuest(vm, timeoutMs = product.libmpv ? 300_000 : 90_000) {
  const deadline = Date.now() + timeoutMs;
  let last = null;
  while (Date.now() < deadline) {
    const result = guestSync(vm, GUEST_PROBE_SCRIPT, { allowFailure: true });
    last = result;
    if (result.status === 0 && /dbuild-guest-ok/i.test(textOf(result))) {
      return;
    }
    await delay(2_000);
  }
  throw new Error(`Windows guest did not accept commands before timeout.\n${textOf(last)}`.trim());
}

function startVmIfNeeded(vm) {
  const state = vmState(vm);
  if (state === "running") {
    console.log(`▶️  VM '${vm}' is already running; it will be left running.`);
    return false;
  }
  console.log(`▶️  Starting VM '${vm}'...`);
  prlSync(["start", vm]);
  return true;
}

function stopVm(vm) {
  console.log(`⏹️  Stopping VM '${vm}' (started by this command)...`);
  const first = prlSync(["stop", vm], { allowFailure: true });
  if (first.status !== 0) {
    throw commandError(PRLCTL, ["stop", vm], first);
  }

  function pollStopped(timeoutMs) {
    const deadline = Date.now() + timeoutMs;
    let lastState = null;
    while (Date.now() < deadline) {
      try {
        lastState = vmState(vm);
        if (lastState === "stopped") {
          return { stopped: true, lastState };
        }
      } catch (error) {
        // A disappearing status during shutdown is not success: keep polling
        // so a transient Parallels Tools response cannot hide a running VM.
        lastState = error.message;
      }
      const waitUntil = Date.now() + 2_000;
      while (Date.now() < waitUntil) {
        // Keep this loop asynchronous-free: stopVm runs from an async finally,
        // and a short synchronous wait avoids issuing overlapping prlctl calls.
        const remaining = waitUntil - Date.now();
        if (remaining <= 0) break;
        const result = spawnSync("sleep", [String(Math.min(remaining, 250) / 1000)], {
          stdio: "ignore",
        });
        if (result.error) break;
      }
    }
    return { stopped: false, lastState };
  }

  const poll = pollStopped(60_000);
  if (!poll.stopped) {
    throw new Error(`VM '${vm}' did not stop cleanly (last state: ${poll.lastState}); it was not force-killed.`);
  }
}

async function withVm(vm, operation) {
  const startedByUs = startVmIfNeeded(vm);
  let operationError = null;
  try {
    await waitForGuest(vm);
    return await operation();
  } catch (error) {
    operationError = error;
    throw error;
  } finally {
    if (startedByUs) {
      try {
        stopVm(vm);
      } catch (stopError) {
        if (operationError) {
          console.error(`❌ VM cleanup failed after another error: ${stopError.message}`);
        } else {
          throw stopError;
        }
      }
    }
  }
}

function sharedFolderScript(guestStage) {
  const stage = psLiteral(guestStage, "DBUILD_TRANSFER_GUEST");
  return [
    "$ErrorActionPreference = 'Stop'",
    `$stage = ${stage}`,
    "if (-not (Test-Path -LiteralPath $stage -PathType Container)) { throw \"Shared folder is not a directory: $stage\" }",
    "$marker = Join-Path -Path $stage -ChildPath ('.dbuild-preflight-' + [Guid]::NewGuid().ToString('N'))",
    "Set-Content -LiteralPath $marker -Value 'dbuild-preflight' -NoNewline",
    "if (-not (Test-Path -LiteralPath $marker -PathType Leaf)) { throw 'Shared folder write did not become visible' }",
    "Remove-Item -LiteralPath $marker -Force",
    "Write-Output 'dbuild-shared-folder-ok'",
  ].join("\n");
}

function toolCheckScript() {
  return String.raw`
$ErrorActionPreference = 'Stop'

function Require-Command([string] $name) {
  $command = Get-Command $name -ErrorAction SilentlyContinue
  if ($null -eq $command) { throw "Missing guest command: $name" }
  Write-Output ("guest-command " + $name + " " + $command.Source)
}

Require-Command 'node'
Require-Command 'npm.cmd'
Require-Command 'git'
$nodeRaw = (& node '--version')
if ($LASTEXITCODE -ne 0 -or $null -eq $nodeRaw) { throw 'Node.js could not execute' }
$nodeParts = ($nodeRaw -replace '^v', '').Trim().Split('.') | ForEach-Object { [int]($_ -replace '\D.*$', '') }
$nodeOk = ($nodeParts.Count -ge 3) -and (
  ($nodeParts[0] -eq 24 -and ($nodeParts[1] -gt 22 -or ($nodeParts[1] -eq 22 -and $nodeParts[2] -ge 1))) -or
  $nodeParts[0] -gt 26 -or
  ($nodeParts[0] -eq 26 -and $nodeParts[1] -ge 13)
)
if (-not $nodeOk) { throw "Node.js ^24.22.1 || >=26.13.0 is required (found $($nodeRaw.Trim()))" }
$npmRaw = (& npm.cmd '--version')
if ($LASTEXITCODE -ne 0 -or $null -eq $npmRaw) { throw 'npm could not execute' }
$npmParts = $npmRaw.Trim().Split('.') | ForEach-Object { [int]($_ -replace '\D.*$', '') }
$npmOk = ($npmParts.Count -ge 3) -and (
  $npmParts[0] -gt 12 -or
  ($npmParts[0] -eq 12 -and ($npmParts[1] -gt 2 -or ($npmParts[1] -eq 2 -and $npmParts[2] -ge 1)))
)
if (-not $npmOk) { throw "npm >=12.2.1 is required (found $($npmRaw.Trim()))" }
& git '--version' | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Git could not execute' }

$sevenZip = $null
foreach ($name in @('7z.exe', '7zz.exe', '7za.exe')) {
  $command = Get-Command $name -ErrorAction SilentlyContinue
  if ($null -ne $command) { $sevenZip = $command.Source; break }
}
if ($null -eq $sevenZip) {
  foreach ($candidate in @(
    'C:\Program Files\7-Zip\7z.exe',
    'C:\Program Files (x86)\7-Zip\7z.exe',
    'C:\msys64\usr\lib\p7zip\7z.exe',
    'D:\msys64\usr\lib\p7zip\7z.exe',
    'C:\tools\msys64\usr\lib\p7zip\7z.exe'
  )) {
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { $sevenZip = $candidate; break }
  }
}
if ($null -eq $sevenZip) { throw 'Missing guest 7-Zip executable' }
& $sevenZip '--help' | Out-Null
if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 1) { throw "7-Zip could not execute: $sevenZip" }
Write-Output ("guest-command 7z " + $sevenZip)

$bash = $null
foreach ($candidate in @(
  $env:MSYS2_BASH,
  'C:\msys64\usr\bin\bash.exe',
  'D:\msys64\usr\bin\bash.exe',
  'C:\tools\msys64\usr\bin\bash.exe'
)) {
  if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { $bash = $candidate; break }
}
if ($null -eq $bash) { throw 'Missing MSYS2 usr/bin/bash.exe' }

function Test-Msys([string] $system, [string] $compiler, [string] $prefix) {
  $oldSystem = $env:MSYSTEM
  $env:MSYSTEM = $system
  try {
    $check = 'set -e; test "$MSYSTEM" = ' + $system + '; command -v bash; command -v ' + $compiler + '; test -x ' + $prefix + '/bin/' + $compiler + '; command -v cmake; command -v make; command -v git; command -v curl; command -v perl; command -v tar; command -v python3 || command -v python; command -v pkg-config || command -v pkgconf; command -v autoconf; command -v automake; command -v libtoolize; command -v 7z || command -v 7zz || test -x /usr/lib/p7zip/7z.exe'
    if ($system -ne 'CLANGARM64') { $check += '; command -v nasm' }
    $check += '; command -v patch'
    ${product.libmpv ? "$check += '; command -v meson; command -v ninja'" : ""}
    & $bash '--login' '-c' $check
    if ($LASTEXITCODE -ne 0) { throw "MSYS2 $system toolchain check failed" }
    Write-Output ("msys-toolchain " + $system + " ok")
  } finally {
    if ($null -eq $oldSystem) { Remove-Item Env:MSYSTEM -ErrorAction SilentlyContinue }
    else { $env:MSYSTEM = $oldSystem }
  }
}

Test-Msys 'CLANGARM64' 'clang' '/clangarm64'
Test-Msys 'MINGW64' 'gcc' '/mingw64'
Write-Output 'dbuild-toolchain-ok'
`;
}

function runPreflight(options) {
  fs.mkdirSync(options.hostStage, { recursive: true });
  checkPrlctlExecutable();
  const state = vmState(options.vm);
  console.log(`✅ Found VM '${options.vm}' (${state}).`);
  return withVm(options.vm, async () => {
    const shared = guestSync(options.vm, sharedFolderScript(options.guestStage));
    if (!/dbuild-shared-folder-ok/i.test(textOf(shared))) {
      throw new Error(`Shared folder check returned no success marker.\n${textOf(shared)}`);
    }
    const processorCount = guestProcessorCount(options);
    console.log("✅ Windows guest reports " + processorCount + " vCPU(s).");
    const tools = guestFileSync(options, toolCheckScript());
    if (!/dbuild-toolchain-ok/i.test(textOf(tools))) {
      throw new Error(`Guest toolchain check returned no success marker.\n${textOf(tools)}`);
    }
    console.log("✅ Windows VM preflight passed (no builds were started).");
  });
}

function guestProcessorCount(options) {
  const result = guestFileSync(
    options,
    [
      "$ErrorActionPreference = 'Stop'",
      "$count = [Environment]::ProcessorCount",
      "Write-Output ('dbuild-processor-count=' + $count)",
    ].join("; "),
  );
  if (result.status !== 0) {
    throw new Error(`Could not query Windows guest processor count.\n${textOf(result)}`.trim());
  }
  const match = textOf(result).match(/dbuild-processor-count=(\d+)/i);
  const count = match ? Number(match[1]) : 0;
  if (!Number.isSafeInteger(count) || count < 1) {
    throw new Error(`Windows guest returned an invalid processor count.\n${textOf(result)}`.trim());
  }
  return count;
}

function windowsJobs(requestedJobs, processorCount) {
  const cap = Math.max(1, Math.floor(processorCount / 2));
  return Math.min(requestedJobs, cap);
}

function assertCleanCommittedHead() {
  const status = runChecked("git", ["status", "--porcelain=v1", "--untracked-files=all"]);
  if (String(status.stdout || "").trim()) {
    throw new Error(
      "The host repository is dirty; wave requires a clean committed HEAD.\n" +
      String(status.stdout).trim(),
    );
  }
  const head = String(runChecked("git", ["rev-parse", "--verify", "HEAD^{commit}"]).stdout || "").trim();
  if (!/^[0-9a-f]{40}$/i.test(head)) {
    throw new Error(`Could not resolve a committed HEAD (got '${head}').`);
  }
  return head;
}

function createBundle(hostRun, head) {
  const bundle = path.join(hostRun, "repo.bundle");
  runChecked("git", ["bundle", "create", bundle, "HEAD"]);
  runChecked("git", ["bundle", "verify", bundle]);
  const bundledHead = String(runChecked("git", ["bundle", "list-heads", bundle, "HEAD"]).stdout).trim();
  if (bundledHead !== `${head} HEAD`) throw new Error("Host commit changed while creating the Windows bundle.");
  if (!fs.existsSync(bundle) || fs.statSync(bundle).size === 0) {
    throw new Error("git bundle create produced no bundle.");
  }
  console.log(`📦 Created clean HEAD bundle ${path.basename(bundle)} (${head.slice(0, 12)}).`);
  return bundle;
}

function ensureHostRunTree(hostStage, runId) {
  const hostRun = path.join(hostStage, runId);
  const hostLogDir = path.join(hostStage, "work", "dbuild", "logs");
  fs.mkdirSync(hostRun, { recursive: false });
  fs.mkdirSync(path.join(hostRun, "artifacts"), { recursive: true });
  fs.mkdirSync(hostLogDir, { recursive: true });
  if (!fs.lstatSync(hostLogDir).isDirectory()) {
    throw new Error(`Refusing non-directory shared logs root: ${hostLogDir}`);
  }
  const owner = path.join(hostLogDir, ".dbuild-owner");
  if (fs.existsSync(owner)) {
    if (!fs.lstatSync(owner).isFile() || fs.readFileSync(owner, "utf8").trim() !== OWNER_TEXT) {
      throw new Error(`Refusing shared logs root with an unknown owner marker: ${hostLogDir}`);
    }
  } else {
    // The host creates this folder before the guest checks ownership. Only
    // adopt empty folders left by older runs; never claim unrelated log files.
    if (fs.readdirSync(hostLogDir).length > 0) {
      throw new Error(`Refusing unowned shared logs root: ${hostLogDir}`);
    }
    fs.writeFileSync(owner, OWNER_TEXT, { encoding: "utf8", flag: "wx" });
  }
  return { hostRun, hostLogDir };
}

function ensureHostDirectory(directory) {
  fs.mkdirSync(directory, { recursive: true });
  if (!fs.statSync(directory).isDirectory()) {
    throw new Error(`Host staging path is not a directory: ${directory}`);
  }
}

function prepareGuestScript(options, paths, head) {
  const stage = psLiteral(options.guestStage, "DBUILD_TRANSFER_GUEST");
  const run = psLiteral(paths.guestRun, "guest run path");
  const bundle = psLiteral(paths.guestBundle, "guest bundle path");
  const dbuildRoot = psLiteral(paths.guestDbRoot, "guest dbuild root");
  const dbuildOwner = psLiteral(paths.guestDbOwner, "guest dbuild owner marker");
  const sourceRoot = psLiteral(paths.guestSourceRoot, "guest source cache root");
  const sourceOwner = psLiteral(paths.guestSourceOwner, "guest source cache owner marker");
  const guestWorkRoot = psLiteral(paths.guestWorkRoot, "guest work root");
  const guestWorkOwner = psLiteral(paths.guestWorkOwner, "guest work root owner marker");
  const reposRoot = psLiteral(paths.guestReposRoot, "guest repo root");
  const reposOwner = psLiteral(paths.guestReposOwner, "guest repo owner marker");
  const logsRoot = psLiteral(paths.guestLogsRoot, "guest logs root");
  const logsOwner = psLiteral(paths.guestLogsOwner, "guest logs owner marker");
  const sourceCachesRoot = psLiteral(paths.guestSourceCachesRoot, "guest per-target source cache root");
  const hostCommit = psLiteral(head, "host commit");

  const targetRows = TARGETS.map((target) => {
    const key = target.arch === "arm64" ? "arm" : "x64";
    const repo = psLiteral(paths.targets[target.arch].repo, `${target.label} repo`);
    const repoOwner = psLiteral(paths.targets[target.arch].repoOwner, `${target.label} repo owner`);
    const work = psLiteral(paths.targets[target.arch].work, `${target.label} work root`);
    const workOwner = psLiteral(paths.targets[target.arch].workOwner, `${target.label} work owner`);
    const sourceCache = psLiteral(paths.targets[target.arch].sourceCache, `${target.label} source cache`);
    const sourceCacheOwner = psLiteral(paths.targets[target.arch].sourceCacheOwner, `${target.label} source cache owner`);
    return `
$${key}Repo = ${repo}
$${key}RepoOwner = ${repoOwner}
$${key}Work = ${work}
$${key}WorkOwner = ${workOwner}
$${key}SourceCache = ${sourceCache}
$${key}SourceCacheOwner = ${sourceCacheOwner}`;
  }).join("\n");

  const targetSetup = TARGETS.map((target) => {
    const key = target.arch === "arm64" ? "arm" : "x64";
    const prefix = `$${key}`;
    return `
Ensure-Repository ${prefix}Repo ${prefix}RepoOwner '${target.label} repository'
Ensure-OwnedDirectory ${prefix}Work ${prefix}WorkOwner '${target.label} work root'
Ensure-OwnedDirectory ${prefix}SourceCache ${prefix}SourceCacheOwner '${target.label} source cache'
Assert-CleanRepository ${prefix}Repo '${target.label} repository'
Sync-Repository ${prefix}Repo '${target.label} repository'`;
  }).join("\n");

  return String.raw`
$ErrorActionPreference = 'Stop'
$ownerText = ${psLiteral(OWNER_TEXT, "owner marker")}
$stage = ${stage}
$run = ${run}
$bundle = ${bundle}
$dbuildRoot = ${dbuildRoot}
$dbuildOwner = ${dbuildOwner}
$sourceRoot = ${sourceRoot}
$sourceOwner = ${sourceOwner}
$guestWorkRoot = ${guestWorkRoot}
$guestWorkOwner = ${guestWorkOwner}
$reposRoot = ${reposRoot}
$reposOwner = ${reposOwner}
$logsRoot = ${logsRoot}
$logsOwner = ${logsOwner}
$sourceCachesRoot = ${sourceCachesRoot}
$hostCommit = ${hostCommit}

function Ensure-OwnedDirectory([string] $directory, [string] $marker, [string] $label) {
  $directoryExists = Test-Path -LiteralPath $directory -PathType Container
  $markerExists = Test-Path -LiteralPath $marker -PathType Leaf
  if ($directoryExists -or $markerExists) {
    if (-not $directoryExists -or -not $markerExists) { throw ("Refusing unowned {0}: {1}" -f $label, $directory) }
    $actual = (Get-Content -LiteralPath $marker -Raw -ErrorAction Stop).Trim()
    if ($actual -ne $ownerText) { throw "Refusing $label with an unknown owner marker: $directory" }
    return
  }
  New-Item -ItemType Directory -Path $directory -ErrorAction Stop | Out-Null
  Set-Content -LiteralPath $marker -Value $ownerText -NoNewline -ErrorAction Stop
}

function Git-Text([string[]] $arguments) {
  # Windows PowerShell 5.1 promotes native stderr to an error record. Git
  # clone/fetch progress is normal stderr, so judge success by its exit code.
  $previousErrorAction = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    $output = & git @arguments 2>&1
    $gitExitCode = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $previousErrorAction
  }
  if ($null -eq $gitExitCode -or $gitExitCode -ne 0) { throw ("git failed: {0} {1}" -f ($arguments -join ' '), ($output | Out-String)) }
  return (($output | Out-String).Trim())
}

function Assert-CleanRepository([string] $repository, [string] $label) {
  if (-not (Test-Path -LiteralPath (Join-Path $repository '.git') -PathType Container)) {
    throw ("Missing git checkout for {0}: {1}" -f $label, $repository)
  }
  $status = Git-Text @('-C', $repository, 'status', '--porcelain=v1', '--untracked-files=all')
  if ($status) { throw ("Refusing dirty guest checkout for {0}: {1}" -f $label, $status) }
}

function Ensure-Repository([string] $repository, [string] $marker, [string] $label) {
  $directoryExists = Test-Path -LiteralPath $repository -PathType Container
  $markerExists = Test-Path -LiteralPath $marker -PathType Leaf
  if ($directoryExists -or $markerExists) {
    if (-not $directoryExists -or -not $markerExists) { throw ("Refusing unowned or incomplete {0}: {1}" -f $label, $repository) }
    $actual = (Get-Content -LiteralPath $marker -Raw -ErrorAction Stop).Trim()
    if ($actual -ne $ownerText) { throw "Refusing $label with an unknown owner marker: $repository" }
    Assert-CleanRepository $repository $label
    return
  }
  Set-Content -LiteralPath $marker -Value $ownerText -NoNewline -ErrorAction Stop
  Git-Text @('clone', '--no-tags', '--local', $sourceRepo, $repository) | Out-Null
  Assert-CleanRepository $repository $label
}

function Sync-Repository([string] $repository, [string] $label) {
  Git-Text @('-C', $repository, 'fetch', '--no-tags', $bundle, 'HEAD') | Out-Null
  Git-Text @('-C', $repository, 'checkout', '--detach', $hostCommit) | Out-Null
  $actual = Git-Text @('-C', $repository, 'rev-parse', '--verify', 'HEAD^{commit}')
  if ($actual -ne $hostCommit) { throw "$label checkout is $actual, expected $hostCommit" }
  Assert-CleanRepository $repository $label
}

if (-not (Test-Path -LiteralPath $stage -PathType Container)) { throw "Shared folder is not mounted: $stage" }
if (-not (Test-Path -LiteralPath $run -PathType Container)) { throw "Run staging directory is not visible: $run" }
if (-not (Test-Path -LiteralPath $bundle -PathType Leaf)) { throw "Git bundle is not visible: $bundle" }
$sharedWorkParent = Join-Path $stage 'work'
if (Test-Path -LiteralPath $sharedWorkParent -PathType Leaf) { throw "Guest log work path is a file: $sharedWorkParent" }
if (-not (Test-Path -LiteralPath $sharedWorkParent -PathType Container)) { New-Item -ItemType Directory -Path $sharedWorkParent -Force | Out-Null }
$sharedLogParent = Split-Path -Parent $logsRoot
if (Test-Path -LiteralPath $sharedLogParent -PathType Leaf) { throw "Guest logs parent is a file: $sharedLogParent" }
if (-not (Test-Path -LiteralPath $sharedLogParent -PathType Container)) { New-Item -ItemType Directory -Path $sharedLogParent -Force | Out-Null }
$localWorkParent = Split-Path -Parent $dbuildRoot
$localSourceParent = Split-Path -Parent $sourceRoot
Ensure-OwnedDirectory $guestWorkRoot $guestWorkOwner 'guest work root'
foreach ($parent in @($localWorkParent, $localSourceParent)) {
  if (Test-Path -LiteralPath $parent -PathType Leaf) { throw "Guest cache parent is a file: $parent" }
  if (-not (Test-Path -LiteralPath $parent -PathType Container)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
}
Ensure-OwnedDirectory $dbuildRoot $dbuildOwner 'dbuild root'
Ensure-OwnedDirectory $sourceRoot $sourceOwner 'source cache root'
Ensure-OwnedDirectory $reposRoot $reposOwner 'repository root'
if (Test-Path -LiteralPath $sourceCachesRoot -PathType Leaf) { throw "Per-target source cache root is a file: $sourceCachesRoot" }
if (-not (Test-Path -LiteralPath $sourceCachesRoot -PathType Container)) { New-Item -ItemType Directory -Path $sourceCachesRoot | Out-Null }
Ensure-OwnedDirectory $logsRoot $logsOwner 'shared logs root'
if (-not (Test-Path -LiteralPath (Join-Path $run 'artifacts') -PathType Container)) { New-Item -ItemType Directory -Path (Join-Path $run 'artifacts') | Out-Null }

${targetRows}

$sourceRepo = Join-Path $sourceRoot 'ffmpeg-osx-builder'
$sourceRepoOwner = $sourceRepo + '.dbuild-owner'
if ((Test-Path -LiteralPath $sourceRepo -PathType Container) -or (Test-Path -LiteralPath $sourceRepoOwner -PathType Leaf)) {
  if (-not (Test-Path -LiteralPath $sourceRepoOwner -PathType Leaf) -or -not (Test-Path -LiteralPath (Join-Path $sourceRepo '.git') -PathType Container)) {
    throw "Refusing unowned or incomplete cached source checkout: $sourceRepo"
  }
  $sourceOwnerValue = (Get-Content -LiteralPath $sourceRepoOwner -Raw -ErrorAction Stop).Trim()
  if ($sourceOwnerValue -ne $ownerText) { throw "Refusing cached source checkout with an unknown owner marker: $sourceRepo" }
  Assert-CleanRepository $sourceRepo 'cached source checkout'
  Sync-Repository $sourceRepo 'cached source checkout'
} else {
  Set-Content -LiteralPath $sourceRepoOwner -Value $ownerText -NoNewline -ErrorAction Stop
  Git-Text @('clone', '--no-tags', '--no-checkout', $bundle, $sourceRepo) | Out-Null
  Git-Text @('-C', $sourceRepo, 'checkout', '--detach', $hostCommit) | Out-Null
  $actual = Git-Text @('-C', $sourceRepo, 'rev-parse', '--verify', 'HEAD^{commit}')
  if ($actual -ne $hostCommit) { throw "Cached source checkout is $actual, expected $hostCommit" }
  Assert-CleanRepository $sourceRepo 'cached source checkout'
}

${targetSetup}
Write-Output 'dbuild-guest-workspace-ok'
`;
}

function targetGuestScript(options, paths, target) {
  const repo = psLiteral(paths.targets[target.arch].repo, `${target.label} repo`);
  const work = psLiteral(paths.targets[target.arch].work, `${target.label} work root`);
  const sourceCache = psLiteral(paths.targets[target.arch].sourceCache, `${target.label} source cache`);
  const guestLog = psLiteral(paths.targets[target.arch].guestLog, `${target.label} guest log`);
  const artifact = psLiteral(paths.targets[target.arch].guestArtifact, `${target.label} artifact`);
  const arch = psLiteral(target.arch, `${target.label} arch`);
  const msystem = psLiteral(target.msystem, `${target.label} MSYSTEM`);
  const jobs = psLiteral(String(options.jobs), "FFMPEG_BUILD_JOBS");
  const reuse = psLiteral("1", "FFMPEG_REUSE_DEPS");
  const hardcoded = options.useHardcoded ? "'1'" : "'0'";
  const npmScript = psLiteral(target.buildScript, `${target.label} npm script`);

  return String.raw`
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$repo = ${repo}
$work = ${work}
$sourceCache = ${sourceCache}
$bash = @(
  $env:MSYS2_BASH,
  'C:\msys64\usr\bin\bash.exe',
  'D:\msys64\usr\bin\bash.exe',
  'C:\tools\msys64\usr\bin\bash.exe'
) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
if (-not $bash) { throw 'MSYS2 usr/bin/bash.exe was not found' }
$guestLog = ${guestLog}
$artifact = ${artifact}
$arch = ${arch}
$env:MSYSTEM = ${msystem}
$env:MSYS2_BASH = $bash
$env:CHERE_INVOKING = '1'
$env:MSYS2_PATH_TYPE = 'minimal'
$env:FFMPEG_BUILD_OS = 'win'
$env:DBUILD_PRODUCT = '${product.name}'
$env:FFMPEG_BUILD_ARCH = $arch
$env:FFMPEG_REPO_DIR = $repo
$env:FFMPEG_BUILD_JOBS = ${jobs}
$env:FFMPEG_REUSE_DEPS = ${reuse}
  $cygpath = Join-Path (Split-Path -Parent $bash) 'cygpath.exe'
  $sourceCacheMsys = (& $cygpath '-u' '--' $sourceCache | Out-String).Trim()
  if ($LASTEXITCODE -ne 0 -or -not $sourceCacheMsys) { throw "Could not convert source-cache path with cygpath" }
  $env:FFMPEG_SRC_CACHE = $sourceCacheMsys
$env:WORK_ROOT = $work
$env:FFMPEG_USE_HARDCODED = ${hardcoded}
Remove-Item Env:SHELLOPTS -ErrorAction SilentlyContinue
Remove-Item Env:BASHOPTS -ErrorAction SilentlyContinue

$transcriptStarted = $false
$exitCode = 1
try {
  Start-Transcript -LiteralPath $guestLog -Append | Out-Null
  $transcriptStarted = $true
  Push-Location -LiteralPath $repo
  try {
    $npmArgs = @('run', ${npmScript})
    if (${options.useHardcoded ? "$true" : "$false"}) { $npmArgs += @('--', '--use-hardcoded') }
    & npm.cmd @npmArgs
    $buildExit = $LASTEXITCODE
    if ($buildExit -ne 0) {
      Write-Output "${target.label} npm build failed with exit $buildExit"
    } else {
      $archive = Join-Path $repo 'dist/${product.archiveName("win", target.arch)}'
      $digest = (Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash.ToLowerInvariant()
      $smokeScript = Join-Path $repo '${product.smokeScript}'
      $smokeMsys = (& $cygpath '-u' '--' $smokeScript | Out-String).Trim()
      if ($LASTEXITCODE -ne 0 -or -not $smokeMsys) { throw "Could not convert smoke-test path with cygpath" }
      & $bash '--login' $smokeMsys 'win' $arch
      $smokeExit = $LASTEXITCODE
      if ($smokeExit -ne 0) {
        Write-Output "${target.label} smoke test failed with exit $smokeExit"
      } else {
        if ((Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash.ToLowerInvariant() -ne $digest) {
          throw "Archive changed during smoke test: $archive"
        }
        New-Item -ItemType Directory -Path (Split-Path -Parent $artifact) -Force | Out-Null
        Copy-Item -LiteralPath $archive -Destination $artifact -Force
        if (-not (Test-Path -LiteralPath $artifact -PathType Leaf)) { throw "Archive transfer did not produce: $artifact" }
        $exitCode = 0
      }
    }
  } finally {
    Pop-Location
  }
} catch {
  Write-Error $_
  $exitCode = 1
} finally {
  if ($transcriptStarted) { Stop-Transcript | Out-Null }
}
if ($exitCode -eq 0) { Write-Output ("dbuild-artifact-sha256 " + $digest) }
exit $exitCode
`;
}

function prefixedLogger(logPath, prefix) {
  const stream = fs.createWriteStream(logPath, { flags: "w" });
  let pending = "";

  function emit(line, error) {
    const output = `[${prefix}] ${line}\n`;
    stream.write(output);
    (error ? process.stderr : process.stdout).write(output);
  }

  function feed(data, error) {
    pending += data.toString();
    const lines = pending.split(/\r\n|\n|\r/);
    pending = lines.pop();
    for (const line of lines) emit(line, error);
  }

  function finish() {
    if (pending) emit(pending, false);
    pending = "";
    return new Promise((resolve) => stream.end(resolve));
  }

  return { feed, finish };
}

async function runTarget(options, paths, target) {
  const hostLog = paths.targets[target.arch].hostLog;
  const logger = prefixedLogger(hostLog, target.label);
  let staged;

  try {
    staged = stageGuestScript(options, targetGuestScript(options, paths, target));
    return await new Promise((resolve) => {
      let spawnError = null;
      const child = spawn(PRLCTL, staged.args, {
        cwd: REPO_ROOT,
        env: process.env,
        stdio: ["ignore", "pipe", "pipe"],
      });

      let stdoutTail = "";
      child.stdout.on("data", (data) => {
        stdoutTail = (stdoutTail + data.toString("utf8")).slice(-2048);
        logger.feed(data, false);
      });
      child.stderr.on("data", (data) => logger.feed(data, true));
      child.on("error", (error) => { spawnError = error; });
      child.on("close", (code, signal) => {
        if (spawnError) {
          resolve({ target, ok: false, error: spawnError });
          return;
        }
        if (code !== 0) {
          resolve({
            target,
            ok: false,
            error: new Error(`${target.label} guest job exited ${code === null ? `by ${signal}` : `with ${code}`}`),
          });
          return;
        }
        const digest = /(?:^|[\r\n])dbuild-artifact-sha256 ([0-9a-f]{64})\s*$/.exec(stdoutTail);
        if (!digest) {
          resolve({ target, ok: false, error: new Error("Guest returned no verified archive digest.") });
          return;
        }
        resolve({ target, ok: true, sha256: digest[1] });
      });
    });
  } finally {
    try {
      await logger.finish();
    } finally {
      if (staged) staged.cleanup();
    }
  }
}

function buildGuestPaths(options, hostRun, runId) {
  // Only the bundle/artifact/log paths use the Parallels shared folder.  The
  // source checkout and compilation work stay on the guest disk, while each
  // target receives its own persistent cache/work tree.
  const guestRun = winJoin(options.guestStage, runId);
  const guestDbRoot = winJoin(options.guestWorkRoot, "work", product.libmpv ? "dbuild-libmpv" : "dbuild");
  const guestSourceRoot = winJoin(options.guestWorkRoot, "source-cache");
  const guestReposRoot = winJoin(guestDbRoot, "repos");
  const guestSourceCachesRoot = winJoin(guestDbRoot, "src-cache");
  const guestLogsRoot = winJoin(options.guestStage, "work", "dbuild", "logs");
  const targets = {};

  for (const target of TARGETS) {
    const suffix = target.arch;
    const repo = winJoin(guestReposRoot, `win-${suffix}`);
    const work = winJoin(guestDbRoot, `win-${suffix}`);
    const sourceCache = winJoin(guestDbRoot, "src-cache", `win-${suffix}`);
    targets[target.arch] = {
      repo,
      repoOwner: `${repo}.dbuild-owner`,
      work,
      workOwner: `${work}.dbuild-owner`,
      sourceCache,
      sourceCacheOwner: `${sourceCache}.dbuild-owner`,
      guestLog: winJoin(guestLogsRoot, `${target.label}-${runId}.guest.log`),
      hostLog: path.join(options.hostLogDir, `${target.label}.log`),
      guestArtifact: winJoin(guestRun, "artifacts", product.archiveName("win", suffix)),
    };
  }

  return {
    hostRun,
    guestRun,
    hostBundle: path.join(hostRun, "repo.bundle"),
    guestBundle: winJoin(guestRun, "repo.bundle"),
    guestWorkRoot: options.guestWorkRoot,
    guestWorkOwner: `${options.guestWorkRoot}.dbuild-owner`,
    guestDbRoot,
    guestDbOwner: winJoin(guestDbRoot, ".dbuild-owner"),
    guestSourceRoot,
    guestSourceOwner: winJoin(guestSourceRoot, ".dbuild-owner"),
    guestSourceCachesRoot,
    guestReposRoot,
    guestReposOwner: winJoin(guestReposRoot, ".dbuild-owner"),
    guestLogsRoot,
    guestLogsOwner: winJoin(guestLogsRoot, ".dbuild-owner"),
    targets,
  };
}

async function copySuccessfulArtifacts(options, paths, results) {
  const dist = path.join(REPO_ROOT, "dist");
  fs.mkdirSync(dist, { recursive: true });

  for (const result of results) {
    if (!result.ok) continue;
    const archiveName = product.archiveName("win", result.target.arch);
    const source = path.join(paths.hostRun, "artifacts", archiveName);
    const destination = path.join(dist, archiveName);
    const partial = `${destination}.${path.basename(paths.hostRun)}.part`;
    try {
      const input = fs.lstatSync(source, { throwIfNoEntry: false });
      if (!input?.isFile() || input.size === 0) {
        throw new Error(`shared-folder artifact is missing or empty: ${source}`);
      }
      fs.copyFileSync(source, partial, fs.constants.COPYFILE_EXCL);
      const hash = crypto.createHash("sha256");
      for await (const chunk of fs.createReadStream(partial)) hash.update(chunk);
      if (hash.digest("hex") !== result.sha256) throw new Error("Archive differs from the guest smoke-tested bytes.");

      fs.renameSync(partial, destination);
      console.log(`📦 Copied exact ${archiveName} to dist/.`);
      // This is an owned, per-run staging item.  Leave logs in place for
      // diagnosis, especially when the other target fails.
      fs.rmSync(source, { force: true });
    } catch (error) {
      fs.rmSync(partial, { force: true });
      result.ok = false;
      result.error = new Error(`${archiveName}: ${error.message}`);
    }
  }
}

function writeWaveResult(options, results) {
  if (!options.resultPath) return;
  const targets = {};
  for (const result of results) {
    targets[result.target.label] = {
      success: result.ok,
      sha256: result.ok ? result.sha256 : null,
      error: result.ok ? null : (result.error && result.error.message) || "Windows target failed",
    };
  }
  fs.mkdirSync(path.dirname(options.resultPath), { recursive: true });
  const temporary = `${options.resultPath}.${process.pid}.tmp`;
  fs.writeFileSync(temporary, `${JSON.stringify({ targets }, null, 2)}\n`);
  fs.renameSync(temporary, options.resultPath);
}

async function runWave(options) {
  const locks = [];
  try {
    for (const target of TARGETS) locks.push(acquireTarget(REPO_ROOT, "win", target.arch));
    return await buildWindowsTargets(options);
  } finally {
    for (const lock of locks) lock.release();
  }
}

async function buildWindowsTargets(options) {
  const head = assertCleanCommittedHead();
  ensureHostDirectory(options.hostStage);
  ensureHostDirectory(options.hostLogDir);
  checkPrlctlExecutable();
  const runId = `run-${Date.now()}-${process.pid}-${crypto.randomBytes(4).toString("hex")}`;
  const { hostRun } = ensureHostRunTree(options.hostStage, runId);
  const paths = buildGuestPaths(options, hostRun, runId);
  const bundle = path.join(hostRun, "repo.bundle");
  let results = [];
  let waveError = null;

  try {
    try {
      createBundle(hostRun, head);
      await withVm(options.vm, async () => {
        const processorCount = guestProcessorCount(options);
        const guestJobs = windowsJobs(options.jobs, processorCount);
        console.log(
          `🧮 Windows guest reports ${processorCount} vCPU(s); using ${guestJobs} job(s) per concurrent target (requested ${options.jobs}, cap ${Math.max(1, Math.floor(processorCount / 2))}).`,
        );
        const waveOptions = { ...options, jobs: guestJobs };
        const prepared = guestFileSync(options, prepareGuestScript(options, paths, head));
        if (!/dbuild-guest-workspace-ok/i.test(textOf(prepared))) {
          throw new Error(`Guest workspace preparation returned no success marker.\n${textOf(prepared)}`);
        }
        console.log("🚧 Launching win/arm64 and win/x64 jobs concurrently...");
        const settled = await Promise.allSettled(TARGETS.map((target) => runTarget(waveOptions, paths, target)));
        results = settled.map((entry, index) => {
          if (entry.status === "fulfilled") return entry.value;
          return { target: TARGETS[index], ok: false, error: entry.reason };
        });
        await copySuccessfulArtifacts(options, paths, results);
      });
    } catch (error) {
      waveError = error instanceof Error ? error : new Error(String(error));
    }
  } finally {
    // The bundle is the only host-side per-run input created by this script;
    // never recursively remove a staging root or any persistent guest cache.
    fs.rmSync(bundle, { force: true });
  }

  let resultWriteError = null;
  try {
    // Persist target results before propagating a VM lifecycle failure.  In
    // particular, stopVm can fail after both guest builds have completed.
    writeWaveResult(options, results);
  } catch (error) {
    resultWriteError = error instanceof Error ? error : new Error(String(error));
  }
  if (resultWriteError && waveError) {
    throw new Error(`${waveError.message}; additionally, Windows result persistence failed: ${resultWriteError.message}`);
  }
  if (resultWriteError) {
    throw resultWriteError;
  }
  if (waveError) {
    throw waveError;
  }
  const failures = results
    .filter((result) => !result.ok)
    .map((result) => `${result.target.label}: ${result.error && result.error.message}`);
  if (failures.length > 0) {
    throw new Error(`dbuild wave failed:\n- ${failures.join("\n- ")}`);
  }
  console.log("✅ dbuild Windows wave passed for both targets.");
}

async function main() {
  const parsed = parseArgs(process.argv.slice(2));
  if (parsed.command === "help") {
    console.log(usage());
    return;
  }
  assertMacArm64();
  loadDbuildEnv(REPO_ROOT);
  const options = { ...optionsFromEnv(), ...parsed };
  if (parsed.command === "preflight") {
    await runPreflight(options);
  } else {
    await runWave(options);
  }
}

main().catch((error) => {
  console.error(`❌ ${error.message}`);
  process.exitCode = 1;
});
