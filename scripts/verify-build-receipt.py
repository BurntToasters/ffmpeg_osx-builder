#!/usr/bin/env python3
"""Check a native build receipt for packaging or replay it against release sources."""
import importlib
import json
import re
import subprocess
import sys
from pathlib import Path

sys.dont_write_bytecode = True
notices = importlib.import_module("source-notices")
provenance = importlib.import_module("source-provenance")


def valid_hash(value):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value)


def verify(directory, product, platform, arch, source=None):
    text = (directory / notices.NOTICE).read_text(encoding="utf-8")
    header, _, body = text.partition("\n\n")
    if header.splitlines()[:3] != [notices.TITLE, "Product: " + product, f"Target: {platform}/{arch}"]:
        raise ValueError("Build receipt does not identify this product and target")
    line = body.split("\n", 1)[0]
    if not line.startswith(provenance.RECORD):
        raise ValueError("The build receipt lacks a native source record. Rebuild this target.")
    record = json.loads(line[len(provenance.RECORD):])
    if (not isinstance(record, dict) or type(record.get("format")) is not int or record["format"] != 1
            or record.get("product") != product or record.get("platform") != platform
            or record.get("profile") not in ("default", "hardcoded")):
        raise ValueError("Unsupported or inconsistent native source record")
    core = record.get("core")
    if (not isinstance(core, dict) or not valid_hash(core.get("sha256"))
            or type(core.get("files")) is not int or core["files"] <= 0):
        raise ValueError("Invalid FFmpeg source tree record")
    recipes = record.get("recipes")
    if (not isinstance(recipes, dict) or set(recipes) != set(provenance.recipe_paths(product, platform))
            or not all(valid_hash(value) for value in recipes.values())):
        raise ValueError("Incomplete native recipe record")
    patches = record.get("patches")
    if not isinstance(patches, dict):
        raise ValueError("Invalid backport record")
    for name, digest in patches.items():
        mpv_patch = product == "libmpv" and platform == "macos" and name == "libmpv/mpv-no-vulkan.patch"
        if not valid_hash(digest) or not (mpv_patch or re.fullmatch(r"scripts/lib/patches/[\w.-]+\.patch", name)):
            raise ValueError("Invalid applied backport record")
    if source is None:
        notices.verify(directory, product, platform, arch)
    else:
        provenance.verify(directory, source)


if __name__ == "__main__":
    try:
        directory, product, platform, arch, *extra = sys.argv[1:]
        verify(Path(directory), product, platform, arch, *map(Path, extra))
    except (ValueError, TypeError, OSError, KeyError, subprocess.CalledProcessError) as exc:
        sys.exit(f"build receipt: {exc}")
