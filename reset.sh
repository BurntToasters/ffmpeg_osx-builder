#!/bin/zsh
#
# reset.sh - Clean up the repository by removing cache and output binary directories,
# and ejecting the build Ramdisk if it is currently mounted.
#

# Fail on error
set -o errexit
set -o pipefail
set -o nounset

# Root directory of this repository
REPO_DIR=$(pwd)

echo "♻️ Resetting repository..."

# Remove src_cache
if [ -d "${REPO_DIR}/src_cache" ]; then
  echo "🗑️ Removing src_cache..."
  rm -rf "${REPO_DIR}/src_cache"
fi

# Remove bin
if [ -d "${REPO_DIR}/bin" ]; then
  echo "🗑️ Removing bin..."
  rm -rf "${REPO_DIR}/bin"
fi

# Clean up/eject Ramdisk if mounted
if df | grep -q "/Volumes/tempdisk"; then
  echo "⏏ Ejecting build Ramdisk..."
  diskutil eject "/Volumes/tempdisk" || true
fi

echo "✨ Repository reset complete!"
