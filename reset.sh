#!/bin/bash
#
# reset.sh - Remove cache, output and disk workspaces.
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

echo "✨ Repository reset complete!"
