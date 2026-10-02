#!/usr/bin/env bash
# Post-build checks for bin/<os>/<arch>: the binaries start, key encoders work,
# and only OS-provided shared libraries are linked.
# Usage: scripts/smoke-test.sh <macos|linux|win> <arm64|x64>
set -euo pipefail

os=${1:?os}
arch=${2:?arch}
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
dir="${repo}/bin/${os}/${arch}"
ext=""
[ "${os}" = "win" ] && ext=".exe"
ffmpeg="${dir}/ffmpeg${ext}"
ffprobe="${dir}/ffprobe${ext}"

fail() {
  echo "❌ smoke test: $*" >&2
  exit 1
}

[ -f "${ffmpeg}" ] || fail "missing ${ffmpeg}"
[ -f "${ffprobe}" ] || fail "missing ${ffprobe}"

run() {
  if [ "${os}-${arch}" = "macos-x64" ] && [ "$(uname -m)" = "arm64" ]; then
    arch -x86_64 "$@"
  else
    "$@"
  fi
}

assert_macos_min_version() {
  local binary=$1
  local versions
  versions=$(otool -l "${binary}" | awk '
    $1 == "cmd" {
      command = $2
      next
    }
    command == "LC_BUILD_VERSION" && $1 == "minos" {
      print $2
      command = ""
      next
    }
    command == "LC_VERSION_MIN_MACOSX" && $1 == "version" {
      print $2
      command = ""
    }
  ')
  [ -n "${versions}" ] || fail "$(basename "${binary}") has no macOS minimum-version load command"
  while IFS= read -r version; do
    [ "${version}" = "15.0" ] ||
      fail "$(basename "${binary}") minimum macOS version is ${version}, expected 15.0"
  done <<< "${versions}"
}

echo "== linked libraries"
case "${os}" in
  macos)
    for bin in "${ffmpeg}" "${ffprobe}"; do
      assert_macos_min_version "${bin}"
      otool -L "${bin}"
      # Apple frameworks plus the libraries the builder links on purpose
      # (-liconv -lc++ and libSystem). Any other /usr/lib dylib (e.g. libbz2)
      # means a dependency probed the host instead of the isolated prefix.
      bad=$(otool -L "${bin}" | tail -n +2 | awk '{print $1}' |
        grep -v -E '^/System/Library/|^/usr/lib/(libSystem\.B|libc\+\+\.1|libiconv\.2)\.dylib$' || true)
      [ -z "${bad}" ] || fail "$(basename "${bin}") links unexpected libraries: ${bad}"
    done
    ;;
  linux)
    for bin in "${ffmpeg}" "${ffprobe}"; do
      ldd "${bin}"
      ! ldd "${bin}" | grep -q 'not found' || fail "$(basename "${bin}") has unresolved libraries"
      # Only glibc and the GCC runtime may be dynamic; everything else must be
      # static from the isolated prefix (a host libbz2/libpng here means a
      # dependency probed the build machine).
      bad=$(ldd "${bin}" | awk '{print $1}' | sed 's#.*/##' |
        grep -v -E '^(linux-vdso|linux-gate)\.so|^ld-linux[-.a-z0-9_]*\.so|^lib(c|m|mvec|dl|pthread|rt|gcc_s|stdc\+\+)\.so' || true)
      [ -z "${bad}" ] || fail "$(basename "${bin}") links unexpected shared libraries: ${bad}"
    done
    ;;
  win)
    objdump_bin=$(command -v llvm-objdump || command -v objdump || true)
    [ -n "${objdump_bin}" ] || fail "need objdump or llvm-objdump"
    for bin in "${ffmpeg}" "${ffprobe}"; do
      dlls=$("${objdump_bin}" -p "${bin}" | awk '/DLL Name:/ {print $3}')
      echo "${dlls}"
      # Only DLLs that ship with Windows. Anything else (libgcc_s, libstdc++,
      # libwinpthread, libc++, libunwind, zlib1, a codec DLL) is missing on
      # users' PCs or means a dependency was linked from outside the prefix.
      bad=$(printf '%s\n' "${dlls}" | grep -v -i -x -E \
        '(kernel32|user32|gdi32|advapi32|shell32|shlwapi|ole32|oleaut32|ws2_32|bcrypt|avicap32|msvcrt|ucrtbase|ntdll|psapi|secur32|crypt32|mfplat|mfuuid|strmiids|d3d11|dxgi|api-ms-win-[a-z0-9-]+)\.dll' || true)
      [ -z "${bad}" ] || fail "$(basename "${bin}") depends on non-system DLLs: ${bad}"
    done
    ;;
  *) fail "unknown os ${os}" ;;
