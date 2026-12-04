#!/usr/bin/env bash
# Post-build checks for bin/<os>/<arch>: the binaries start, key encoders work,
# and only OS-provided shared libraries are linked.
# Usage: scripts/smoke-test.sh <macos|linux|win> <arm64|x64> [binary-directory]
set -euo pipefail

os=${1:?os}
arch=${2:?arch}
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ext=""
[ "${os}" = "win" ] && ext=".exe"

fail() {
  echo "❌ smoke test: $*" >&2
  exit 1
}

tmp=$(mktemp -d)
trap 'cd /; rm -rf "${tmp}"' EXIT
if [ "$#" -eq 2 ]; then
  archive_os=$os
  [ "$os" = macos ] && archive_os=macOS
  archive="${FFMPEG_SMOKE_ARCHIVE:-${repo}/dist/ffmpeg_${archive_os}_${arch}.7z}"
  sevenzip=$(command -v 7zz || command -v 7z || command -v 7za || echo /usr/lib/p7zip/7z.exe)
  listing=$("$sevenzip" l -slt -ba "$archive")
  members=$(printf '%s\n' "$listing" | tr -d '\r' | sed -n 's/^Path = //p' | LC_ALL=C sort)
  [ "$members" = "$(printf 'COPYING.GPLv2\nDISTRIBUTION.md\nTHIRD-PARTY-NOTICES.txt\nffmpeg%s\nffprobe%s' "$ext" "$ext")" ] || fail "unexpected members in $archive"
  for source in DISTRIBUTION.md ffmpeg_src/COPYING.GPLv2; do
    "$sevenzip" x -so "$archive" "${source##*/}" | cmp - "$repo/$source" || fail "incorrect $source in $archive"
  done
  dir="$tmp"
  notice=THIRD-PARTY-NOTICES.txt
  built_notice="${FFMPEG_SMOKE_BIN:-$repo/bin/$os/$arch}/$notice"
  [ -f "$built_notice" ] && [ ! -L "$built_notice" ] || fail "rebuild $os/$arch to generate $notice"
  "$sevenzip" x -so "$archive" "$notice" > "$dir/$notice"
  cmp -s "$dir/$notice" "$built_notice" || fail "incorrect $notice in $archive"
  for name in "ffmpeg$ext" "ffprobe$ext"; do
    "$sevenzip" x -so "$archive" "$name" > "$dir/$name"
    chmod +x "$dir/$name"
  done
  python3 "$repo/scripts/verify-build-receipt.py" "$dir" ffmpeg "$os" "$arch" "$repo"
elif [ "$#" -eq 3 ]; then
  dir=$(cd "$3" && pwd)
else
  fail "expected OS, architecture and optional binary directory"
fi
ffmpeg="${dir}/ffmpeg${ext}"
ffprobe="${dir}/ffprobe${ext}"

[ -f "${ffmpeg}" ] || fail "missing ${ffmpeg}"
[ -f "${ffprobe}" ] || fail "missing ${ffprobe}"

