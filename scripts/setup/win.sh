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
  patch \
  perl \
  p7zip \
  xz \
  bzip2

# uname -m is x86_64 on Windows ARM64 too (MSYS2 runs emulated); use MSYSTEM.
case "${MSYSTEM}" in
  CLANGARM64)
    pacman -S --noconfirm --needed \
      mingw-w64-clang-aarch64-toolchain \
      mingw-w64-clang-aarch64-cmake \
      mingw-w64-clang-aarch64-meson \
      mingw-w64-clang-aarch64-ninja \
      mingw-w64-clang-aarch64-pkgconf
    ;;
  *)
    pacman -S --noconfirm --needed \
      mingw-w64-x86_64-toolchain \
      mingw-w64-x86_64-cmake \
      mingw-w64-x86_64-meson \
      mingw-w64-x86_64-ninja \
      mingw-w64-x86_64-nasm \
      mingw-w64-x86_64-pkgconf
    ;;
esac

echo "✅ MSYS2 build tools are ready. Next: npm run build:win"