esac

echo "== version"
run "${ffmpeg}" -hide_banner -version | head -n 3
run "${ffprobe}" -hide_banner -version | head -n 1

tmp=$(mktemp -d)
trap 'cd /; rm -rf "${tmp}"' EXIT
# Relative output names only: MSYS2 does not convert /tmp paths embedded in
# filter arguments for native ffmpeg.exe.
cd "${tmp}"

encode() {
  local label=$1
  shift
  echo "== encode: ${label}"
  run "${ffmpeg}" -hide_banner -nostdin -loglevel error -y "$@" || fail "encode failed: ${label}"
}

src=(-f lavfi -i testsrc2=size=320x240:rate=25:duration=1)
encode libx264 "${src[@]}" -c:v libx264 -preset ultrafast -f null -
encode libx265 "${src[@]}" -c:v libx265 -preset ultrafast -x265-params log-level=error -f null -
encode "libx265 10-bit" "${src[@]}" -c:v libx265 -preset ultrafast -pix_fmt yuv420p10le -x265-params log-level=error -f null -
encode libvpx-vp9 "${src[@]}" -c:v libvpx-vp9 -deadline realtime -cpu-used 8 -f null -
encode libaom-av1 "${src[@]}" -frames:v 5 -c:v libaom-av1 -cpu-used 8 -f null -
encode libsvtav1 "${src[@]}" -c:v libsvtav1 -preset 12 -f null -
encode libkvazaar "${src[@]}" -frames:v 5 -c:v libkvazaar -f null -
encode libwebp "${src[@]}" -frames:v 1 -c:v libwebp -f null -
encode libopenjpeg "${src[@]}" -frames:v 1 -c:v libopenjpeg -f null -
encode libtheora "${src[@]}" -c:v libtheora -f null -
encode zscale "${src[@]}" -vf zscale=w=160:h=120 -f null -
encode vidstab "${src[@]}" -vf vidstabdetect=result=t.trf -f null -
asrc=(-f lavfi -i sine=frequency=440:duration=1)
encode libopus "${asrc[@]}" -c:a libopus -f null -
encode libmp3lame "${asrc[@]}" -c:a libmp3lame -f null -
encode libvorbis "${asrc[@]}" -c:a libvorbis -f null -

# Round-trip through a real container and probe it.
run "${ffmpeg}" -hide_banner -nostdin -loglevel error -y "${src[@]}" -c:v libx264 -preset ultrafast out.mp4 ||
  fail "mp4 mux failed"
run "${ffprobe}" -v error -show_entries stream=codec_name -of csv=p=0 out.mp4 | grep -q h264 ||
  fail "ffprobe could not read the mp4"

# Linux fontconfig is static but must read the distro's /etc/fonts. When the
# host has fonts, drawtext without an explicit fontfile has to find one.
if [ "${os}" = "linux" ] && command -v fc-list >/dev/null 2>&1 && [ -n "$(fc-list 2>/dev/null | head -n 1)" ]; then
  encode "drawtext (fontconfig)" -f lavfi -i color=size=320x240:duration=1 -vf "drawtext=text=ok:fontsize=24" -f null -
fi

echo "✅ smoke test passed for ${os}/${arch}"
