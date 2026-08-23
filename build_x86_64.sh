#!/bin/zsh
#
# build_x86_64.sh - Compile static FFmpeg for Intel (x86_64)
#
# Usage: ./build_x86_64.sh [--use-hardcoded]
#

# Fail fast
set -o errexit
set -o pipefail
set -o nounset
setopt nullglob

# Track success
SUCCESS=false

# Root directory of this repository
REPO_DIR=$(pwd)
SRC_CACHE="${REPO_DIR}/src_cache"
BIN_OUT="${REPO_DIR}/bin/x86_64"
SOURCE_CHECKSUMS="${REPO_DIR}/source-checksums.sha256"
SOURCE_GIT_LOCKS="${REPO_DIR}/source-git-locks.txt"

# Create directories
mkdir -p "${SRC_CACHE}"
mkdir -p "${BIN_OUT}"

# Eject Ramdisk if already exists
cleanup_ramdisk() {
  if df | grep -q "/Volumes/tempdisk"; then
    echo "⏏ Ejecting existing Ramdisk..."
    diskutil eject "/Volumes/tempdisk" || true
    sleep 1
  fi
}

cleanup_exit() {
  if [ "$SUCCESS" = "true" ]; then
    echo "🎉 Build finished successfully!"
  else
    echo "❌ Build failed. Check the error above."
  fi
}
trap cleanup_exit EXIT

require_x86_64_shell() {
  if [ "$(uname -m)" != "x86_64" ]; then
    echo "❌ build_x86_64.sh must run from an x86_64 shell."
    echo "   On Apple Silicon, install Rosetta and start a translated shell first:"
    echo "     softwareupdate --install-rosetta --agree-to-license"
    echo "     arch -x86_64 /bin/zsh"
    echo "     cd ${REPO_DIR}"
    echo "     ./build_x86_64.sh"
    exit 1
  fi
}

require_x86_64_shell

# Check flags
USE_HARDCODED=false
if [[ "${1:-}" == "--use-hardcoded" ]]; then
  USE_HARDCODED=true
  echo "⚠️ Using exact hardcoded versions from instructions."
else
  echo "🚀 Using latest stable/tested versions of dependencies (default)."
fi

# Define versions based on configuration
if [ "$USE_HARDCODED" = "true" ]; then
  # Version list from instructions (Intel)
  YASM_VER="1.3.0"
  NASM_VER="2.15.05"
  PKGCONFIG_VER="0.29.2"
  ZLIB_VER="1.2.11"
  CMAKE_VER="3.20.1"
  EXPAT_VER="2.3.0"
  ICONV_VER="1.16"
  GETTEXT_VER="0.21"
  LIBPNG_VER="1.6.37" # Assumed stable release
  ENCA_VER="1.19"
  FREETYPE_VER="2.10.4"
  FRIBIDI_VER="1.0.10"
  FONTCONFIG_VER="2.13.92"
  HARFBUZZ_VER="2.7.2"
  LIBASS_VER="0.15.0"
  OPUS_VER="1.3.1"
  LIBOGG_VER="1.3.3"
  LIBVORBIS_VER="1.3.6"
  THEORA_VER="1.1.1"
  SNAPPY_VER="1.1.8" # snappy118 in instructions
  OPENJPEG_VER="2.4.0"
  WEBP_VER="1.1.0"
  ZIMG_VER="3.0.2" # Assumed zimg tag

  # Git tags
  LAME_TAG="master"
  X264_TAG="stable"
  X265_TAG="3.5"
  VPX_TAG="v1.12.0"
  VIDSTAB_TAG="v1.1.1"
  AOM_TAG="v3.5.0"
  SVTAV1_TAG="v1.4.1"
