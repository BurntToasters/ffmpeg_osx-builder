#!/bin/zsh
#
# build_arm64.sh - Compile static FFmpeg for Apple Silicon (arm64)
#
# Usage: ./build_arm64.sh [--use-hardcoded]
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
BIN_OUT="${REPO_DIR}/bin/arm64"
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
  # Version list from instructions
  NASM_VER="2.16.01"
  PKGCONFIG_VER="0.29.2"
  XZ_VER="5.6.2" # Default to stable release since not specified
  ZLIB_VER="1.2.13"
  CMAKE_VER="3.25.1"
  LIBXML2_VER="2.10.3"
  EXPAT_VER="2.4.8"
  GETTEXT_VER="0.21.1"
  LIBPNG_VER="1.6.37"
  ENCA_VER="1.19"
  FRIBIDI_VER="1.0.12"
  FREETYPE_VER="2.12.1"
  FONTCONFIG_VER="2.14.2"
  HARFBUZZ_VER="6.0.0"
  SDL_VER="2.26.2"
  LIBASS_VER="0.17.0"
  OPUS_VER="1.3.1"
  LIBOGG_VER="1.3.5"
  LIBVORBIS_VER="1.3.7"
  THEORA_VER="1.1.1"
  SNAPPY_VER="1.1.8" # Version matching the directory name
  OPENJPEG_VER="2.5.0"
  WEBP_VER="1.1.0"
  ZIMG_VER="3.0.2"
  KVAZAAR_VER="2.2.0"
  
  # Git tags
  LAME_TAG="master"
  X264_TAG="stable"
  X265_TAG="3.5"
  VPX_TAG="v1.12.0"
  VIDSTAB_TAG="v1.1.1"
  AOM_TAG="v3.5.0"
  SVTAV1_TAG="v1.4.1"
  UDFREAD_TAG="1.1.2"
  BLURAY_TAG="1.3.4"
else
  # Latest stable versions
  NASM_VER="2.16.03"
  PKGCONFIG_VER="0.29.2"
  XZ_VER="5.6.2"
  ZLIB_VER="1.3.1"
  CMAKE_VER="3.29.6"
  LIBXML2_VER="2.12.7"
  EXPAT_VER="2.6.2"
  GETTEXT_VER="0.22.5"
  LIBPNG_VER="1.6.43"
  ENCA_VER="1.19"
  FRIBIDI_VER="1.0.14"
  FREETYPE_VER="2.13.2"
  FONTCONFIG_VER="2.15.0"
  HARFBUZZ_VER="8.5.0"
  SDL_VER="2.30.3"
  LIBASS_VER="0.17.1"
  OPUS_VER="1.5.2"
  LIBOGG_VER="1.3.5"
  LIBVORBIS_VER="1.3.7"
  THEORA_VER="1.1.1"
  SNAPPY_VER="1.2.1"
  OPENJPEG_VER="2.5.2"
  WEBP_VER="1.4.0"
  ZIMG_VER="3.0.5"
  KVAZAAR_VER="2.3.1"

  # Git tags
  LAME_TAG="master"
  X264_TAG="stable"
  X265_TAG="3.6"
  VPX_TAG="v1.14.1"
  VIDSTAB_TAG="v1.1.1"
  AOM_TAG="v3.9.1"
  SVTAV1_TAG="v2.1.0"
  UDFREAD_TAG="1.2.0"
  BLURAY_TAG="1.3.4"
fi

BREW_PREFIX=$(brew --prefix 2>/dev/null || echo "/opt/homebrew")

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

namespace_libbluray_private_symbols() {
  perl -0pi.bak -e 's/\bdec_init\b/bd_dec_init/g' \
    src/libbluray/disc/dec.h \
    src/libbluray/disc/dec.c \
    src/libbluray/disc/disc.c
}

