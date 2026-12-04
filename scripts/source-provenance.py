#!/usr/bin/env python3
"""Record and compare the first-party source inputs used by the native builder."""
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

RECORD = "Build source record: "
DEP_PATCHES = "Dependency backports: "


def digest(file):
    h = hashlib.sha256()
    with file.open("rb") as src:
        for chunk in iter(lambda: src.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def dump(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=True)


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def write(path, obj):
    path.write_text(dump(obj) + "\n", encoding="utf-8")


def core(root):
    # Hash relative POSIX path + NUL + binary SHA256, in UTF-8 path order.
    # Exclude administrative files that don't enter the compiler.
    files = []
    for parent, dirs, names in os.walk(root):
        dirs[:] = [d for d in dirs if d != ".git"]
        if any((Path(parent) / d).is_symlink() for d in dirs):
            raise ValueError("Cannot attest directory links in FFmpeg sources")
        for name in names:
            if name in {".git", ".DS_Store"} or name.startswith("._"):
                continue
            p = Path(parent) / name
            if not p.is_file() or (p.is_symlink() and root.resolve() not in p.resolve().parents):
                raise ValueError("FFmpeg contains an unsupported source file: " + str(p))
            files.append(p.relative_to(root).as_posix().encode("utf-8"))
    if not (root / "configure").is_file() or not files:
        raise ValueError("Incomplete FFmpeg core tree")
    h = hashlib.sha256()
    for name in sorted(files):
        h.update(name + b"\0" + bytes.fromhex(digest(root / name.decode("utf-8"))))
    return {"files": len(files), "sha256": h.hexdigest()}


def recipe_paths(product, platform):
    if product not in ("libmpv", "ffmpeg") or platform not in ("macos", "linux", "win"):
        raise ValueError("Invalid product or platform")
    target = "windows" if platform == "win" else platform
    paths = ["source-checksums.sha256", "source-git-locks.txt", "verify-source-archive.py",
             "scripts/lib/common.sh", "scripts/lib/deps.sh", "scripts/lib/versions.sh",
             "scripts/lib/ffmpeg.sh", "scripts/source-notices.py", "scripts/source-provenance.py",
             f"scripts/{target}/build.sh"]
    if platform == "win":
        paths.append("scripts/windows/toolchain-notices.sh")
    if product == "libmpv":
        paths.extend(("libmpv/native.sh", "libmpv/probe.c"))
    return paths


def all_inputs(root, product, platform, profile):
    if profile not in ("default", "hardcoded"):
        raise ValueError("Invalid dependency profile")
    paths = recipe_paths(product, platform)
    patches = list((root / "scripts/lib/patches").glob("*.patch"))
    if product == "libmpv" and platform == "macos":
        patches.append(root / "libmpv/mpv-no-vulkan.patch")
    return {"product": product, "platform": platform, "profile": profile,
            "recipes": {p: digest(root / p) for p in paths},
            "patches": {p.relative_to(root).as_posix(): digest(p) for p in patches}}


def finish(root, work, depfile):
    initial = read(work / ".source-start.json")
    state = all_inputs(root, initial["product"], initial["platform"], initial["profile"])
    if state != initial:
        raise ValueError("Build recipe changed after workspace setup")
    with depfile.open(encoding="utf-8") as f:
        line = f.readline()
    if not line.startswith(DEP_PATCHES):
        raise ValueError("Dependency prefix lacks its backport record. Rebuild the prefix.")
    applied = json.loads(line[len(DEP_PATCHES):])
    for f in (work / ".product-notices").glob("*.backport.json"):
        applied.update(read(f))
    for k, h in applied.items():
        if initial["patches"].get(k) != h:
            raise ValueError("Applied backport differs from the input snapshot: " + k)
    state["patches"] = applied
    state["format"] = 1
    state["core"] = read(work / ".source-core.json")
    write(work / ".product-notices/build-source.json", state)


def verify(directory, root):
    notice = (directory / "THIRD-PARTY-NOTICES.txt").read_text(encoding="utf-8")
    header, _, body = notice.partition("\n\n")
    target = next((x[8:] for x in header.splitlines() if x.startswith("Target: ")), "")
    prod = next((x[9:] for x in header.splitlines() if x.startswith("Product: ")), "")
    platform, arch = target.split("/")
    subprocess.run([sys.executable, str(Path(__file__).with_name("source-notices.py")),
                    "verify", str(directory), prod, platform, arch], check=True)
    line = body.split("\n", 1)[0]
    if not line.startswith(RECORD):
        raise ValueError("This archive has no native source record")
    recorded = json.loads(line[len(RECORD):])
    if recorded.get("format") != 1 or (recorded["product"], recorded["platform"]) != (prod, platform):
        raise ValueError("Unsupported or inconsistent source record")
    candidate = all_inputs(root, prod, platform, recorded["profile"])
    diffs = [p for p in set(candidate["recipes"]) | set(recorded["recipes"])
             if candidate["recipes"].get(p) != recorded["recipes"].get(p)]
    diffs += [p for p, h in recorded["patches"].items() if candidate["patches"].get(p) != h]
    if recorded["core"] != core(root / "ffmpeg_src"):
        diffs.append("ffmpeg_src/")
    if diffs:
        raise ValueError("Candidate source differs: " + ", ".join(sorted(diffs)))
    print(f"Source verified for {prod} {platform}/{arch} {recorded['profile']}.")


if __name__ == "__main__":
    try:
        cmd, *a = sys.argv[1:]
        if cmd == "begin":
            root, work, product, platform, mode = a
            write(Path(work) / ".source-start.json", all_inputs(Path(root), product, platform, mode))
        elif cmd == "core":
            write(Path(a[0]) / ".source-core.json", core(Path(a[1])))
        elif cmd == "backport":
            dest, rel, snapshot = a
            Path(dest).mkdir(parents=True, exist_ok=True)
            write(Path(dest) / (Path(rel).name + ".backport.json"), {rel: digest(Path(snapshot))})
        elif cmd == "finish":
            finish(*(Path(s) for s in a))
        elif cmd == "verify":
            verify(*(Path(s) for s in a))
        else:
            raise ValueError("Unknown source-provenance command")
    except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as exc:
        sys.exit(f"source provenance: {exc}")
