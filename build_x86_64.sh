#!/bin/bash
#
# Thin wrapper around the npm/native macOS x64 builder.
# On Apple Silicon the CLI runs scripts/macos/build.sh under arch -x86_64 /bin/bash.
#
set -euo pipefail
REPO_DIR=$(cd "$(dirname "$0")" && pwd)
cd "${REPO_DIR}"
export FFMPEG_REPO_DIR="${REPO_DIR}"
export FFMPEG_BUILD_OS=macos
export FFMPEG_BUILD_ARCH=x64
if command -v node >/dev/null 2>&1; then
  exec node scripts/cli.js build --os macos --arch x64 "$@"
fi
if [ "$(uname -m)" != "x86_64" ]; then
  echo "❌ build_x86_64.sh must run from an x86_64 shell when Node is unavailable."
  echo "   arch -x86_64 /bin/zsh"
  echo "   ./build_x86_64.sh"
  exit 1
fi
exec bash scripts/macos/build.sh "$@"