else
  # Latest stable versions
  YASM_VER="1.3.0"
  NASM_VER="2.16.03"
  PKGCONFIG_VER="0.29.2"
  ZLIB_VER="1.3.1"
  CMAKE_VER="3.29.6"
  EXPAT_VER="2.6.2"
  ICONV_VER="1.17"
  GETTEXT_VER="0.22.5"
  LIBPNG_VER="1.6.43"
  ENCA_VER="1.19"
  FREETYPE_VER="2.13.2"
  FRIBIDI_VER="1.0.14"
  FONTCONFIG_VER="2.15.0"
  HARFBUZZ_VER="8.5.0"
  LIBASS_VER="0.17.1"
  OPUS_VER="1.5.2"
  LIBOGG_VER="1.3.5"
  LIBVORBIS_VER="1.3.7"
  THEORA_VER="1.1.1"
  SNAPPY_VER="1.2.1"
  OPENJPEG_VER="2.5.2"
  WEBP_VER="1.4.0"
  ZIMG_VER="3.0.5"

  # Git tags
  LAME_TAG="master"
  X264_TAG="stable"
  X265_TAG="3.6"
  VPX_TAG="v1.14.1"
  VIDSTAB_TAG="v1.1.1"
  AOM_TAG="v3.9.1"
  SVTAV1_TAG="v2.1.0"
fi

BREW_PREFIX=$(brew --prefix 2>/dev/null || echo "/usr/local")

