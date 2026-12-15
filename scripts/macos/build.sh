#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
source "${SCRIPT_DIR}/../lib/common.sh"

export FFMPEG_BUILD_OS="${FFMPEG_BUILD_OS:-macos}"
case "$(uname -m)" in
  arm64|aarch64) export FFMPEG_BUILD_ARCH="${FFMPEG_BUILD_ARCH:-arm64}" ;;
  *) export FFMPEG_BUILD_ARCH="${FFMPEG_BUILD_ARCH:-x64}" ;;
esac

require_os macos
init_build "$@"
require_arch

# Keep every dependency and final binary runnable on macOS 15 and newer.
export MACOSX_DEPLOYMENT_TARGET=15.0

BREW_PREFIX=$(brew --prefix 2>/dev/null || echo "/opt/homebrew")
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:${BREW_PREFIX}/bin:${PATH}"

require_host_tools
[ -x "${REPO_DIR}/ffmpeg_src/configure" ] || die "Missing ./ffmpeg_src"

trap cleanup_exit EXIT
setup_workspace
isolate_env
export PATH="${SOURCE}/bin:/usr/bin:/bin:/usr/sbin:/sbin:${BREW_PREFIX}/bin"

CMAKE_IGNORE_PATH="${BREW_PREFIX}/lib;${BREW_PREFIX}/include;/usr/local/lib;/usr/local/include"
export OBJC="${OBJC:-/usr/bin/clang}"
export AR=/usr/bin/ar
export RANLIB=/usr/bin/ranlib
export STRIP=/usr/bin/strip
export NM=/usr/bin/nm

if [ "${TARGET_ARCH}" = "x64" ]; then
  export CC="/usr/bin/clang -arch x86_64"
  export CXX="/usr/bin/clang++ -arch x86_64"
  export OBJC="/usr/bin/clang -arch x86_64"
  # Setting CFLAGS replaces autoconf's default "-g -O2", so keep -O2 explicit.
  export CFLAGS="-O2 -arch x86_64 -mmacosx-version-min=15.0"
  export CXXFLAGS="-O2 -arch x86_64 -mmacosx-version-min=15.0"
  export CPPFLAGS="-arch x86_64 -I${SOURCE}/include"
  export LDFLAGS="-arch x86_64 -mmacosx-version-min=15.0 -L${SOURCE}/lib"
  CMAKE_PLATFORM_ARGS=(
    -DCMAKE_OSX_ARCHITECTURES=x86_64
    -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0
    -DCMAKE_C_COMPILER=/usr/bin/clang
    -DCMAKE_CXX_COMPILER=/usr/bin/clang++
    -DCMAKE_C_FLAGS="-arch x86_64"
    -DCMAKE_CXX_FLAGS="-arch x86_64"
    -DCMAKE_EXE_LINKER_FLAGS="-arch x86_64"
    -DCMAKE_SHARED_LINKER_FLAGS="-arch x86_64"
    -DCMAKE_IGNORE_PATH="${CMAKE_IGNORE_PATH}"
  )
  FFMPEG_EXTRA_CFLAGS=(-arch x86_64 -mmacosx-version-min=15.0)
  FFMPEG_EXTRA_LDFLAGS=(-arch x86_64 -mmacosx-version-min=15.0 -framework VideoToolbox)
  FFMPEG_EXTRA_LIBS=(-liconv -lc++ -framework CoreText)
  FFMPEG_PLATFORM_FLAGS=(--target-os=darwin --enable-videotoolbox)
else
  export CC=/usr/bin/clang
  export CXX=/usr/bin/clang++
  # Setting CFLAGS replaces autoconf's default "-g -O2", so keep -O2 explicit.
  export CFLAGS="-O2 -mmacosx-version-min=15.0"
  export CXXFLAGS="-O2 -mmacosx-version-min=15.0"
  export CPPFLAGS="-I${SOURCE}/include"
  export LDFLAGS="-mmacosx-version-min=15.0 -L${SOURCE}/lib"
  CMAKE_PLATFORM_ARGS=(
    -DCMAKE_OSX_ARCHITECTURES=arm64
    -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0
    -DCMAKE_C_COMPILER=/usr/bin/clang
    -DCMAKE_CXX_COMPILER=/usr/bin/clang++
    -DCMAKE_IGNORE_PATH="${CMAKE_IGNORE_PATH}"
  )
  FFMPEG_EXTRA_CFLAGS=(-mmacosx-version-min=15.0)
  FFMPEG_EXTRA_LDFLAGS=(-mmacosx-version-min=15.0 -framework VideoToolbox)
  FFMPEG_EXTRA_LIBS=(-liconv -lc++ -framework CoreText)
  FFMPEG_PLATFORM_FLAGS=(--target-os=darwin --enable-videotoolbox --enable-neon)
fi

# FreeType 2.15 auto-detects Apple's optional HVF font library on newer SDKs.
# Its configure script has no --without-hvf and otherwise exports -lhvf to FFmpeg.
export ac_cv_header_hvf_Scaler_h=no
build_or_reuse_deps
build_ffmpeg
install_artifacts
SUCCESS=true
cleanup_workspace
