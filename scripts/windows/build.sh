#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
source "${SCRIPT_DIR}/../lib/common.sh"

export FFMPEG_BUILD_OS="${FFMPEG_BUILD_OS:-win}"
# host_machine, not uname -m: MSYS2 reports x86_64 on Windows ARM64.
case "$(host_machine)" in
  arm64|aarch64) export FFMPEG_BUILD_ARCH="${FFMPEG_BUILD_ARCH:-arm64}" ;;
  *) export FFMPEG_BUILD_ARCH="${FFMPEG_BUILD_ARCH:-x64}" ;;
esac

require_os win
init_build "$@"
require_arch

if [ -z "${MSYSTEM:-}" ]; then
  die "Windows builds must run inside MSYS2 (MINGW64 or CLANGARM64)."
fi
if [ "${TARGET_ARCH}" = "arm64" ] && [ "${MSYSTEM}" != "CLANGARM64" ]; then
  die "win-arm64 requires MSYSTEM=CLANGARM64 (got ${MSYSTEM})."
fi
if [ "${TARGET_ARCH}" = "x64" ] && [ "${MSYSTEM}" != "MINGW64" ]; then
  die "win-x64 requires MSYSTEM=MINGW64 (got ${MSYSTEM})."
fi

if [ -z "${MINGW_PREFIX:-}" ]; then
  if [ "${MSYSTEM}" = "CLANGARM64" ]; then
    MINGW_PREFIX=/clangarm64
  else
    MINGW_PREFIX=/mingw64
  fi
  export MINGW_PREFIX
fi
if [ -z "${MINGW_CHOST:-}" ]; then
  if [ "${MSYSTEM}" = "CLANGARM64" ]; then
    MINGW_CHOST=aarch64-w64-mingw32
  else
    MINGW_CHOST=x86_64-w64-mingw32
  fi
fi
if [ -z "${MINGW_PACKAGE_PREFIX:-}" ]; then
  if [ "${MSYSTEM}" = "CLANGARM64" ]; then
    MINGW_PACKAGE_PREFIX=mingw-w64-clang-aarch64
  else
    MINGW_PACKAGE_PREFIX=mingw-w64-x86_64
  fi
fi
HOST_TRIPLET="${MINGW_CHOST}"

# Leave MSYS2's automatic POSIX->Windows argument conversion on: native
# MINGW tools (curl, cmake, gcc) cannot open /c/... paths themselves.
unset MSYS2_ARG_CONV_EXCL || true
export PATH="${MINGW_PREFIX}/bin:/usr/bin:/bin:${PATH}"

require_host_tools
[ -x "${REPO_DIR}/ffmpeg_src/configure" ] || die "Missing ./ffmpeg_src"

trap cleanup_exit EXIT
setup_workspace
isolate_env
export PATH="${SOURCE}/bin:${MINGW_PREFIX}/bin:/usr/bin:/bin"

prepare_prefix() {
  if [ "${MSYSTEM}" = "CLANGARM64" ]; then
    # FFmpeg's libsnappy check and zimg.pc hard-code -lstdc++, but the LLVM
    # MinGW toolchain only ships libc++. Alias it inside the isolated prefix.
    [ -f "${MINGW_PREFIX}/lib/libc++.a" ] || die "Missing ${MINGW_PREFIX}/lib/libc++.a"
    mkdir -p "${SOURCE}/lib"
    cp "${MINGW_PREFIX}/lib/libc++.a" "${SOURCE}/lib/libstdc++.a"
  fi
}

if [ "${MSYSTEM}" = "CLANGARM64" ]; then
  export CC="${CC:-clang}"
  export CXX="${CXX:-clang++}"
  # MSYS2 libc++.a bundles libc++abi but not libunwind.
  FFMPEG_EXTRA_LIBS=(-lc++ -lunwind)
  FFMPEG_EXTRA_LDFLAGS=(-static)
else
  export CC="${CC:-gcc}"
  export CXX="${CXX:-g++}"
  FFMPEG_EXTRA_LIBS=(-lstdc++)
  FFMPEG_EXTRA_LDFLAGS=(-static -static-libgcc -static-libstdc++)
fi
# MSYS2 GCC 15+ defaults to C23, where K&R declarations such as libiconv's
# `extern size_t mbrtowc ();` become conflicting prototypes. Pin gnu17 for C
# deps (the Linux runners' GCC 13 default); projects that need a newer
# standard pass their own -std= after CFLAGS.
C_STD_FLAGS="-std=gnu17"
if [ "${MSYSTEM}" != "CLANGARM64" ]; then
  # GCC 14+ also made incompatible-pointer-types an error (clang and the Linux
  # runners' GCC 13 only warn); old C deps such as lame/theora trip it.
  C_STD_FLAGS="${C_STD_FLAGS} -Wno-error=incompatible-pointer-types"
fi
# Setting CFLAGS replaces autoconf's default "-g -O2", so keep -O2 explicit.
export CFLAGS="-O2 ${C_STD_FLAGS} ${CFLAGS:-}"
export CXXFLAGS="-O2 ${CXXFLAGS:-}"
export CPPFLAGS="-I${SOURCE}/include"
export LDFLAGS="-L${SOURCE}/lib"
CMAKE_PLATFORM_ARGS=(-G "MSYS Makefiles")
FFMPEG_PLATFORM_FLAGS=(--target-os=mingw32 --enable-d3d11va)

# Refresh the runtime inventory even on a dependency prefix cache hit.
source "${SCRIPT_DIR}/toolchain-notices.sh"
collect_windows_toolchain_notices
runtime_hash=$(for notice in "${COMPILED}/.product-notices"/MSYS2__*.txt; do sha256_file "${notice}" || exit 1; done | sha256_stdin)
runtime_stamp="${SOURCE}/.windows-runtime-fingerprint"
if [ ! -f "${runtime_stamp}" ] || [ "$(cat "${runtime_stamp}")" != "${runtime_hash}" ]; then
  rm -f "${SOURCE}/.deps-fingerprint"
fi
build_or_reuse_deps
printf '%s\n' "${runtime_hash}" > "${runtime_stamp}"
build_ffmpeg
install_artifacts
SUCCESS=true
cleanup_workspace
