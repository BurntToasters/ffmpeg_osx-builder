"""Create or update a release draft from successful build receipts."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"
TARGETS = {
    f"{os_name}-{arch}": f"ffmpeg_{archive_os}_{arch}.7z"
    for os_name, archive_os in (("macos", "macOS"), ("linux", "linux"), ("win", "win"))
    for arch in ("arm64", "x64")
}
LIBMPV_TARGETS = {
    f"{os_name}-{arch}": f"libmpv_{archive_os}_{arch}.7z"
    for os_name, archive_os in (("macos", "macOS"), ("linux", "linux"), ("win", "win"))
    for arch in ("arm64", "x64")
}


def output(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True).strip()


def digest(path):
    with path.open("rb") as file:
        value = hashlib.sha256()
        for block in iter(lambda: file.read(1024 * 1024), b""):
            value.update(block)
        return value.hexdigest()


def make_ci_receipt(target):
    archive = TARGETS[target]
    receipt = dict(commit=output("git", "rev-parse", "HEAD"), target=target,
                   status="success", smoke="passed", archive="dist/" + archive,
                   sha256=digest(DIST / archive))
    (DIST / f"{target}.json").write_text(json.dumps(receipt) + "\n")


def load_receipts(ci):
    if ci:
        commit = os.environ["GITHUB_SHA"]
        targets = {name: json.loads((DIST / f"{name}.json").read_text()) for name in TARGETS}
        if any(row["commit"] != commit for row in targets.values()):
            raise ValueError("CI receipts came from different source commits")
    else:
        report = json.loads((DIST / "dbuild-report.json").read_text())
        if report["success"] is not True:
            raise ValueError("The six-target build has not passed")
        commit, targets = report["commit"], report["targets"]
    if not re.fullmatch(r"[0-9a-f]{40}", commit) or set(targets) != set(TARGETS):
        raise ValueError("Missing source commit or incomplete target set")
    version = output("git", "show", f"{commit}:ffmpeg_src/RELEASE")
    if not ci and report["version"] != version:
        raise ValueError("The build report version differs from the source release")
    if not re.fullmatch(r"[0-9]+(?:\.[0-9]+)+", version):
        raise ValueError("Invalid FFmpeg release version")
    for name, archive in TARGETS.items():
        row = targets[name]
        if (row["target"], row["status"], row["smoke"], row["archive"]) != (
            name, "success", "passed", f"dist/{archive}"
        ):
            raise ValueError(f"Incomplete smoke evidence for {name}")
    return commit, "v" + version, targets


def load_libmpv_receipts():
    report_path = DIST / "libmpv-report.json"
    if report_path.is_symlink() or not report_path.is_file():
        raise ValueError(f"Missing regular libmpv report {report_path}")
    report_bytes = report_path.read_bytes()
    try:
        report = json.loads(report_bytes)
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ValueError(f"Invalid libmpv report: {error}") from error
    if not isinstance(report, dict) or report.get("success") is not True:
        raise ValueError("The six-target libmpv build has not passed")
    commit = report.get("commit")
    if not isinstance(commit, str) or not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("The libmpv report has no valid source commit")
    version = output("git", "show", f"{commit}:ffmpeg_src/RELEASE")
    if not re.fullmatch(r"[0-9]+(?:\.[0-9]+)+", version) or report.get("version") != version:
        raise ValueError("The libmpv report version differs from its source commit")
    targets = report.get("targets")
    if not isinstance(targets, dict) or set(targets) != set(LIBMPV_TARGETS):
        raise ValueError("The libmpv report does not contain exactly six targets")
    for name, archive in LIBMPV_TARGETS.items():
        row = targets[name]
        if not isinstance(row, dict) or (
            row.get("target"), row.get("status"), row.get("smoke"),
            row.get("archive"), row.get("expected_archive")
        ) != (name, "success", "passed", f"dist/{archive}", f"dist/{archive}"):
            raise ValueError(f"Incomplete smoke evidence for {name}")
        if not isinstance(row.get("sha256"), str) or not re.fullmatch(r"[0-9a-f]{64}", row["sha256"]):
            raise ValueError(f"Invalid archive SHA-256 for {name}")
    return commit, f"libmpv-{version}", targets, report_bytes


def verify_archive_files(targets, archive_names, stage=None):
    assets = []
    for name, archive in archive_names.items():
        src = DIST / archive
        if src.is_symlink() or not src.is_file() or src.stat().st_size == 0:
            raise ValueError(f"Missing regular archive {src}")
        candidate = src if stage is None else stage / archive
        if stage is not None:
            shutil.copyfile(src, candidate)
        if digest(candidate) != targets[name]["sha256"]:
            raise ValueError(f"Archive differs from its smoke receipt: {archive}")
        assets.append(str(candidate))
    return assets


def verify_remote_tag(tag, commit):
    # Matching refs also succeeds with an empty result for a new tag.
    repo = "repos/{owner}/{repo}/git"
    refs = json.loads(output("gh", "api", f"{repo}/matching-refs/tags/{tag}"))
    for ref in refs:
        if ref["ref"] != f"refs/tags/{tag}":
            continue
        obj = ref["object"]
        while obj["type"] == "tag":
            obj = json.loads(output("gh", "api", f"{repo}/tags/{obj['sha']}"))["object"]
        if obj["type"] != "commit" or obj["sha"] != commit:
            raise ValueError(f"Remote tag {tag} differs from audited commit {commit}")


def draft(ci=False, libmpv=False, validate_only=False):
    report_bytes = None
    if libmpv:
        if ci:
            raise ValueError("--ci-receipts cannot be combined with --libmpv")
        commit, tag, targets, report_bytes = load_libmpv_receipts()
        archive_names = LIBMPV_TARGETS
    else:
        commit, tag, targets = load_receipts(ci)
        archive_names = TARGETS

    if validate_only:
        verify_archive_files(targets, archive_names)
        if report_bytes is None:
            print(f"Validated {tag} at {commit}: six archive hashes passed.")
        else:
            report_sha = hashlib.sha256(report_bytes).hexdigest()
            print(f"Validated {tag} at {commit}: six archive hashes passed; libmpv-report.json SHA-256 {report_sha}.")
        return

    with tempfile.TemporaryDirectory(prefix="ffmpeg-release-") as scratch:
        stage = Path(scratch)
        assets = verify_archive_files(targets, archive_names, stage)
        if report_bytes is not None:
            report = stage / "libmpv-report.json"
            report.write_bytes(report_bytes)
            if report.read_bytes() != report_bytes:
                raise ValueError("Staged libmpv report differs from the validated report")
            assets.append(str(report))
        notes = stage / "CHANGELOG.md"
        notes.write_bytes(subprocess.check_output(["git", "show", f"{commit}:CHANGELOG.md"], cwd=ROOT))
        verify_remote_tag(tag, commit)
        result = subprocess.run(["gh", "release", "view", tag, "--json", "isDraft"],
                                cwd=ROOT, text=True, capture_output=True)
        flags = ["--draft", "--target", commit, "--title", tag, "--notes-file", str(notes)]
        if result.returncode == 0:
            if json.loads(result.stdout)["isDraft"] is not True:
                raise ValueError(f"Release {tag} is already published")
            subprocess.run(["gh", "release", "edit", tag, *flags], cwd=ROOT, check=True)
            subprocess.run(["gh", "release", "upload", tag, *assets, "--clobber"], cwd=ROOT, check=True)
        else:
            subprocess.run(["gh", "release", "create", tag, *flags, *assets], cwd=ROOT, check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--record-ci-smoke", choices=TARGETS)
    group.add_argument("--ci-receipts", action="store_true")
    parser.add_argument("--libmpv", action="store_true", help="draft from dist/libmpv-report.json")
    parser.add_argument("--validate-only", action="store_true",
                        help="verify local receipts and archive hashes without contacting GitHub")
    args = parser.parse_args()
    if args.record_ci_smoke:
        if args.libmpv or args.validate_only:
            parser.error("--record-ci-smoke cannot be combined with --libmpv or --validate-only")
        make_ci_receipt(args.record_ci_smoke)
    else:
        if args.libmpv and args.ci_receipts:
            parser.error("--ci-receipts cannot be combined with --libmpv")
        draft(args.ci_receipts, args.libmpv, args.validate_only)
