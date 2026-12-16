#!/usr/bin/env python3

import io
import pathlib
import re
import subprocess
import tarfile
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent
VALIDATOR = ROOT / "verify-source-archive.py"
NOTICES = ROOT / "scripts" / "source-notices.py"


class OpenJpegMetadataTests(unittest.TestCase):
    def test_windows_pthread_fix_preserves_the_cached_prefix(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            pc = pathlib.Path(tmp) / "sw/lib/pkgconfig/libopenjp2.pc"
            pc.parent.mkdir(parents=True)
            for platform, flags, expected in (
                ("win", "-lm -l-lpthread -lz", "-lm -lpthread -lz"),
                ("win", "-lpthread", "-lpthread"),
                ("win", "-l-lpthread_extra", "-l-lpthread_extra"),
                ("linux", "-l-lpthread", "-l-lpthread"),
            ):
                with self.subTest(platform=platform, flags=flags):
                    original = f"Libs.private: {flags}\nCflags.private: -DOPJ_STATIC\n"
                    pc.write_text(original)
                    result = subprocess.check_output(
                        ["bash", "-euc", """
                        source scripts/lib/ffmpeg.sh
                        TARGET_OS=$1 SOURCE=$2/sw COMPILED=$2/compile
                        PKG_CONFIG_PATH=$SOURCE/lib/pkgconfig
                        prepare_openjpeg_pkg_config
                        printf '%s' "$PKG_CONFIG_PATH"
                        """, "test", platform, tmp],
                        cwd=ROOT, text=True,
                    )
                    self.assertEqual(pc.read_text(), original)
                    if flags == expected:
                        self.assertEqual(result, str(pc.parent))
                    else:
                        override = pathlib.Path(tmp) / "compile/ffmpeg-pkgconfig"
                        self.assertEqual(result, f"{override}:{pc.parent}")
                        self.assertEqual((override / pc.name).read_text(), original.replace(flags, expected))


class SourceNoticeTests(unittest.TestCase):
    def test_file_specific_notices_supplement_package_license(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            source = root / "source"
            files = {
                "LICENSE.TXT": "Package terms",
                "src/bdf/README": "BDF notice",
                "src/pcf/README": "PCF notice",
                "src/base/fthash.c": "/* Copyright holder. Permission is hereby granted. */",
            }
            for name, text in files.items():
                path = source / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
            subprocess.run(["python3", str(NOTICES), "record", str(root), "freetype",
                            "fixture", str(source)], check=True)
            result = (root / "freetype.txt").read_text()
            for name, text in files.items():
                self.assertIn(name, result)
                self.assertIn(text, result)

    def test_unrelated_header_cannot_replace_missing_package_terms(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "example.h").write_text("/* Copyright holder. Permission is hereby granted. */")
            result = subprocess.run(["python3", str(NOTICES), "record", str(root), "opus",
                                     "fixture", str(root)], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("no upstream license", result.stderr)


def create_archive(path: pathlib.Path, members: list[tuple[str, bytes | None, str | None]]) -> None:
    with tarfile.open(path, "w:gz") as archive:
        for name, data, link_target in members:
            info = tarfile.TarInfo(name)
            if link_target is not None:
                info.type = tarfile.SYMTYPE
                info.linkname = link_target
                archive.addfile(info)
            elif data is None:
                info.type = tarfile.DIRTYPE
                archive.addfile(info)
            else:
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))


class SourceArchivePolicyTests(unittest.TestCase):
    def validate(self, archive: pathlib.Path) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["python3", str(VALIDATOR), str(archive)],
            check=False,
            capture_output=True,
            text=True,
        )

    def test_accepts_single_root_with_internal_link(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = pathlib.Path(directory) / "safe.tar.gz"
            create_archive(
                archive,
                [
                    ("safe/", None, None),
                    ("safe/target.txt", b"ok", None),
                    ("safe/link.txt", None, "target.txt"),
                ],
            )
            result = self.validate(archive)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), "safe")

    def test_rejects_parent_traversal(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = pathlib.Path(directory) / "traversal.tar.gz"
            create_archive(archive, [("../escape.txt", b"bad", None)])
            self.assertNotEqual(self.validate(archive).returncode, 0)

    def test_rejects_absolute_path(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = pathlib.Path(directory) / "absolute.tar.gz"
            create_archive(archive, [("/tmp/escape.txt", b"bad", None)])
            self.assertNotEqual(self.validate(archive).returncode, 0)

    def test_rejects_escaping_link(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = pathlib.Path(directory) / "link.tar.gz"
            create_archive(
                archive,
                [
                    ("safe/", None, None),
                    ("safe/link.txt", None, "../../escape.txt"),
                ],
            )
            self.assertNotEqual(self.validate(archive).returncode, 0)

    def test_rejects_multiple_roots(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = pathlib.Path(directory) / "roots.tar.gz"
            create_archive(
                archive,
                [("one/file.txt", b"one", None), ("two/file.txt", b"two", None)],
            )
            self.assertNotEqual(self.validate(archive).returncode, 0)

    def test_rejects_special_file_types(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = pathlib.Path(directory) / "fifo.tar.gz"
            with tarfile.open(archive, "w:gz") as target:
                directory_info = tarfile.TarInfo("safe/")
                directory_info.type = tarfile.DIRTYPE
                target.addfile(directory_info)
                fifo = tarfile.TarInfo("safe/pipe")
                fifo.type = tarfile.FIFOTYPE
                target.addfile(fifo)
            self.assertNotEqual(self.validate(archive).returncode, 0)

    def test_source_lock_manifests_are_well_formed_and_unique(self) -> None:
        checksums: set[str] = set()
        for line in (ROOT / "source-checksums.sha256").read_text().splitlines():
            digest, filename = line.split()
            self.assertRegex(digest, r"^[0-9a-f]{64}$")
            self.assertNotIn(filename, checksums)
            checksums.add(filename)

        git_locks: set[tuple[str, str]] = set()
        for line in (ROOT / "source-git-locks.txt").read_text().splitlines():
            name, ref, commit = line.split()
            self.assertTrue(re.fullmatch(r"[0-9a-f]{40}", commit))
            self.assertNotIn((name, ref), git_locks)
            git_locks.add((name, ref))

    def test_every_pinned_source_has_a_lock(self) -> None:
        """Both dependency sets (default and --use-hardcoded) must be fully locked."""
        checksums = {line.split()[1] for line in (ROOT / "source-checksums.sha256").read_text().splitlines()}
        git_locks = {tuple(line.split()[:2]) for line in (ROOT / "source-git-locks.txt").read_text().splitlines()}
        # Run every build_* recipe with stubbed fetchers that print what they would
        # fetch and then stop the recipe, so no network or compiler is needed.
        script = r"""
set -eu
log() { :; }
die() { echo "die: $*" >&2; exit 1; }
prepare_tarball() { echo "tarball $(basename "$3")"; exit 0; }
prepare_git() { echo "git $1 $2"; exit 0; }
USE_HARDCODED="$1"; TARGET_OS=macos; TARGET_ARCH=arm64
source "$2/scripts/lib/versions.sh"
source "$2/scripts/lib/deps.sh"
for fn in $(declare -F | awk '{print $3}' | grep '^build_' | grep -v -x -e build_all_deps -e build_or_reuse_deps); do
  ( "$fn" )
done
"""
        for hardcoded in ("false", "true"):
            with self.subTest(hardcoded=hardcoded):
                result = subprocess.run(
                    ["bash", "-c", script, "lock-check", hardcoded, str(ROOT)],
                    check=False,
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                fetched = [line.split() for line in result.stdout.splitlines()]
                self.assertGreaterEqual(len(fetched), 25, result.stdout)
                for entry in fetched:
                    if entry[0] == "tarball":
                        self.assertIn(entry[1], checksums, f"no checksum lock for {entry[1]}")
                    else:
                        self.assertIn((entry[1], entry[2]), git_locks, f"no git lock for {entry[1]} {entry[2]}")


if __name__ == "__main__":
    unittest.main()
