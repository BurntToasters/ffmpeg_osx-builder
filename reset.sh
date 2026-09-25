#!/bin/bash
#
# reset.sh - Remove cache, output, workspaces, and eject a macOS ramdisk.
#
set -euo pipefail
REPO_DIR=$(cd "$(dirname "$0")" && pwd)
cd "${REPO_DIR}"
if command -v node >/dev/null 2>&1; then
  exec node scripts/cli.js reset
fi

echo "♻️ Resetting repository..."
for directory in src_cache bin work dist; do
  if [ -d "${REPO_DIR}/${directory}" ]; then
    echo "🗑️ Removing ${directory}..."
    rm -rf "${REPO_DIR}/${directory}"
  fi
done

if command -v df >/dev/null 2>&1; then
  for mount in /Volumes/tempdisk /Volumes/tempdisk-arm64 /Volumes/tempdisk-x64; do
    if df | grep -q "${mount}"; then
      echo "⏏ Ejecting ${mount}..."
      diskutil eject "${mount}" || true
    fi
  done
fi

echo "✨ Repository reset complete!"
