#!/usr/bin/env node
"use strict";

// CI helper: report the fingerprint of the dependency prefix in
// $RUNNER_TEMP/ffmpeg-build/sw as a step output (empty when there is none).
// Node runs identically on every runner, unlike `shell: bash` on Windows.
const fs = require("node:fs");
const path = require("node:path");

const stamp = path.join(process.env.RUNNER_TEMP || "", "ffmpeg-build", "sw", ".deps-fingerprint");
let fingerprint = "";
try {
  fingerprint = fs.readFileSync(stamp, "utf8").trim();
} catch {
  // No prefix restored or built yet.
}
if (fingerprint && !/^[0-9a-f]{64}$/.test(fingerprint)) {
  console.log(`Ignoring malformed fingerprint in ${stamp}`);
  fingerprint = "";
}
console.log(`dependency fingerprint: ${fingerprint || "(none)"}`);
if (process.env.GITHUB_OUTPUT) {
  fs.appendFileSync(process.env.GITHUB_OUTPUT, `fingerprint=${fingerprint}\n`);
}
