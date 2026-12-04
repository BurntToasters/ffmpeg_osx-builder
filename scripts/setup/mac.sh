#!/usr/bin/env bash
# Local (non-CI) host tools for macOS builds.
set -euo pipefail

echo "🔧 Setting up macOS build tools..."

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Installing Xcode Command Line Tools (GUI prompt)..."
  xcode-select --install || true
  echo "Finish the Command Line Tools installer, then run: npm run setup:mac"
  exit 1
fi

if ! command -v brew >/dev/null 2>&1; then
  echo "❌ Homebrew is required. Install it from https://brew.sh"
  exit 1
fi

brew install autoconf automake libtool cmake nasm pkg-config sevenzip gperf python3 meson ninja

if [ "$(uname -m)" = "arm64" ]; then
  echo "Installing Rosetta (needed for npm run build:mac:x64)..."
  softwareupdate --install-rosetta --agree-to-license || true
fi

echo "✅ macOS build tools are ready. Next: npm run build:mac"