python3 "$repo/scripts/verify-binary-arch.py" "$os" "$arch" "$ffmpeg" "$ffprobe"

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
      linked=$(otool -L "${bin}")
      printf '%s\n' "$linked"
      [[ "$linked" = *"/usr/lib/libSystem.B.dylib"* ]] || fail "missing system runtime: ${bin}"
      # Apple frameworks plus the libraries the builder links on purpose
      # (-liconv -lc++ and libSystem). Any other /usr/lib dylib (e.g. libbz2)
      # means a dependency probed the host instead of the isolated prefix.
      bad=$(printf '%s\n' "$linked" | tail -n +2 | awk '{print $1}' |
        grep -v -E '^/System/Library/|^/usr/lib/(libSystem\.B|libc\+\+\.1|libiconv\.2)\.dylib$' || true)
      [ -z "${bad}" ] || fail "$(basename "${bin}") links unexpected libraries: ${bad}"
    done
    ;;
  linux)
    for bin in "${ffmpeg}" "${ffprobe}"; do
      linked=$(ldd "${bin}")
      printf '%s\n' "$linked"
      [[ "$linked" != *"not found"* ]] || fail "$(basename "${bin}") has unresolved libraries"
      # Only glibc and the GCC runtime may be dynamic; everything else must be
      # static from the isolated prefix (a host libbz2/libpng here means a
      # dependency probed the build machine).
      bad=$(printf '%s\n' "$linked" | awk '{print $1}' | sed 's#.*/##' |
        grep -v -E '^(linux-vdso|linux-gate|ld-linux[-.a-z0-9_]*|lib(c|m|mvec|dl|pthread|rt|gcc_s|stdc\+\+))\.so(\.[0-9]+)*$' || true)
      [ -z "${bad}" ] || fail "$(basename "${bin}") links unexpected shared libraries: ${bad}"
    done
    ;;
  win)
    objdump_bin=$(command -v llvm-objdump || command -v objdump || true)
    [ -n "${objdump_bin}" ] || fail "need objdump or llvm-objdump"
    for bin in "${ffmpeg}" "${ffprobe}"; do
      dlls=$("${objdump_bin}" -p "${bin}" | awk '/DLL Name:/ {print $3}')
      [ -n "${dlls}" ] || fail "empty DLL import list: ${bin}"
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
expected=$(tr -d '\r\n' < "$repo/ffmpeg_src/RELEASE")
for program in ffmpeg ffprobe; do
  version=$(run "$dir/$program$ext" -hide_banner -version | tr -d '\r')
  read -r name label number _ <<< "$version"
  [ "$name $label $number" = "$program version $expected" ] || fail "unexpected $program version: $number"
  printf '%s\n' "$version" | sed -n '1p'
done

# CI runners have no GPU, so hardware encoders are only checked for presence.
expect_encoders() {
  local list name
  list=$(run "${ffmpeg}" -hide_banner -encoders | tr -d '\r')
  for name in "$@"; do
    grep -q " ${name} " <<< "${list}" || fail "missing encoder ${name}"
  done
}

expect_hwaccels() {
  local list name
  list=$(run "${ffmpeg}" -hide_banner -hwaccels | tr -d '\r')
  for name in "$@"; do
    grep -q -x "${name}" <<< "${list}" || fail "missing hwaccel ${name}"
  done
}

echo "== hardware encoders"
case "${os}-${arch}" in
  macos-*)
    expect_encoders h264_videotoolbox hevc_videotoolbox
    expect_hwaccels videotoolbox
    ;;
  linux-*)
    expect_encoders h264_nvenc hevc_nvenc av1_nvenc h264_vaapi hevc_vaapi av1_vaapi
    expect_hwaccels cuda vaapi
    ;;
  win-x64)
    expect_encoders h264_nvenc hevc_nvenc av1_nvenc h264_amf hevc_amf av1_amf \
      h264_qsv hevc_qsv av1_qsv h264_mf hevc_mf av1_mf
    expect_hwaccels cuda qsv d3d11va
    ;;
  win-arm64)
    expect_encoders h264_mf hevc_mf av1_mf
    expect_hwaccels d3d11va
    ;;
esac

# libva is not a link dependency. With no libva, the Implib.so stub prints its
# hint and exits 1; with libva, FFmpeg reports "Device creation failed". Any
# other failure (abort, segfault) prints neither and fails the check.
if [ "${os}" = "linux" ]; then
  echo "== vaapi without a usable libva"
  va_status=0
  va_err=$(run "${ffmpeg}" -hide_banner -v error -init_hw_device vaapi=va:/dev/null \
    -f lavfi -i nullsrc=s=64x64:d=0.04 -f null - 2>&1 >/dev/null) || va_status=$?
  echo "${va_err}"
  [ "${va_status}" -ne 0 ] || fail "vaapi device init unexpectedly succeeded on /dev/null"
  if ! grep -q -e "not found; install your distro's libva" -e "Device creation failed" <<< "${va_err}"; then
    fail "vaapi device init exited with status ${va_status} without a clean libva error"
  fi
fi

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
# Limit workers for short encoder checks and reject unsupported options.
encode libsvtav1 "${src[@]}" -c:v libsvtav1 -err_detect explode -preset 12 -svtav1-params lp=1 -f null -
encode "libsvtav1 10-bit (CONV2 params)" "${src[@]}" -c:v libsvtav1 -err_detect explode -preset 8 -crf 35 -pix_fmt yuv420p10le -svtav1-params tune=0:enable-overlays=1:enable-qm=1:qm-min=0:keyint=10s:lp=1 -f null -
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
