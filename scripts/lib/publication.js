"use strict";

const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const product = require("./product");

function binaryNames(targetOs) {
  if (product.libmpv) {
    const library = { macos: "libmpv.2.dylib", linux: "libmpv.so.2", win: "libmpv-2.dll" };
    const names = [library[targetOs], "include/mpv/client.h", "include/mpv/render.h",
      "include/mpv/render_gl.h", "include/mpv/render_d3d11.h", "include/mpv/stream_cb.h"];
    if (targetOs === "win") names.push("libmpv.dll.a");
    return names;
  }
  if (targetOs === "win") {
    return ["ffmpeg.exe", "ffprobe.exe"];
  }
  return ["ffmpeg", "ffprobe"];
}

const NOTICE_NAME = "THIRD-PARTY-NOTICES.txt";

function packageInputs(targetOs) {
  return [...binaryNames(targetOs), NOTICE_NAME];
}

function withArtifactStage(targetOs, directory, operation) {
  const stage = fs.mkdtempSync(path.join(directory, ".build-"));
  const backup = path.join(stage, ".previous");
  let recover = false;
  try {
    const entries = packageInputs(targetOs);
    if (product.libmpv) entries.push(targetOs === "win" ? "probe.exe" : "probe");
    return operation(stage, (candidate, archive) => {
      const installed = [];
      try {
        for (const name of entries) {
          const source = path.join(stage, name);
          const live = path.join(directory, name);
          const previous = path.join(backup, name);
          const entryStat = fs.lstatSync(source);
          if (!entryStat.isFile() || entryStat.size === 0) throw new Error(`Invalid staged input: ${source}`);
          fs.mkdirSync(path.dirname(live), { recursive: true });
          const old = fs.lstatSync(live, { throwIfNoEntry: false });
          if (old) {
            if (!old.isFile()) throw new Error(`Refusing to replace non-file ${live}`);
            fs.mkdirSync(path.dirname(previous), { recursive: true });
            fs.renameSync(live, previous);
          }
          const entry = { live, previous: old && previous, moved: false };
          installed.push(entry);
          fs.renameSync(source, live);
          entry.moved = true;
        }
        fs.renameSync(candidate, archive);
      } catch (error) {
        for (const entry of installed.reverse()) {
          try {
            if (entry.moved) fs.unlinkSync(entry.live);
            if (entry.previous) fs.renameSync(entry.previous, entry.live);
          } catch {
            recover = true;
          }
        }
        if (recover) throw new Error(`${error.message}. Recover prior files from ${backup}.`);
        throw error;
      }
    });
  } finally {
    if (!recover) fs.rmSync(stage, { recursive: true, force: true });
  }
}

function archiveHash(file) {
  const hash = crypto.createHash("sha256");
  const fd = fs.openSync(file, "r");
  try {
    const data = Buffer.alloc(1024 * 1024);
    let bytes;
    while ((bytes = fs.readSync(fd, data, 0, data.length, null)) > 0) {
      hash.update(data.subarray(0, bytes));
    }
    return hash.digest("hex");
  } finally {
    fs.closeSync(fd);
  }
}

function verifySmoke(candidate, smoke) {
  const digest = archiveHash(candidate);
  smoke();
  if (digest !== archiveHash(candidate)) throw new Error("Archive changed during native smoke verification.");
  const receipt = process.env.FFMPEG_SMOKE_RECEIPT;
  if (receipt) fs.writeFileSync(receipt, digest, { flag: "wx", mode: 0o600 });
}

module.exports = { binaryNames, packageInputs, NOTICE_NAME, withArtifactStage, verifySmoke };