build_mesonless_libudfread() {
  local version=$1
  local build_dir="build-static"
  local major minor micro

  major=$(printf '%s' "${version}" | cut -d. -f1)
  minor=$(printf '%s' "${version}" | cut -d. -f2)
  micro=$(printf '%s' "${version}" | cut -d. -f3)

  mkdir -p "${build_dir}" "${SOURCE}/lib/pkgconfig" "${SOURCE}/include/udfread"

  cat > config.h <<EOF
#define HAVE_UDFREAD_VERSION_H 1
#define HAVE_UNISTD_H 1
#define HAVE_FCNTL_H 1
#define HAVE_PTHREAD_H 1
EOF

  sed \
    -e "s/@UDFREAD_VERSION_MAJOR@/${major}/g" \
    -e "s/@UDFREAD_VERSION_MINOR@/${minor}/g" \
    -e "s/@UDFREAD_VERSION_MICRO@/${micro}/g" \
    src/udfread-version.h.in > src/udfread-version.h

  "${CC}" -DHAVE_CONFIG_H=1 -D_ISOC99_SOURCE -D_POSIX_C_SOURCE=200809L \
    -I. -Isrc -Isrc/udfread -O3 -fPIC -c src/default_blockinput.c -o "${build_dir}/default_blockinput.o"
  "${CC}" -DHAVE_CONFIG_H=1 -D_ISOC99_SOURCE -D_POSIX_C_SOURCE=200809L \
    -I. -Isrc -Isrc/udfread -O3 -fPIC -c src/ecma167.c -o "${build_dir}/ecma167.o"
  "${CC}" -DHAVE_CONFIG_H=1 -D_ISOC99_SOURCE -D_POSIX_C_SOURCE=200809L \
    -I. -Isrc -Isrc/udfread -O3 -fPIC -c src/udfread.c -o "${build_dir}/udfread.o"
  "${CC}" -DHAVE_CONFIG_H=1 -D_ISOC99_SOURCE -D_POSIX_C_SOURCE=200809L \
    -I. -Isrc -Isrc/udfread -O3 -fPIC -c src/udfread-version.c -o "${build_dir}/udfread-version.o"

  ar cr "${SOURCE}/lib/libudfread.a" "${build_dir}"/*.o
  ranlib "${SOURCE}/lib/libudfread.a"

  /usr/bin/install -c -m 644 src/udfread.h "${SOURCE}/include/udfread/udfread.h"
  /usr/bin/install -c -m 644 src/blockinput.h "${SOURCE}/include/udfread/blockinput.h"
  /usr/bin/install -c -m 644 src/udfread-version.h "${SOURCE}/include/udfread/udfread-version.h"

  cat > "${SOURCE}/lib/pkgconfig/libudfread.pc" <<EOF
prefix=${SOURCE}
exec_prefix=\${prefix}
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: libudfread
Description: UDF filesystem access library
Version: ${version}
Libs: -L\${libdir} -ludfread
Libs.private: -lpthread
Cflags: -I\${includedir}
EOF
}

# Clean up existing Ramdisk first
cleanup_ramdisk

require_autotools

echo "♻️ Creating Ramdisk (35.8 GB)..."
DISK_ID=$(hdid -nomount ram://70000000 | awk '{print $1}')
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
# so compile-time dependencies (like autoconf) are found, but prioritize local Ramdisk sw/bin.
export PATH="${SOURCE}/bin:/usr/bin:/bin:/usr/sbin:/sbin:${BREW_PREFIX}/bin"
export CC=clang
export PKG_CONFIG_PATH="${SOURCE}/lib/pkgconfig"

# Reset build flags to avoid polluting builds
unset CFLAGS
unset LDFLAGS
unset CPPFLAGS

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

# 1. NASM
prepare_tarball "nasm" "${NASM_VER}" "https://www.nasm.us/pub/nasm/releasebuilds/${NASM_VER}/nasm-${NASM_VER}.tar.gz" "nasm-${NASM_VER}"
echo "♻️ Start compiling NASM"
cd "${COMPILED}/nasm-${NASM_VER}"
./configure --prefix="${SOURCE}"
make -j "${JOBS}"
make install

# 2. PKGCONFIG
prepare_tarball "pkg-config" "${PKGCONFIG_VER}" "https://pkg-config.freedesktop.org/releases/pkg-config-${PKGCONFIG_VER}.tar.gz" "pkg-config-${PKGCONFIG_VER}"
echo "♻️ Start compiling PKG"
cd "${COMPILED}/pkg-config-${PKGCONFIG_VER}"
export LDFLAGS="-framework Foundation -framework Cocoa"
export CFLAGS="-Wno-int-conversion"
./configure --prefix="${SOURCE}" --with-pc-path="${SOURCE}/lib/pkgconfig" --with-internal-glib --disable-shared --enable-static
make -j "${JOBS}"
make install
unset LDFLAGS
unset CFLAGS

# 3. XZ
prepare_tarball "xz" "${XZ_VER}" "https://github.com/tukaani-project/xz/releases/download/v${XZ_VER}/xz-${XZ_VER}.tar.gz" "xz"
echo "♻️ Start compiling XZ"
cd "${COMPILED}/xz"
./configure --prefix="${SOURCE}" --disable-shared --enable-static --disable-docs --disable-examples
make -j "${JOBS}"
make install

# 4. ZLIB
prepare_tarball "zlib" "${ZLIB_VER}" "https://zlib.net/fossils/zlib-${ZLIB_VER}.tar.gz" "zlib-${ZLIB_VER}"
echo "♻️ Start compiling ZLIB"
cd "${COMPILED}/zlib-${ZLIB_VER}"
./configure --prefix="${SOURCE}" --static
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

# 6. LIBXML2
# GNOME release tarballs include generated configure scripts; GitHub tag
# archives require host autoconf/automake and break the isolated build PATH.
LIBXML2_SERIES="${LIBXML2_VER%.*}"
prepare_tarball "libxml2" "${LIBXML2_VER}" "https://download.gnome.org/sources/libxml2/${LIBXML2_SERIES}/libxml2-${LIBXML2_VER}.tar.xz" "libxml2-${LIBXML2_VER}"
echo "♻️ Start compiling xml2"
cd "${COMPILED}/libxml2-${LIBXML2_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static --without-python
make -j "${JOBS}"
make install

# 7. LAME
prepare_git "lame" "${LAME_TAG}" "https://github.com/rbrito/lame.git" "lame"
echo "♻️ Start compiling Lame"
cd "${COMPILED}/lame"
# Add configure options to support modern Apple Silicon
refresh_config_scripts
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 8. X264
prepare_git "x264" "${X264_TAG}" "https://code.videolan.org/videolan/x264.git" "x264"
echo "♻️ Start compiling X264"
cd "${COMPILED}/x264"
./configure --prefix="${SOURCE}" --disable-shared --enable-static --enable-pic
make -j "${JOBS}"
make install
make install-lib-static

# 9. X265
prepare_git "x265" "${X265_TAG}" "https://bitbucket.org/multicoreware/x265_git.git" "x265Neon"
echo "♻️ Start compiling X265"
rm -f "${SOURCE}/include/x265"*.h 2>/dev/null
rm -f "${SOURCE}/lib/libx265.a" 2>/dev/null

echo "♻️ X265 12bit"
cd "${COMPILED}/x265Neon/source"
cmake -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DHIGH_BIT_DEPTH=ON -DMAIN12=ON -DENABLE_SHARED=NO -DEXPORT_C_API=NO -DENABLE_CLI=OFF .
make -j "${JOBS}"
mv libx265.a libx265_main12.a
make clean-generated
rm -f CMakeCache.txt

echo "♻️ X265 10bit"
cd "${COMPILED}/x265Neon/source"
cmake -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DHIGH_BIT_DEPTH=ON -DMAIN10=ON -DENABLE_HDR10_PLUS=ON -DENABLE_SHARED=NO -DEXPORT_C_API=NO -DENABLE_CLI=OFF .
make -j "${JOBS}"
mv libx265.a libx265_main10.a
make clean-generated
rm -f CMakeCache.txt

echo "♻️ X265 full"
cd "${COMPILED}/x265Neon/source"
cmake -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DEXTRA_LIB="x265_main10.a;x265_main12.a" -DEXTRA_LINK_FLAGS=-L. -DLINKED_10BIT=ON -DLINKED_12BIT=ON -DENABLE_SHARED=OFF -DENABLE_CLI=OFF .
make clean
make -j "${JOBS}"
mv libx265.a libx265_main.a
libtool -static -o libx265.a libx265_main.a libx265_main10.a libx265_main12.a 2>/dev/null
make install

# 10. VPX
prepare_git "libvpx" "${VPX_TAG}" "https://chromium.googlesource.com/webm/libvpx.git" "libvpx"
echo "♻️ Start compiling VPX"
cd "${COMPILED}/libvpx"
./configure --prefix="${SOURCE}" --enable-vp8 --enable-postproc --enable-vp9-postproc --enable-vp9-highbitdepth --disable-examples --disable-docs --enable-multi-res-encoding --disable-unit-tests --enable-pic --disable-shared
make -j "${JOBS}"
make install

# 11. EXPAT
# For GitHub releases, url has R_2_6_2/expat-2.6.2.tar.gz
EXPAT_UNDER_VER="${EXPAT_VER//./_}"
prepare_tarball "expat" "${EXPAT_VER}" "https://github.com/libexpat/libexpat/releases/download/R_${EXPAT_UNDER_VER}/expat-${EXPAT_VER}.tar.gz" "expat-${EXPAT_VER}"
echo "♻️ Start compiling EXPAT"
cd "${COMPILED}/expat-${EXPAT_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 12. GETTEXT
prepare_tarball "gettext" "${GETTEXT_VER}" "https://ftp.gnu.org/pub/gnu/gettext/gettext-${GETTEXT_VER}.tar.gz" "gettext-${GETTEXT_VER}"
echo "♻️ Start compiling Gettext"
cd "${COMPILED}/gettext-${GETTEXT_VER}"
./configure --prefix="${SOURCE}" --disable-dependency-tracking --disable-silent-rules --disable-debug --with-included-gettext --with-included-glib \
--with-included-libcroco --with-included-libunistring --with-included-libxml --with-emacs --disable-java --disable-native-java --disable-csharp \
--disable-shared --enable-static --without-git --without-cvs --disable-docs --disable-examples
make -j "${JOBS}"
make install

# 13. LIBPNG
prepare_tarball "libpng" "${LIBPNG_VER}" "https://download.sourceforge.net/libpng/libpng-${LIBPNG_VER}.tar.gz" "libpng-${LIBPNG_VER}"
echo "♻️ Start compiling LIBPNG"
cd "${COMPILED}/libpng-${LIBPNG_VER}"
./configure --prefix="${SOURCE}" --disable-dependency-tracking --disable-silent-rules --enable-static --disable-shared
make -j "${JOBS}"
make install

# 14. ENCA
# GitHub tags extract to enca-1.19
prepare_tarball "enca" "${ENCA_VER}" "https://github.com/nijel/enca/archive/refs/tags/${ENCA_VER}.tar.gz" "enca-${ENCA_VER}"
echo "♻️ Start compiling ENCA"
cd "${COMPILED}/enca-${ENCA_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 15. FRIBIDI
prepare_tarball "fribidi" "${FRIBIDI_VER}" "https://github.com/fribidi/fribidi/releases/download/v${FRIBIDI_VER}/fribidi-${FRIBIDI_VER}.tar.xz" "fribidi-${FRIBIDI_VER}"
echo "♻️ Start compiling FRIBIDI"
cd "${COMPILED}/fribidi-${FRIBIDI_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static --disable-silent-rules --disable-debug --disable-dependency-tracking
make -j "${JOBS}"
make install

# 16. FREETYPE
prepare_tarball "freetype" "${FREETYPE_VER}" "https://download-mirror.savannah.gnu.org/releases/freetype/freetype-${FREETYPE_VER}.tar.gz" "freetype-${FREETYPE_VER}"
echo "♻️ Start compiling FREETYPE"
cd "${COMPILED}/freetype-${FREETYPE_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static --enable-freetype-config
make -j "${JOBS}"
make install

# 17. FONTCONFIG
prepare_tarball "fontconfig" "${FONTCONFIG_VER}" "https://www.freedesktop.org/software/fontconfig/release/fontconfig-${FONTCONFIG_VER}.tar.gz" "fontconfig-${FONTCONFIG_VER}"
echo "♻️ Start compiling FONTCONFIG"
cd "${COMPILED}/fontconfig-${FONTCONFIG_VER}"
./configure --prefix="${SOURCE}" --enable-iconv --disable-libxml2 --disable-dependency-tracking --disable-silent-rules --disable-shared --enable-static
make -j "${JOBS}"
make install

# 18. HARFBUZZ
prepare_tarball "harfbuzz" "${HARFBUZZ_VER}" "https://github.com/harfbuzz/harfbuzz/releases/download/${HARFBUZZ_VER}/harfbuzz-${HARFBUZZ_VER}.tar.xz" "harfbuzz-${HARFBUZZ_VER}"
echo "♻️ Start compiling harfbuzz"
cd "${COMPILED}/harfbuzz-${HARFBUZZ_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 19. SDL2
prepare_tarball "SDL2" "${SDL_VER}" "https://github.com/libsdl-org/SDL/releases/download/release-${SDL_VER}/SDL2-${SDL_VER}.tar.gz" "SDL2-${SDL_VER}"
echo "♻️ Start compiling SDL"
cd "${COMPILED}/SDL2-${SDL_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static --without-x --enable-hidapi
make -j "${JOBS}"
make install

# 20. LIBASS
prepare_tarball "libass" "${LIBASS_VER}" "https://github.com/libass/libass/releases/download/${LIBASS_VER}/libass-${LIBASS_VER}.tar.xz" "libass-${LIBASS_VER}"
echo "♻️ Start compiling LIBASS"
cd "${COMPILED}/libass-${LIBASS_VER}"
./configure --prefix="${SOURCE}" --disable-fontconfig --disable-shared --enable-static
make -j "${JOBS}"
make install

# 21. OPUS
prepare_tarball "opus" "${OPUS_VER}" "https://downloads.xiph.org/releases/opus/opus-${OPUS_VER}.tar.gz" "opus-${OPUS_VER}"
echo "♻️ Start compiling OPUS"
cd "${COMPILED}/opus-${OPUS_VER}"
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 22. LIBOGG
prepare_tarball "libogg" "${LIBOGG_VER}" "https://downloads.xiph.org/releases/ogg/libogg-${LIBOGG_VER}.tar.gz" "libogg-${LIBOGG_VER}"
cd "${COMPILED}/libogg-${LIBOGG_VER}"
refresh_config_scripts
./configure --prefix="${SOURCE}" --disable-shared --enable-static --disable-dependency-tracking
make -j "${JOBS}"
make install

# 23. LIBVORBIS
prepare_tarball "libvorbis" "${LIBVORBIS_VER}" "https://downloads.xiph.org/releases/vorbis/libvorbis-${LIBVORBIS_VER}.tar.gz" "libvorbis-${LIBVORBIS_VER}"
cd "${COMPILED}/libvorbis-${LIBVORBIS_VER}"
refresh_config_scripts
remove_obsolete_darwin_flags
./configure --prefix="${SOURCE}" --with-ogg-libraries="${SOURCE}/lib" --with-ogg-includes="${SOURCE}/include/" --enable-static --disable-shared
make -j "${JOBS}"
make install

# 24. THEORA
prepare_tarball "libtheora" "${THEORA_VER}" "https://downloads.xiph.org/releases/theora/libtheora-${THEORA_VER}.tar.bz2" "libtheora-${THEORA_VER}"
cd "${COMPILED}/libtheora-${THEORA_VER}"
refresh_config_scripts
./configure --prefix="${SOURCE}" --disable-asm --disable-examples --with-ogg-libraries="${SOURCE}/lib" --with-ogg-includes="${SOURCE}/include/" --with-vorbis-libraries="${SOURCE}/lib" --with-vorbis-includes="${SOURCE}/include/" --enable-static --disable-shared
make -j "${JOBS}"
make install

# 25. VIDSTAB
prepare_git "vid.stab" "${VIDSTAB_TAG}" "https://github.com/georgmartius/vid.stab.git" "vidstab-master"
echo "♻️ Start compiling Vid-stab"
cd "${COMPILED}/vidstab-master"
cmake -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DLIBTYPE=STATIC -DBUILD_SHARED_LIBS=OFF -DUSE_OMP=OFF -DENABLE_SHARED=off .
make -j "${JOBS}"
make install

# 26. SNAPPY
prepare_tarball "snappy" "${SNAPPY_VER}" "https://github.com/google/snappy/archive/refs/tags/${SNAPPY_VER}.tar.gz" "snappy"
cd "${COMPILED}/snappy"
cmake -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DENABLE_SHARED=OFF -DENABLE_CLI=OFF -DSNAPPY_BUILD_TESTS=OFF -DSNAPPY_BUILD_BENCHMARKS=OFF .
make -j "${JOBS}"
make install

# 27. OpenJPEG
prepare_tarball "openjpeg" "${OPENJPEG_VER}" "https://github.com/uclouvain/openjpeg/archive/refs/tags/v${OPENJPEG_VER}.tar.gz" "openjpeg-${OPENJPEG_VER}"
echo "♻️ Start compiling OpenJPEG"
cd "${COMPILED}/openjpeg-${OPENJPEG_VER}"
cmake -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DENABLE_C_DEPS=ON -DLIBTYPE=STATIC -DENABLE_SHARED=OFF -DENABLE_STATIC=ON .
make -j "${JOBS}"
make install
rm -f "${SOURCE}/lib/libopenjp2.2."*.dy*
rm -f "${SOURCE}/lib/libopenjp2.dy"*
rm -f "${SOURCE}/lib/libopenjp2.7.dy"*

# 28. AOM
prepare_git "aom" "${AOM_TAG}" "https://aomedia.googlesource.com/aom.git" "aom"
echo "♻️ Start compiling AOM"
cd "${COMPILED}/aom"
rm -rf aom_build && mkdir aom_build && cd aom_build
cmake "${COMPILED}/aom" -DENABLE_TESTS=0 -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DLIBTYPE=STATIC -DAOM_TARGET_CPU=ARM64 -DCONFIG_RUNTIME_CPU_DETECT=0
make -j "${JOBS}"
make install

# 29. WEBP
prepare_tarball "libwebp" "${WEBP_VER}" "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-${WEBP_VER}.tar.gz" "libwebp-${WEBP_VER}"
echo "♻️ Start compiling WEBP"
cd "${COMPILED}/libwebp-${WEBP_VER}"
cmake -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DENABLE_C_DEPS=ON -DLIBTYPE=STATIC -DENABLE_SHARED=OFF -DENABLE_STATIC=ON .
make -j "${JOBS}"
make install

# 30. ZIMG
prepare_tarball "zimg" "${ZIMG_VER}" "https://github.com/sekrit-twc/zimg/archive/refs/tags/release-${ZIMG_VER}.tar.gz" "zimg-release-${ZIMG_VER}"
echo "♻️ compile zimg"
cd "${COMPILED}/zimg-release-${ZIMG_VER}"
./autogen.sh
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 31. SVT-AV1
prepare_git "SVT-AV1" "${SVTAV1_TAG}" "https://gitlab.com/AOMediaCodec/SVT-AV1.git" "SVT-AV1-master"
echo "♻️ Start compiling SVT-AV1"
cd "${COMPILED}/SVT-AV1-master"
cmake -DCMAKE_INSTALL_PREFIX:PATH="${SOURCE}" -DCMAKE_BUILD_TYPE=Release -DBUILD_DEC=OFF -DBUILD_SHARED_LIBS=OFF -DLIBTYPE=STATIC -DENABLE_SHARED=OFF -DENABLE_STATIC=ON .
make -j "${JOBS}"
make install

# 32. KVAZAAR
prepare_tarball "kvazaar" "${KVAZAAR_VER}" "https://github.com/ultravideo/kvazaar/archive/refs/tags/v${KVAZAAR_VER}.tar.gz" "kvazaar-${KVAZAAR_VER}"
echo "♻️ Start compiling KVAZAAR"
cd "${COMPILED}/kvazaar-${KVAZAAR_VER}"
./autogen.sh || true # Some archives require autogen.sh, others just configure
./configure --prefix="${SOURCE}" --disable-shared --enable-static
make -j "${JOBS}"
make install

# 33. libudfread
prepare_git "libudfread" "${UDFREAD_TAG}" "https://code.videolan.org/videolan/libudfread.git" "libudfread"
echo "♻️ Start compiling libudfread"
cd "${COMPILED}/libudfread"
if [ -x "./bootstrap" ]; then
  ./bootstrap
  ./configure --prefix="${SOURCE}" --disable-shared --enable-static
  make -j "${JOBS}"
  make install
else
  build_mesonless_libudfread "${UDFREAD_TAG}"
fi

# 34. libbluray
prepare_git "libbluray" "${BLURAY_TAG}" "https://code.videolan.org/videolan/libbluray.git" "libbluray"
echo "♻️ Start compiling libbluray"
cd "${COMPILED}/libbluray"
namespace_libbluray_private_symbols
./bootstrap
./configure --prefix="${SOURCE}" --disable-shared --enable-static --disable-dependency-tracking --disable-silent-rules --without-libxml2 --without-freetype --disable-doxygen-doc --disable-bdjava-jar
make -j "${JOBS}"
make install

# --- FFMPEG COMPILATION ---
echo "♻️ Start compiling FFMPEG"

# Copy local FFmpeg source to Ramdisk
rm -rf "${COMPILED}/ffmpeg"
echo "Copying local ffmpeg_src to Ramdisk compile folder..."
cp -R "${REPO_DIR}/ffmpeg_src" "${COMPILED}/ffmpeg"

cd "${COMPILED}/ffmpeg"

export LDFLAGS="-L${SOURCE}/lib"
export CFLAGS="-I${SOURCE}/include"
export LDFLAGS="$LDFLAGS -framework VideoToolbox"

./configure \
  --prefix="${SOURCE}" \
  --extra-cflags="-fno-stack-check" \
  --arch=arm64 \
  --cc=/usr/bin/clang \
  --enable-gpl \
  --enable-libbluray \
  --enable-libopenjpeg \
  --enable-libopus \
  --enable-libmp3lame \
  --enable-libx264 \
  --enable-libx265 \
  --enable-libvpx \
  --enable-libwebp \
  --enable-libass \
  --enable-libfreetype \
  --enable-fontconfig \
  --enable-libtheora \
  --enable-libvorbis \
  --enable-libsnappy \
  --enable-libaom \
  --enable-libvidstab \
  --enable-libzimg \
  --enable-libsvtav1 \
  --enable-libkvazaar \
  --enable-libharfbuzz \
  --pkg-config-flags=--static \
  --enable-ffplay \
  --enable-neon \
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
cp "${SOURCE}/bin/ffplay" "${BIN_OUT}/ffplay"

# Clean up
SUCCESS=true
cleanup_ramdisk
