"use strict";

const fs = require("node:fs");
const path = require("node:path");

// Keep Node 18 support without an npm dependency. Only the VM setting is read;
// values are literal single-line strings, never shell commands or expansions.
function loadDbuildEnv(repoRoot) {
  if (process.env.DBUILD_WINDOWS_VM !== undefined) {
    return;
  }

  const filename = path.join(repoRoot, ".env");
  let contents;
  try {
    contents = fs.readFileSync(filename, "utf8");
  } catch (error) {
    if (error.code === "ENOENT") {
      return;
    }
    throw error;
  }

  for (const line of contents.split(/\r?\n/)) {
    const assignment = /^\s*(?:export\s+)?DBUILD_WINDOWS_VM\s*=\s*(.*)$/.exec(line);
    if (!assignment) {
      continue;
    }

    let value = assignment[1].trim();
    if (value.startsWith('"') || value.startsWith("'")) {
      const quoted = /^(["'])(.*?)\1\s*(?:#.*)?$/.exec(value);
      if (!quoted) {
        throw new Error(`Invalid DBUILD_WINDOWS_VM in ${filename}: use a single-line quoted value.`);
      }
      value = quoted[2];
    } else {
      value = value.split("#", 1)[0].trim();
    }
    process.env.DBUILD_WINDOWS_VM = value;
  }
}

module.exports = { loadDbuildEnv };