require_autotools() {
  local missing=()
  local tool
  for tool in autoconf automake aclocal python3; do
    if ! PATH="/usr/bin:/bin:/usr/sbin:/sbin:${BREW_PREFIX}/bin" command -v "${tool}" >/dev/null 2>&1; then
      missing+=("${tool}")
    fi
  done

  if ! PATH="/usr/bin:/bin:/usr/sbin:/sbin:${BREW_PREFIX}/bin" command -v glibtoolize >/dev/null 2>&1 && \
     ! PATH="/usr/bin:/bin:/usr/sbin:/sbin:${BREW_PREFIX}/bin" command -v libtoolize >/dev/null 2>&1; then
    missing+=("glibtoolize/libtoolize")
  fi

  if (( ${#missing[@]} > 0 )); then
    echo "❌ Missing build tools required by source-only dependencies: ${missing[*]}"
    echo "   Install them first, for example: brew install autoconf automake libtool"
    exit 1
  fi
}

refresh_config_scripts() {
  local automake_libdir
  automake_libdir=$(PATH="/usr/bin:/bin:/usr/sbin:/sbin:${BREW_PREFIX}/bin" automake --print-libdir 2>/dev/null)

  if [ ! -f "${automake_libdir}/config.guess" ] || [ ! -f "${automake_libdir}/config.sub" ]; then
    echo "❌ Could not find modern config.guess/config.sub from automake."
    echo "   Install or repair automake, for example: brew reinstall automake"
    exit 1
  fi

  if [ -f "./config.guess" ]; then
    cp "${automake_libdir}/config.guess" "./config.guess"
  fi
  if [ -f "./config.sub" ]; then
    cp "${automake_libdir}/config.sub" "./config.sub"
  fi
}

remove_obsolete_darwin_flags() {
  local file
  for file in configure configure.ac; do
    if [ -f "./${file}" ]; then
      sed -i.bak 's/ -force_cpusubtype_ALL//g' "./${file}"
    fi
  done
}

# Clean up existing Ramdisk first
cleanup_ramdisk

require_autotools

echo "♻️ Creating Ramdisk (33.9 GB)..."
DISK_ID=$(hdid -nomount ram://66214400 | awk '{print $1}')
newfs_hfs -v tempdisk ${DISK_ID}
diskutil mount ${DISK_ID}
sleep 1

SOURCE="/Volumes/tempdisk/sw"
COMPILED="/Volumes/tempdisk/compile"
mkdir -p "${SOURCE}"
mkdir -p "${COMPILED}"

# Strict environment isolation
# Keep base tools (git, curl, autoconf, automake, libtool, make) in PATH, but at the end.
# We append /usr/bin, /bin, /usr/sbin, /sbin and Homebrew's bin path at the end of PATH
# so compile-time tools are found, but prioritize local Ramdisk sw/bin.
export PATH="${SOURCE}/bin:/usr/bin:/bin:/usr/sbin:/sbin:${BREW_PREFIX}/bin"
TARGET_ARCH="x86_64"
TARGET_TRIPLE="x86_64-apple-darwin"
TARGET_CFLAGS="-arch ${TARGET_ARCH}"
TARGET_CPPFLAGS="-arch ${TARGET_ARCH} -I${SOURCE}/include"
TARGET_CXXFLAGS="-arch ${TARGET_ARCH}"
TARGET_LDFLAGS="-arch ${TARGET_ARCH} -L${SOURCE}/lib"

export CC="/usr/bin/clang -arch ${TARGET_ARCH}"
export CXX="/usr/bin/clang++ -arch ${TARGET_ARCH}"
export OBJC="/usr/bin/clang -arch ${TARGET_ARCH}"
export AR=/usr/bin/ar
export RANLIB=/usr/bin/ranlib
export STRIP=/usr/bin/strip
export NM=/usr/bin/nm
export PKG_CONFIG_PATH="${SOURCE}/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="${SOURCE}/lib/pkgconfig:${SOURCE}/share/pkgconfig"

reset_build_flags() {
  export CFLAGS="${TARGET_CFLAGS}"
  export CPPFLAGS="${TARGET_CPPFLAGS}"
  export CXXFLAGS="${TARGET_CXXFLAGS}"
  export LDFLAGS="${TARGET_LDFLAGS}"
}

CMAKE_X86_ARGS=(
  -DCMAKE_OSX_ARCHITECTURES="${TARGET_ARCH}"
  -DCMAKE_C_COMPILER=/usr/bin/clang
  -DCMAKE_CXX_COMPILER=/usr/bin/clang++
  -DCMAKE_C_FLAGS="${TARGET_CFLAGS}"
  -DCMAKE_CXX_FLAGS="${TARGET_CXXFLAGS}"
  -DCMAKE_EXE_LINKER_FLAGS="${TARGET_LDFLAGS}"
  -DCMAKE_SHARED_LINKER_FLAGS="${TARGET_LDFLAGS}"
  -DCMAKE_MODULE_LINKER_FLAGS="${TARGET_LDFLAGS}"
)

reset_build_flags

# Determine number of CPU cores for make jobs
JOBS=$(sysctl -n hw.ncpu)
echo "🚀 Using up to ${JOBS} compile threads."

# Helper functions for preparing sources
validate_archive() {
  local archive=$1
  local archive_root

  archive_root=$(python3 "${REPO_DIR}/verify-source-archive.py" "${archive}") || {
    echo "❌ Archive safety validation failed: ${archive}"
    exit 1
  }
  REPLY="${archive_root}"
}

verify_archive_checksum() {
  local archive=$1
  local filename=$(basename "${archive}")
  local expected
  local actual

  expected=$(awk -v filename="${filename}" '$2 == filename { print $1 }' "${SOURCE_CHECKSUMS}")
  if [[ ! "${expected}" =~ '^[0-9a-f]{64}$' ]]; then
    echo "❌ Missing or invalid SHA-256 lock for ${filename}"
    exit 1
  fi
  actual=$(shasum -a 256 "${archive}" | awk '{ print $1 }')
  if [ "${actual}" != "${expected}" ]; then
    echo "❌ SHA-256 mismatch for ${filename}"
    echo "   Expected: ${expected}"
    echo "   Actual:   ${actual}"
    exit 1
  fi
}

expected_git_commit() {
  local expected
  expected=$(awk -v name="$1" -v ref="$2" '$1 == name && $2 == ref { print $3 }' "${SOURCE_GIT_LOCKS}")
  if [[ ! "${expected}" =~ '^[0-9a-f]{40}$' ]]; then
    echo "❌ No immutable commit lock for $1 ref $2" >&2
    return 1
  fi
  echo "${expected}"
}

# prepare_tarball <name> <version> <url> <target_folder_name>
prepare_tarball() {
  local name=$1
  local ver=$2
  local url=$3
  local target_folder=$4
  local archive_name=$(basename "${url}")

  echo "📥 Preparing ${name} ${ver}..."
  if [ ! -f "${SRC_CACHE}/${archive_name}" ]; then
    echo "Downloading ${url}..."
    rm -f "${SRC_CACHE}/${archive_name}.part"
    curl --proto '=https' --proto-redir '=https' --tlsv1.2 \
      --connect-timeout 30 --max-time 600 --retry 3 --retry-all-errors \
      -fL -o "${SRC_CACHE}/${archive_name}.part" "${url}"
    mv "${SRC_CACHE}/${archive_name}.part" "${SRC_CACHE}/${archive_name}"
  fi

  verify_archive_checksum "${SRC_CACHE}/${archive_name}"
  if ! tar -tf "${SRC_CACHE}/${archive_name}" >/dev/null 2>&1; then
    echo "❌ Cached archive is invalid: ${SRC_CACHE}/${archive_name}"
    echo "   The download did not produce a readable tar archive."
    exit 1
  fi

  validate_archive "${SRC_CACHE}/${archive_name}"
  local extracted_dir="${REPLY}"

  echo "Extracting ${archive_name} to Ramdisk..."
  tar -xf "${SRC_CACHE}/${archive_name}" -C "${COMPILED}"

  # Rename to target_folder if specified and different
  if [ -n "${target_folder}" ] && [ "${extracted_dir}" != "${target_folder}" ]; then
    mv "${COMPILED}/${extracted_dir}" "${COMPILED}/${target_folder}"
  fi
}

# prepare_git <name> <tag> <url> <target_folder_name>
prepare_git() {
  local name=$1
  local tag=$2
  local url=$3
  local target_folder=$4
  local expected_commit
  expected_commit=$(expected_git_commit "${name}" "${tag}")

  echo "📥 Preparing ${name} (git branch/tag: ${tag})..."
  if [ ! -d "${SRC_CACHE}/${name}" ]; then
    echo "Cloning ${url}..."
    git clone "${url}" "${SRC_CACHE}/${name}"
  else
    (cd "${SRC_CACHE}/${name}" && git remote set-url origin "${url}")
  fi

  echo "Updating and checking out locked commit ${expected_commit} (${tag})..."
  (cd "${SRC_CACHE}/${name}" && git fetch --all --tags --prune && git checkout --detach "${expected_commit}")
  local actual_commit
  actual_commit=$(cd "${SRC_CACHE}/${name}" && git rev-parse HEAD)
  if [ "${actual_commit}" != "${expected_commit}" ]; then
    echo "❌ Git source lock mismatch for ${name}: expected ${expected_commit}, got ${actual_commit}"
    exit 1
  fi

  echo "Copying ${name} to Ramdisk..."
  # Clean old target on Ramdisk if any
  rm -rf "${COMPILED}/${target_folder}"
  cp -R "${SRC_CACHE}/${name}" "${COMPILED}/${target_folder}"
}

# --- DEPENDENCY PIPELINE ---

# 1. YASM
prepare_tarball "yasm" "${YASM_VER}" "https://www.tortall.net/projects/yasm/releases/yasm-${YASM_VER}.tar.gz" "yasm-${YASM_VER}"
echo "♻️ Start compiling YASM"
cd "${COMPILED}/yasm-${YASM_VER}"
./configure --prefix="${SOURCE}"
make -j "${JOBS}"
make install

# 2. NASM
prepare_tarball "nasm" "${NASM_VER}" "https://www.nasm.us/pub/nasm/releasebuilds/${NASM_VER}/nasm-${NASM_VER}.tar.gz" "nasm-${NASM_VER}"
echo "♻️ Start compiling NASM"
cd "${COMPILED}/nasm-${NASM_VER}"
./configure --prefix="${SOURCE}"
make -j "${JOBS}"
make install

# 3. PKGCONFIG
prepare_tarball "pkg-config" "${PKGCONFIG_VER}" "https://pkg-config.freedesktop.org/releases/pkg-config-${PKGCONFIG_VER}.tar.gz" "pkg-config-${PKGCONFIG_VER}"
echo "♻️ Start compiling PKG"
cd "${COMPILED}/pkg-config-${PKGCONFIG_VER}"
export LDFLAGS="${TARGET_LDFLAGS} -framework Foundation -framework Cocoa"
export CFLAGS="${TARGET_CFLAGS} -Wno-int-conversion"
./configure --prefix="${SOURCE}" --with-pc-path="${SOURCE}/lib/pkgconfig" --with-internal-glib --disable-shared --enable-static
make -j "${JOBS}"
make install
reset_build_flags

# 4. ZLIB
prepare_tarball "zlib" "${ZLIB_VER}" "https://zlib.net/fossils/zlib-${ZLIB_VER}.tar.gz" "zlib-${ZLIB_VER}"
echo "♻️ Start compiling ZLIB"
cd "${COMPILED}/zlib-${ZLIB_VER}"
./configure --prefix="${SOURCE}"
make -j "${JOBS}"
make install
rm -f "${SOURCE}/lib/libz.so"*
rm -f "${SOURCE}/lib/libz."*.dylib

# 5. CMAKE
prepare_tarball "cmake" "${CMAKE_VER}" "https://github.com/Kitware/CMake/releases/download/v${CMAKE_VER}/cmake-${CMAKE_VER}.tar.gz" "cmake-${CMAKE_VER}"
echo "♻️ Start compiling CMAKE"
cd "${COMPILED}/cmake-${CMAKE_VER}"
sed -i.bak 's/defined(TARGET_OS_MAC)/0/g' Utilities/cmzlib/zutil.h
./configure --prefix="${SOURCE}"
make -j "${JOBS}"
make install

# 6. LAME
prepare_git "lame" "${LAME_TAG}" "https://github.com/rbrito/lame.git" "lame"
echo "♻️ Start compiling Lame"
cd "${COMPILED}/lame"
refresh_config_scripts
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 7. X264
prepare_git "x264" "${X264_TAG}" "https://code.videolan.org/videolan/x264.git" "x264"
echo "♻️ Start compiling X264"
cd "${COMPILED}/x264"
./configure --prefix="${SOURCE}" --disable-shared --enable-static --enable-pic
make -j "${JOBS}"
make install
make install-lib-static

# 8. X265
prepare_git "x265" "${X265_TAG}" "https://bitbucket.org/multicoreware/x265_git.git" "x265"
echo "♻️ Start compiling X265"
rm -f "${SOURCE}/include/x265"*.h 2>/dev/null
rm -f "${SOURCE}/lib/libx265.a" 2>/dev/null

echo "♻️ X265 12bit"
cd "${COMPILED}/x265/source"
cmake "${CMAKE_X86_ARGS[@]}" -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DHIGH_BIT_DEPTH=ON -DMAIN12=ON -DENABLE_SHARED=NO -DEXPORT_C_API=NO -DENABLE_CLI=OFF .
make -j "${JOBS}"
mv libx265.a libx265_main12.a
make clean-generated
rm -f CMakeCache.txt

echo "♻️ X265 10bit"
cd "${COMPILED}/x265/source"
cmake "${CMAKE_X86_ARGS[@]}" -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DHIGH_BIT_DEPTH=ON -DMAIN10=ON -DENABLE_SHARED=NO -DEXPORT_C_API=NO -DENABLE_CLI=OFF .
make clean
make -j "${JOBS}"
mv libx265.a libx265_main10.a
make clean-generated
rm -f CMakeCache.txt

echo "♻️ X265 full"
cd "${COMPILED}/x265/source"
cmake "${CMAKE_X86_ARGS[@]}" -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DEXTRA_LIB="x265_main10.a;x265_main12.a" -DEXTRA_LINK_FLAGS="-arch ${TARGET_ARCH} -L." -DLINKED_10BIT=ON -DLINKED_12BIT=ON -DENABLE_SHARED=OFF -DENABLE_CLI=OFF .
make clean
make -j "${JOBS}"
mv libx265.a libx265_main.a
libtool -static -o libx265.a libx265_main.a libx265_main10.a libx265_main12.a 2>/dev/null
make install

# 9. VPX
prepare_git "libvpx" "${VPX_TAG}" "https://chromium.googlesource.com/webm/libvpx.git" "libvpx"
echo "♻️ Start compiling VPX"
cd "${COMPILED}/libvpx"
./configure --prefix="${SOURCE}" --enable-vp8 --enable-postproc --enable-vp9-postproc --enable-vp9-highbitdepth --disable-examples --disable-docs --enable-multi-res-encoding --disable-unit-tests --enable-pic --disable-shared
make -j "${JOBS}"
make install

# 10. EXPAT
EXPAT_UNDER_VER="${EXPAT_VER//./_}"
prepare_tarball "expat" "${EXPAT_VER}" "https://github.com/libexpat/libexpat/releases/download/R_${EXPAT_UNDER_VER}/expat-${EXPAT_VER}.tar.gz" "expat-${EXPAT_VER}"
echo "♻️ Start compiling EXPAT"
cd "${COMPILED}/expat-${EXPAT_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 11. LIBICONV
prepare_tarball "libiconv" "${ICONV_VER}" "https://ftp.gnu.org/pub/gnu/libiconv/libiconv-${ICONV_VER}.tar.gz" "libiconv-${ICONV_VER}"
echo "♻️ Start compiling LIBICONV"
cd "${COMPILED}/libiconv-${ICONV_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 12. GETTEXT
prepare_tarball "gettext" "${GETTEXT_VER}" "https://ftp.gnu.org/pub/gnu/gettext/gettext-${GETTEXT_VER}.tar.gz" "gettext-${GETTEXT_VER}"
echo "♻️ Start compiling Gettext"
cd "${COMPILED}/gettext-${GETTEXT_VER}"
./configure --prefix="${SOURCE}" --disable-dependency-tracking --disable-silent-rules --disable-debug --with-included-gettext --with-included-glib \
--with-included-libcroco --with-included-libunistring --disable-java --disable-native-java --disable-csharp \
--disable-shared --enable-static --without-git --without-cvs --disable-docs --disable-examples
make -j "${JOBS}"
make install

# 13. LIBPNG
prepare_tarball "libpng" "${LIBPNG_VER}" "https://download.sourceforge.net/libpng/libpng-${LIBPNG_VER}.tar.gz" "libpng"
echo "♻️ Start compiling LIBPNG"
cd "${COMPILED}/libpng"
./configure --prefix="${SOURCE}" --disable-dependency-tracking --disable-silent-rules --enable-static --disable-shared
make -j "${JOBS}"
make install

# 14. ENCA
prepare_tarball "enca" "${ENCA_VER}" "https://github.com/nijel/enca/archive/refs/tags/${ENCA_VER}.tar.gz" "enca-1.19"
echo "♻️ Start compiling ENCA"
cd "${COMPILED}/enca-1.19"
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 15. FREETYPE
prepare_tarball "freetype" "${FREETYPE_VER}" "https://download-mirror.savannah.gnu.org/releases/freetype/freetype-${FREETYPE_VER}.tar.gz" "freetype-${FREETYPE_VER}"
echo "♻️ Start compiling FREETYPE"
cd "${COMPILED}/freetype-${FREETYPE_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 16. FRIBIDI
prepare_tarball "fribidi" "${FRIBIDI_VER}" "https://github.com/fribidi/fribidi/releases/download/v${FRIBIDI_VER}/fribidi-${FRIBIDI_VER}.tar.xz" "fribidi-${FRIBIDI_VER}"
echo "♻️ Start compiling FRIBIDI"
cd "${COMPILED}/fribidi-${FRIBIDI_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static --disable-silent-rules --disable-debug --disable-dependency-tracking
make -j "${JOBS}"
make install

# 17. FONTCONFIG
prepare_tarball "fontconfig" "${FONTCONFIG_VER}" "https://www.freedesktop.org/software/fontconfig/release/fontconfig-${FONTCONFIG_VER}.tar.gz" "fontconfig-${FONTCONFIG_VER}"
echo "♻️ Start compiling FONTCONFIG"
cd "${COMPILED}/fontconfig-${FONTCONFIG_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static --disable-dependency-tracking --disable-silent-rules
make -j "${JOBS}"
make install

# 18. HARFBUZZ
prepare_tarball "harfbuzz" "${HARFBUZZ_VER}" "https://github.com/harfbuzz/harfbuzz/releases/download/${HARFBUZZ_VER}/harfbuzz-${HARFBUZZ_VER}.tar.xz" "harfbuzz-${HARFBUZZ_VER}"
echo "♻️ Start compiling harfbuzz"
cd "${COMPILED}/harfbuzz-${HARFBUZZ_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 19. LIBASS
prepare_tarball "libass" "${LIBASS_VER}" "https://github.com/libass/libass/releases/download/${LIBASS_VER}/libass-${LIBASS_VER}.tar.xz" "libass-${LIBASS_VER}"
echo "♻️ Start compiling LIBASS"
cd "${COMPILED}/libass-${LIBASS_VER}"
./configure --prefix="${SOURCE}" --disable-fontconfig --disable-shared --enable-static
make -j "${JOBS}"
make install

# 20. OPUS
prepare_tarball "opus" "${OPUS_VER}" "https://downloads.xiph.org/releases/opus/opus-${OPUS_VER}.tar.gz" "opus-${OPUS_VER}"
echo "♻️ Start compiling OPUS"
cd "${COMPILED}/opus-${OPUS_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 21. LIBOGG
prepare_tarball "libogg" "${LIBOGG_VER}" "https://downloads.xiph.org/releases/ogg/libogg-${LIBOGG_VER}.tar.gz" "libogg-${LIBOGG_VER}"
cd "${COMPILED}/libogg-${LIBOGG_VER}"
refresh_config_scripts
./configure --prefix="${SOURCE}" --disable-shared --enable-static --disable-dependency-tracking
make -j "${JOBS}"
make install

# 22. LIBVORBIS
prepare_tarball "libvorbis" "${LIBVORBIS_VER}" "https://downloads.xiph.org/releases/vorbis/libvorbis-${LIBVORBIS_VER}.tar.gz" "libvorbis-${LIBVORBIS_VER}"
cd "${COMPILED}/libvorbis-${LIBVORBIS_VER}"
refresh_config_scripts
remove_obsolete_darwin_flags
./configure --prefix="${SOURCE}" --with-ogg-libraries="${SOURCE}/lib" --with-ogg-includes="${SOURCE}/include/" --enable-static --disable-shared --build=x86_64
make -j "${JOBS}"
make install

# 23. THEORA
prepare_tarball "libtheora" "${THEORA_VER}" "https://downloads.xiph.org/releases/theora/libtheora-${THEORA_VER}.tar.bz2" "libtheora-${THEORA_VER}"
cd "${COMPILED}/libtheora-${THEORA_VER}"
refresh_config_scripts
./configure --prefix="${SOURCE}" --disable-asm --disable-examples --with-ogg-libraries="${SOURCE}/lib" --with-ogg-includes="${SOURCE}/include/" --with-vorbis-libraries="${SOURCE}/lib" --with-vorbis-includes="${SOURCE}/include/" --enable-static --disable-shared
make -j "${JOBS}"
make install

# 24. VIDSTAB
prepare_git "vid.stab" "${VIDSTAB_TAG}" "https://github.com/georgmartius/vid.stab.git" "vidstab-master"
echo "♻️ Start compiling Vid-stab"
cd "${COMPILED}/vidstab-master"
cmake "${CMAKE_X86_ARGS[@]}" -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DLIBTYPE=STATIC -DBUILD_SHARED_LIBS=OFF -DUSE_OMP=OFF -DENABLE_SHARED=off .
make -j "${JOBS}"
make install

# 25. SNAPPY
prepare_tarball "snappy" "${SNAPPY_VER}" "https://github.com/google/snappy/archive/refs/tags/${SNAPPY_VER}.tar.gz" "snappy118"
cd "${COMPILED}/snappy118"
cmake "${CMAKE_X86_ARGS[@]}" -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DENABLE_C_DEPS=ON -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DSNAPPY_BUILD_TESTS=OFF -DSNAPPY_BUILD_BENCHMARKS=OFF .
make -j "${JOBS}"
make install

# 26. OpenJPEG
prepare_tarball "openjpeg" "${OPENJPEG_VER}" "https://github.com/uclouvain/openjpeg/archive/refs/tags/v${OPENJPEG_VER}.tar.gz" "openjpeg-${OPENJPEG_VER}"
echo "♻️ Start compiling OpenJPEG"
cd "${COMPILED}/openjpeg-${OPENJPEG_VER}"
cmake "${CMAKE_X86_ARGS[@]}" -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DENABLE_C_DEPS=ON -DLIBTYPE=STATIC -DENABLE_SHARED=OFF -DENABLE_STATIC=ON .
make -j "${JOBS}"
make install
rm -f "${SOURCE}/lib/libopenjp2.2."*.dy*
rm -f "${SOURCE}/lib/libopenjp2.dy"*
rm -f "${SOURCE}/lib/libopenjp2.7.dy"*

# 27. AOM
prepare_git "aom" "${AOM_TAG}" "https://aomedia.googlesource.com/aom.git" "aom"
echo "♻️ Start compiling AOM"
cd "${COMPILED}/aom"
rm -rf aom_build && mkdir aom_build && cd aom_build
cmake "${COMPILED}/aom" "${CMAKE_X86_ARGS[@]}" -DENABLE_TESTS=0 -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DLIBTYPE=STATIC -DAOM_TARGET_CPU=x86_64
make -j "${JOBS}"
make install

# 28. WEBP
prepare_tarball "libwebp" "${WEBP_VER}" "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-${WEBP_VER}.tar.gz" "libwebp-${WEBP_VER}"
echo "♻️ Start compiling WEBP"
cd "${COMPILED}/libwebp-${WEBP_VER}"
cmake "${CMAKE_X86_ARGS[@]}" -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DENABLE_C_DEPS=ON -DLIBTYPE=STATIC -DENABLE_SHARED=OFF -DENABLE_STATIC=ON .
make -j "${JOBS}"
make install

# 29. ZIMG
prepare_tarball "zimg" "${ZIMG_VER}" "https://github.com/sekrit-twc/zimg/archive/refs/tags/release-${ZIMG_VER}.tar.gz" "zimg"
echo "♻️ Start compiling ZIMG"
cd "${COMPILED}/zimg"
./autogen.sh
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 30. SVT-AV1
prepare_git "SVT-AV1" "${SVTAV1_TAG}" "https://gitlab.com/AOMediaCodec/SVT-AV1.git" "SVT-AV1-master"
echo "♻️ Start compiling SVT-AV1"
cd "${COMPILED}/SVT-AV1-master"
cmake "${CMAKE_X86_ARGS[@]}" -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DCMAKE_BUILD_TYPE=Release -DBUILD_DEC=OFF -DBUILD_SHARED_LIBS=OFF -DLIBTYPE=STATIC -DENABLE_SHARED=OFF -DENABLE_STATIC=ON .
make -j "${JOBS}"
make install

# --- FFMPEG COMPILATION ---
echo "♻️ Start compiling FFMPEG"

# Copy local FFmpeg source to Ramdisk
rm -rf "${COMPILED}/ffmpeg"
echo "Copying local ffmpeg_src to Ramdisk compile folder..."
cp -R "${REPO_DIR}/ffmpeg_src" "${COMPILED}/ffmpeg"

cd "${COMPILED}/ffmpeg"

export CFLAGS="${TARGET_CFLAGS} -I${SOURCE}/include"
export CPPFLAGS="${TARGET_CPPFLAGS}"
export CXXFLAGS="${TARGET_CXXFLAGS} -I${SOURCE}/include"
export LDFLAGS="${TARGET_LDFLAGS}"
FFMPEG_EXTRA_LIBS="-lass -lfontconfig -lexpat -lenca -lfribidi -lfreetype -liconv -lstdc++ -framework CoreText -framework VideoToolbox"

./configure \
  --prefix="${SOURCE}" \
  --target-os=darwin \
  --arch=x86_64 \
  --cc="${CC}" \
  --extra-cflags="${CFLAGS} -fno-stack-check" \
  --extra-ldflags="${LDFLAGS}" \
  --extra-libs="${FFMPEG_EXTRA_LIBS}" \
  --enable-videotoolbox \
  --enable-fontconfig \
  --enable-gpl \
  --enable-libopenjpeg \
  --enable-libopus \
  --enable-libtheora \
  --enable-libvorbis \
  --enable-libmp3lame \
  --enable-libass \
  --enable-libfreetype \
  --enable-libx264 \
  --enable-libx265 \
  --enable-libvpx \
  --enable-libwebp \
  --enable-libaom \
  --enable-libvidstab \
  --enable-libsnappy \
  --enable-libzimg \
  --enable-libsvtav1 \
  --enable-libharfbuzz \
  --pkg-config-flags=--static \
  --disable-ffplay \
  --enable-runtime-cpudetect \
  --disable-indev=qtkit \
  --disable-indev=x11grab_xcb

make -j "${JOBS}"
make install

# Save compiled binaries back to host repository before ejecting
echo "💾 Saving compiled binaries to ${BIN_OUT}..."
mkdir -p "${BIN_OUT}"
cp "${SOURCE}/bin/ffmpeg" "${BIN_OUT}/ffmpeg"
cp "${SOURCE}/bin/ffprobe" "${BIN_OUT}/ffprobe"
# Note: ffplay is disabled in the Intel script configure, but copy it if it exists
if [ -f "${SOURCE}/bin/ffplay" ]; then
  cp "${SOURCE}/bin/ffplay" "${BIN_OUT}/ffplay"
fi

# Clean up
SUCCESS=true
cleanup_ramdisk
