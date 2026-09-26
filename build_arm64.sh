#!/bin/bash
#
# Thin wrapper around the npm/native macOS arm64 builder.
#
set -euo pipefail
REPO_DIR=$(cd "$(dirname "$0")" && pwd)
cd "${REPO_DIR}"
export FFMPEG_REPO_DIR="${REPO_DIR}"
export FFMPEG_BUILD_OS=macos
export FFMPEG_BUILD_ARCH=arm64
if command -v node >/dev/null 2>&1; then
  exec node scripts/cli.js build --os macos --arch arm64 "$@"
fi
exec bash scripts/macos/build.sh "$@"
