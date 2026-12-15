#!/usr/bin/env python3
"""Collect upstream notices from selected, locked build inputs and bind them to the output."""
import hashlib
import json
import os
import re
import sys
import tempfile
from pathlib import Path

NOTICE = "THIRD-PARTY-NOTICES.txt"
TITLE = "FFmpeg builder source notices v1"
NAME = re.compile(r"^(copying|copyright|licen[cs]es?|notices?|patents?|authors)(?:$|[._-])", re.I)
TERMS = re.compile(r"^(copying|copyright|licen[cs]e|notice)", re.I)
LEGAL_BLOCK = re.compile(rb"/\*[^*]*\*+(?:[^/*][^*]*\*+)*/", re.S)
LINE_COMMENTS = re.compile(rb"(?:^[ \t]*//[^\r\n]*(?:\r?\n|$))+", re.M)
ASM_COMMENTS = re.compile(rb"(?:^[ \t]*(?:;|@|#)[^\r\n]*(?:\r?\n|$))+", re.M)
PERMISSION = re.compile(rb"permission is hereby|redistribution and use|permission to use|redistributions in binary|acknowledg.{0,20}documentation", re.I)
FREETYPE_NOTICES = {"docs/ftl.txt", "docs/gplv2.txt", "src/bdf/readme", "src/pcf/readme"}
# Some inputs ship their license in source headers rather than a separate file.
HEADER_LICENSES = {"libdrm", "nv-codec-headers", "AMF-headers"}
IJG = {
    "jfdctfst.c": "ead72c605ae80a82034ed59f84f41c7b501968798c9f0b4b39161c31a0c01deb",
    "jfdctint_template.c": "09920f49711889af8d0ae166c57b22b9451985e619ae887c72fae22df105bd99",
    "jrevdct.c": "7e8d6215664de8f620e94a7d6304f19675bc5174a9db4cb86611749e188c35bc",
}


