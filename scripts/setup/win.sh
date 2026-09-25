#!/usr/bin/env bash
# Local (non-CI) host tools for Windows MSYS2 builds.
set -euo pipefail

echo "🔧 Setting up MSYS2 build tools..."

if [ -z "${MSYSTEM:-}" ]; then
  echo "❌ This script must run inside MSYS2."
  exit 1
fi

pacman -S --noconfirm --needed \
  git \
  curl \
  python \
  autoconf \
  automake \
  libtool \
  make \
  perl \
  p7zip \
  xz \
  bzip2

case "$(uname -m)" in
  aarch64|arm64)
    pacman -S --noconfirm --needed \
      mingw-w64-clang-aarch64-toolchain \
      mingw-w64-clang-aarch64-cmake \
      mingw-w64-clang-aarch64-nasm \
      mingw-w64-clang-aarch64-pkgconf
    ;;
  *)
    pacman -S --noconfirm --needed \
      mingw-w64-x86_64-toolchain \
      mingw-w64-x86_64-cmake \
      mingw-w64-x86_64-nasm \
      mingw-w64-x86_64-pkgconf
    ;;
esac

echo "✅ MSYS2 build tools are ready. Next: npm run build:win"
