#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
source "${SCRIPT_DIR}/../lib/common.sh"

export FFMPEG_BUILD_OS="${FFMPEG_BUILD_OS:-linux}"
case "$(uname -m)" in
  arm64|aarch64) export FFMPEG_BUILD_ARCH="${FFMPEG_BUILD_ARCH:-arm64}" ;;
  *) export FFMPEG_BUILD_ARCH="${FFMPEG_BUILD_ARCH:-x64}" ;;
esac

require_os linux
init_build "$@"
require_arch

export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH}"
require_host_tools
[ -x "${REPO_DIR}/ffmpeg_src/configure" ] || die "Missing ./ffmpeg_src"

trap cleanup_exit EXIT
setup_workspace
isolate_env
export PATH="${SOURCE}/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

export CC="${CC:-gcc}"
export CXX="${CXX:-g++}"
# Setting CFLAGS replaces autoconf's default "-g -O2", so keep -O2 explicit.
export CFLAGS="-O2 -fPIC ${CFLAGS:-}"
export CXXFLAGS="-O2 -fPIC ${CXXFLAGS:-}"
export CPPFLAGS="-I${SOURCE}/include ${CPPFLAGS:-}"
export LDFLAGS="-L${SOURCE}/lib ${LDFLAGS:-}"
CMAKE_PLATFORM_ARGS=(
  -DCMAKE_IGNORE_PATH="/usr/local/lib;/usr/local/include"
)
FFMPEG_EXTRA_LIBS=(-lstdc++ -lm -lpthread -ldl)
FFMPEG_PLATFORM_FLAGS=(--target-os=linux --enable-pic)
if [ "${TARGET_ARCH}" = "arm64" ]; then
  FFMPEG_PLATFORM_FLAGS+=(--enable-neon)
fi

build_or_reuse_deps
build_ffmpeg
install_artifacts
SUCCESS=true
cleanup_workspace
