"use strict";

const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const product = require("./product");

function acquireTarget(root, os, arch) {
  const dir = path.join(root, "bin", ...(product.libmpv ? ["libmpv"] : []), os, arch);
  return acquire(dir, ".build-pack.lock", process.env.FFMPEG_TARGET_LOCK_TOKEN);
}

function acquireCoordinator(root) {
  return acquire(path.join(root, "work"), ".dbuild-coordinator.lock");
}

function acquire(dir, name, inherited) {
  fs.mkdirSync(dir, { recursive: true });
  const lock = path.join(dir, name);
  const owner = path.join(lock, "owner");
  if (inherited !== undefined) {
    if (fs.readFileSync(owner, "utf8") !== inherited) throw new Error(`Invalid build lock for ${dir}`);
    return { dir, token: inherited, release() {} };
  }
  try {
    fs.mkdirSync(lock, { mode: 0o700 });
  } catch (err) {
    if (err.code !== "EEXIST") throw err;
    throw new Error(`Target in use: ${lock}. After an interrupted build, check for a running owner and recover any .build-* files before removing the lock.`);
  }
  const token = crypto.randomUUID();
  try {
    fs.writeFileSync(owner, token, { flag: "wx", mode: 0o600 });
  } catch (err) {
    fs.rmdirSync(lock);
    throw err;
  }
  return {
    dir, token,
    release() { fs.unlinkSync(owner); fs.rmdirSync(lock); },
  };
}

module.exports = { acquireCoordinator, acquireTarget };
