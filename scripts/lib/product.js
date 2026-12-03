"use strict";

const selected = process.env.DBUILD_PRODUCT ?? "ffmpeg";
if (selected !== "ffmpeg" && selected !== "libmpv") {
  throw new Error(`Unsupported DBUILD_PRODUCT '${selected}'. Choose ffmpeg or libmpv.`);
}
const libmpv = selected === "libmpv";
const name = libmpv ? "libmpv" : "ffmpeg";
const smokeScript = libmpv ? "libmpv/smoke.sh" : "scripts/smoke-test.sh";
const reportName = libmpv ? "libmpv-report.json" : "dbuild-report.json";

function archiveName(os, arch) {
  return `${name}_${os === "macos" ? "macOS" : os}_${arch}.7z`;
}

module.exports = { libmpv, name, smokeScript, reportName, archiveName };
