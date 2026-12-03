#!/usr/bin/env python3

import sys
import tarfile
import unicodedata


def components(name: str, allow_parent: bool = False) -> list[str]:
    if not name or name.startswith("/") or any(c in name for c in '\\:<>"|?*'):
        raise ValueError(f"unsafe archive path: {name!r}")
    parts = [part for part in name.split("/") if part not in ("", ".")]
    for part in parts:
        if part == ".." and allow_parent:
            continue
        if part == ".." or part.endswith((" ", ".")) or any(ord(c) < 32 for c in part):
            raise ValueError(f"unsafe archive component: {name!r}")
        stem = part.split(".", 1)[0].upper()
        if stem in {"AUX", "CON", "CONIN$", "CONOUT$", "NUL", "PRN"} or (
            len(stem) == 4 and stem[:3] in ("COM", "LPT") and stem[3] in "123456789¹²³"
        ):
            raise ValueError(f"reserved archive component: {name!r}")
    return parts


def validated_root(archive: str) -> str:
    entries: dict[str, tarfile.TarInfo] = {}
    directories: set[str] = set()
    roots: set[str] = set()
    with tarfile.open(archive, "r:*") as source:
        for member in source:
            parts = components(member.name)
            if not parts:
                raise ValueError("archive member has no top-level name")
            if not (member.isfile() or member.isdir() or member.issym() or member.islnk()):
                raise ValueError(f"unsupported archive member type: {member.name}")
            name = "/".join(parts)
            previous = entries.get(name)
            if previous and not (previous.isdir() and member.isdir()):
                raise ValueError(f"duplicate archive member: {name}")
            entries[name] = member
            roots.add(parts[0])
            directories.update("/".join(parts[:i]) for i in range(1, len(parts)))

    if len(roots) != 1:
        raise ValueError("archive must contain exactly one top-level directory")
    root = roots.pop()
    directories.add(root)
    for name, member in entries.items():
        if not (member.issym() or member.islnk()):
            continue
        target = name.split("/")[:-1] if member.issym() else []
        for part in components(member.linkname, allow_parent=True):
            if part == "..":
                if len(target) <= 1:
                    raise ValueError(f"archive link escapes root: {name}")
                directories.add("/".join(target))
                target.pop()
            else:
                target.append(part)
            # Each intermediate component must be a real directory even if a
            # later '..' removes it from the normalized target.
            directories.update("/".join(target[:i]) for i in range(1, len(target)))
        if not target or target[0] != root:
            raise ValueError(f"archive link escapes root: {name}")
        if member.islnk():
            linked = entries.get("/".join(target))
            if not linked or not linked.isfile():
                raise ValueError(f"hard link has no regular target: {name}")
    # The same source archives are extracted on case-insensitive volumes.
    spellings: dict[str, str] = {}
    for path in directories.union(entries):
        key = unicodedata.normalize("NFD", path).casefold()
        previous = spellings.setdefault(key, path)
        if previous != path:
            raise ValueError(f"archive paths alias on a portable filesystem: {previous}, {path}")
    for name, member in entries.items():
        if not member.isdir() and name in directories:
            raise ValueError(f"archive path needs a real directory: {name}")
    return root


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} ARCHIVE", file=sys.stderr)
        return 2
    try:
        print(validated_root(sys.argv[1]))
    except (OSError, tarfile.TarError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
