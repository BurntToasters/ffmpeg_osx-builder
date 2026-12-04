#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
os=$1
arch=$2
archive_os=$os
probe=probe
case "$os" in
  macos) library=libmpv.2.dylib; archive_os=macOS ;;
  linux) library=libmpv.so.2 ;;
  win) library=libmpv-2.dll; probe=probe.exe ;;
  *) exit 2 ;;
esac
bin_dir="${FFMPEG_SMOKE_BIN:-$root/bin/libmpv/$os/$arch}"
archive="${FFMPEG_SMOKE_ARCHIVE:-$root/dist/libmpv_${archive_os}_${arch}.7z}"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
sevenzip=$(command -v 7zz || command -v 7z || command -v 7za || echo /usr/lib/p7zip/7z.exe)
members=("$library" DISTRIBUTION.md COPYING.LGPLv2.1 Copyright THIRD-PARTY-NOTICES.txt)
for header in client render render_gl render_d3d11 stream_cb; do members+=("include/mpv/$header.h"); done
[ "$os" != win ] || members+=(libmpv.dll.a)
listing=$("$sevenzip" l -slt -ba "$archive")
actual=$(printf '%s\n' "$listing" | tr -d '\r' | sed -n 's/^Path = //p' | LC_ALL=C sort)
expected=$(printf '%s\n' "${members[@]}" | LC_ALL=C sort)
[ "$actual" = "$expected" ] || { echo "Unexpected libmpv archive members" >&2; exit 1; }
cd "$temp"
mkdir -p include/mpv
for name in "${members[@]}"; do "$sevenzip" x -so "$archive" "$name" > "$name"; done
chmod +x "$library"
verify_file() {
  local packaged=$1 expected=$2
  [ -s "$packaged" ] && [ -f "$expected" ] && [ ! -L "$expected" ] && cmp -s "$packaged" "$expected" || {
    echo "Packaged file missing or differs: $packaged" >&2
    return 1
  }
}
verify_file DISTRIBUTION.md "$root/DISTRIBUTION.md"
verify_file COPYING.LGPLv2.1 "$root/ffmpeg_src/COPYING.LGPLv2.1"
verify_file Copyright "$root/libmpv/Copyright"
verify_file THIRD-PARTY-NOTICES.txt "$bin_dir/THIRD-PARTY-NOTICES.txt"
python3 "$root/scripts/verify-build-receipt.py" "$temp" libmpv "$os" "$arch" "$root"
for header in client render render_gl render_d3d11 stream_cb; do
  verify_file "include/mpv/$header.h" "$bin_dir/include/mpv/$header.h"
done
if [ "$os" = win ]; then
  verify_file libmpv.dll.a "$bin_dir/libmpv.dll.a"
fi
[ -f "$library" ] && [ ! -L "$library" ]
python3 "$root/scripts/verify-binary-arch.py" "$os" "$arch" "$library"
case "$os" in
  macos)
    # Exclude the dylib's own @rpath install ID. No codec or toolchain library
    # from the builder may be needed on another Mac.
    otool -L "./$library" | awk 'NR > 2 && $1 !~ /^\/(usr\/lib|System\/Library)\// {print; bad=1} END {exit bad}' ;;
  linux)
    needed=$(readelf -d "./$library")
    for tls_lib in ssl crypto; do
      grep -Fq "[lib${tls_lib}.so." <<< "$needed" || { echo "Missing system TLS runtime: lib${tls_lib}" >&2; exit 1; }
    done
    printf '%s\n' "$needed" | awk '/NEEDED/ && $0 !~ /\[lib(asound|ssl|crypto|c|m|mvec|pthread|rt|dl|stdc\+\+|gcc_s)\.so\./ && $0 !~ /\[ld-linux/ {print; bad=1} END {exit bad}' ;;
esac
python3 - <<'PY'
import wave
with wave.open("fixture.wav", "wb") as wav:
    wav.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
    wav.writeframes(bytes(4000))
PY
version=$(cat "$root/ffmpeg_src/RELEASE")
mpv_tag=$(awk '$1 == "mpv" {print $2}' "$root/source-git-locks.txt")
[[ "$mpv_tag" =~ ^v[0-9]+([.][0-9]+)+$ ]]
expected_mpv="mpv ${mpv_tag}"
[ "$os" != macos ] || expected_mpv+="-dirty"
if [ "$os" = win ]; then
  # Do not let DLL lookup succeed only because MSYS2 is on PATH.
  dll=$(cygpath -aw "$temp/$library")
  PATH="$(cygpath -u "${SYSTEMROOT:-C:/Windows}")/System32" "$bin_dir/$probe" "$dll" "$version" "$arch" "$expected_mpv"
else
  "$bin_dir/$probe" "./$library" "$version" "$arch" "$expected_mpv"
fi
