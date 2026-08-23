#!/usr/bin/env python3

import posixpath
import sys
import tarfile


def validated_root(archive: str) -> str:
    with tarfile.open(archive, "r:*") as source:
        members = source.getmembers()

    roots: set[str] = set()
    for member in members:
        normalized = posixpath.normpath(member.name)
        if (
            member.name.startswith("/")
            or normalized in ("", ".", "..")
            or normalized.startswith("../")
        ):
            raise ValueError(f"unsafe archive member path: {member.name}")
        if not (member.isfile() or member.isdir() or member.issym() or member.islnk()):
            raise ValueError(f"unsupported archive member type: {member.name}")
        roots.add(normalized.split("/", 1)[0])

    if len(roots) != 1:
        raise ValueError("archive must contain exactly one top-level directory")

    root = next(iter(roots))
    for member in members:
        if not (member.issym() or member.islnk()):
            continue
        if not member.linkname or member.linkname.startswith("/"):
            raise ValueError(f"unsafe archive link target: {member.name} -> {member.linkname}")
        base = posixpath.dirname(member.name) if member.issym() else ""
        target = posixpath.normpath(posixpath.join(base, member.linkname))
        if target != root and not target.startswith(root + "/"):
            raise ValueError(f"archive link escapes root: {member.name} -> {member.linkname}")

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
