#!/usr/bin/env bash
# Local (non-CI) host tools for Debian/Ubuntu builds.
set -euo pipefail

echo "🔧 Setting up Debian/Ubuntu build tools..."

if [ ! -f /etc/os-release ]; then
  echo "❌ /etc/os-release is missing; this does not look like a Debian-family system."
  exit 1
fi

# shellcheck disable=SC1091
. /etc/os-release
case "${ID}" in
  debian|ubuntu|linuxmint|pop|raspbian|elementary|zorin|neon)
    ;;
  *)
  echo "❌ setup:deb is for Debian/Ubuntu (and derivatives). Detected ID=${ID}."
  echo "   Fedora/Arch and other distros are not supported."
  exit 1
    ;;
esac

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
  if ! command -v sudo >/dev/null 2>&1; then
    echo "❌ Run as root or install sudo."
    exit 1
  fi
  SUDO="sudo"
fi

${SUDO} apt-get update
${SUDO} apt-get install -y \
  build-essential \
  autoconf \
  automake \
  libtool \
  cmake \
  nasm \
  pkg-config \
  python3 \
  git \
  curl \
  perl \
  gperf \
  meson \
  libasound2-dev \
  libssl-dev \
  ninja-build \
  p7zip-full

if ! ${SUDO} apt-get install -y 7zip; then
  echo "ℹ️  Package '7zip' is Ubuntu 24.04+; p7zip-full (7z) is enough for npm run pack."
fi

echo "✅ Debian/Ubuntu build tools are ready. Next: npm run build:linux"