def atomic_text(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
    try:
        tmp.write_bytes(text.encode("utf-8"))
        if path.name == NOTICE:
            tmp.chmod(0o644)
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def decode(raw):
    try:
        return raw.decode("utf-8-sig")
    except UnicodeDecodeError:
        return raw.decode("latin-1")


def record(output, component, identity, directory):
    root = Path(directory)
    documents = {}
    has_terms = False
    for parent, dirs, filenames in os.walk(root):
        dirs[:] = sorted(d for d in dirs if d != ".git" and not (Path(parent) / d).is_symlink())
        for name in sorted(filenames):
            p = Path(parent) / name
            rel = p.relative_to(root)
            named = NAME.match(name)
            license_dir = any(part.lower() in {"licenses", "licences"} for part in rel.parts[:-1])
            freetype_terms = component == "freetype" and rel.as_posix().lower() in FREETYPE_NOTICES
            # Individual files can carry additional grants even with a package license.
            suffix = p.suffix.lower()
            asm = suffix in {".s", ".asm", ".inc"}
            inline = asm or suffix in {".c", ".h", ".cpp", ".cc", ".hpp", ".hh", ".m", ".mm"}
            if suffix in {".py", ".sh", ".pl", ".js"}:
                continue
            if not (named or license_dir or freetype_terms or inline) or p.is_symlink() or not p.is_file():
                continue
            if inline and not named and not license_dir:
                with p.open("rb") as f:
                    prefix = f.read(32768)
                blocks = LEGAL_BLOCK.findall(prefix) + LINE_COMMENTS.findall(prefix)
                if asm:
                    blocks.extend(ASM_COMMENTS.findall(prefix))
                for v in blocks:
                    if b"copyright" not in v.lower() or not PERMISSION.search(v):
                        continue
                    documents.setdefault(decode(v), set()).add(rel.as_posix())
                    has_terms |= component in HEADER_LICENSES
            else:
                raw = p.read_bytes()
                if b"\0" in raw or not raw.strip():
                    continue
                documents.setdefault(decode(raw), set()).add(rel.as_posix())
                has_terms |= bool(TERMS.match(name) or license_dir or freetype_terms)
    if not has_terms:
        raise ValueError(f"{component}: no upstream license or permission text found")
    parts = [f"Component: {component}\nSource: {identity}\n"]
    if component == "ffmpeg":
        parts.append("This software is based in part on the work of the Independent JPEG Group.")
        changed = []
        for name, baseline in IJG.items():
            relpath = "libavcodec/" + name
            actual = digest(root / relpath) if (root / relpath).exists() else "removed"
            if actual != baseline:
                changed.append((relpath, actual))
        if changed:
            # Carry the distributor's actual change description for modified IJG sources.
            note = (root / "IJG-CHANGES.txt").read_text(encoding="utf-8")
            if any(name not in note or sha not in note for name, sha in changed):
                raise ValueError("IJG-CHANGES.txt must identify each changed IJG source and its SHA-256")
            parts.append(note)
        else:
            parts.append("The three IJG files named in FFmpeg LICENSE.md match upstream FFmpeg n9.1.")
    for text, paths in sorted(documents.items(), key=lambda item: min(item[1])):
        parts.extend(["Files: " + ", ".join(sorted(paths)), text.rstrip() + "\n"])
    key = component.replace("/", "__")
    if not re.fullmatch(r"[A-Za-z0-9._-]+", key):
        raise ValueError(f"Invalid component name {component}")
    atomic_text(Path(output) / (key + ".txt"), "\n".join(parts))


def collected(directory):
    paths = sorted(Path(directory).glob("*.txt"))
    if not paths:
        raise ValueError(f"No source notices under {directory}")
    return "\n".join(p.read_text(encoding="utf-8") for p in paths)


def shipped(product, platform):
    if product == "ffmpeg":
        suffix = ".exe" if platform == "win" else ""
        return [n + suffix for n in ("ffmpeg", "ffprobe")]
    if product != "libmpv":
        raise ValueError("Unknown product: " + product)
    library = {"win": "libmpv-2.dll", "linux": "libmpv.so.2", "macos": "libmpv.2.dylib"}[platform]
    names = [library] + ["include/mpv/" + h + ".h" for h in ("client", "render", "render_gl", "render_d3d11", "stream_cb")]
    return names + (["libmpv.dll.a"] if platform == "win" else [])


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def header(directory, product, platform, arch):
    if platform not in ("macos", "linux", "win") or arch not in ("x64", "arm64"):
        raise ValueError("Unknown target")
    lines = [TITLE, f"Product: {product}", f"Target: {platform}/{arch}"]
    for name in shipped(product, platform):
        p = Path(directory) / name
        if p.is_symlink() or not p.is_file() or not p.stat().st_size:
            raise ValueError("Missing or invalid build artifact: " + name)
        lines.append(f"SHA256 {digest(p)}  {name}")
    return "\n".join(lines)


def finish(directory, product, platform, arch, deps, parts):
    required = ["ffmpeg"] if product == "ffmpeg" else ["ffmpeg", "mpv", "libplacebo"]
    if not all((Path(parts) / (key + ".txt")).is_file() for key in required):
        raise ValueError("Missing product source notices")
    text = Path(deps).read_text(encoding="utf-8") + "\n" + collected(parts)
    body = ("Notices from this build's source inputs.\n\n" + text).replace("\r\n", "\n").replace("\r", "\n")
    record = Path(parts) / "build-source.json"
    if record.is_file():
        body = "Build source record: " + record.read_text(encoding="utf-8").strip() + "\n" + body
    checksum = hashlib.sha256(body.encode("utf-8")).hexdigest()
    atomic_text(Path(directory) / NOTICE,
                header(directory, product, platform, arch) + f"\nNotice-SHA256: {checksum}\n\n" + body)


def verify(directory, product, platform, arch):
    p = Path(directory) / NOTICE
    if p.is_symlink() or not p.is_file():
        raise ValueError(f"Missing {NOTICE}. Rebuild this target to collect its source notices.")
    actual, sep, text = p.read_text(encoding="utf-8").partition("\n\n")
    checksum = hashlib.sha256(text.encode("utf-8")).hexdigest()
    expected = header(directory, product, platform, arch) + f"\nNotice-SHA256: {checksum}"
    if not sep or not text.strip() or actual != expected:
        raise ValueError("Build notices do not match these artifacts. Rebuild this target.")


if __name__ == "__main__":
    try:
        command, *args = sys.argv[1:]
        if command == "merge":
            output, parts = args
            patches = {}
            for f in sorted(Path(parts).glob("*.backport.json")):
                patches.update(json.loads(f.read_text(encoding="utf-8")))
            atomic_text(Path(output), "Dependency backports: " + json.dumps(patches, sort_keys=True) + "\n" + collected(parts))
        else:
            {"record": record, "finish": finish, "verify": verify}[command](*args)
    except (ValueError, KeyError, OSError, TypeError) as exc:
        sys.exit(f"source notices: {exc}")
