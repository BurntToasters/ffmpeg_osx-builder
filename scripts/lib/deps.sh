# Library recipes. Relies on variables and helpers from common.sh / versions.sh.

run_make() {
  make -j "${JOBS}"
  make install
}

configure_static() {
  refresh_config_scripts
  local extra=()
  if [ "${TARGET_OS}" = "linux" ]; then
    extra+=(--with-pic)
  fi
  if [ -n "${HOST_TRIPLET}" ]; then
    # MSYS2 convention (build == host == MINGW_CHOST): stops config.guess
    # from reporting the emulated x86_64 MSYS2 runtime on Windows ARM64.
    extra+=(--build="${HOST_TRIPLET}" --host="${HOST_TRIPLET}")
  fi
  ./configure --prefix="${SOURCE}" --disable-shared --enable-static \
    ${extra[@]+"${extra[@]}"} "$@"
}

legacy_cflags() {
  export CFLAGS="${CFLAGS:-} -Wno-error=implicit-function-declaration -Wno-implicit-function-declaration"
}

# Prepend a missing standard #include (GCC 13+ no longer pulls these in).
prepend_include() {
  local file=$1 header=$2
  [ -f "${file}" ] || die "Missing ${file}"
  grep -q "#include <${header}>" "${file}" && return 0
  HDR="${header}" perl -0pi -e 's/\A/#include <$ENV{HDR}>\n/' "${file}"
}

# Static Windows consumers must not see __declspec(dllimport) declarations.
add_pc_cflags() {
  local pc="${SOURCE}/lib/pkgconfig/$1" flag=$2
  [ -f "${pc}" ] || die "Missing ${pc}"
  grep -q -- "${flag}" "${pc}" && return 0
  FLAG="${flag}" perl -pi -e 's/^Cflags:/Cflags: $ENV{FLAG}/' "${pc}"
}

# Append static-link dependencies to a .pc Libs.private line.
add_pc_libs_private() {
  local pc="${SOURCE}/lib/pkgconfig/$1" libs=$2
  [ -f "${pc}" ] || die "Missing ${pc}"
  grep -q -- "Libs.private:.* ${libs}\$" "${pc}" && return 0
  if grep -q '^Libs.private:' "${pc}"; then
    LIBS_ADD="${libs}" perl -pi -e 's/^(Libs\.private:.*)$/$1 $ENV{LIBS_ADD}/' "${pc}"
  else
    printf 'Libs.private: %s\n' "${libs}" >> "${pc}"
  fi
}

# Replace a .pc Libs.private line (or add one).
set_pc_libs_private() {
  local pc="${SOURCE}/lib/pkgconfig/$1" libs=$2
  [ -f "${pc}" ] || die "Missing ${pc}"
  perl -ni -e 'print unless /^Libs\.private:/' "${pc}"
  printf 'Libs.private: %s\n' "${libs}" >> "${pc}"
}

# C++ runtime for static links driven by the C compiler (FFmpeg's configure
# tests and final link use $CC). MSYS2's libc++.a bundles libc++abi but not
# libunwind.
cxx_runtime_libs() {
  if [ "${TARGET_OS}" = "win" ] && [ "${MSYSTEM:-}" = "CLANGARM64" ]; then
    echo "-lc++ -lunwind -lpthread"
  elif [ "${TARGET_OS}" = "win" ]; then
    echo "-lstdc++ -lpthread"
  fi
}

build_xz() {
  prepare_tarball "xz" "${XZ_VER}" \
    "https://github.com/tukaani-project/xz/releases/download/v${XZ_VER}/xz-${XZ_VER}.tar.gz" "xz"
  log "♻️ Compiling XZ"
  (
    cd "${COMPILED}/xz"
    configure_static --disable-docs --disable-examples
    run_make
  )
}

build_zlib() {
  prepare_tarball "zlib" "${ZLIB_VER}" \
    "https://zlib.net/fossils/zlib-${ZLIB_VER}.tar.gz" "zlib-${ZLIB_VER}"
  log "♻️ Compiling ZLIB"
  (
    cd "${COMPILED}/zlib-${ZLIB_VER}"
    # zlib < 1.3 treats TARGET_OS_MAC (set by every modern macOS SDK) as
    # classic Mac OS and #defines fdopen away, which breaks <stdio.h>.
    # Backport zlib 1.3's fix: only the MACOS macro means classic Mac OS.
    perl -pi -e 's/^#if defined\(MACOS\) \|\| defined\(TARGET_OS_MAC\)$/#if defined(MACOS)/' zutil.h
    ./configure --prefix="${SOURCE}" --static
    run_make
  )
  remove_installed_shared libz
}

build_libxml2() {
  local series="${LIBXML2_VER%.*}"
  prepare_tarball "libxml2" "${LIBXML2_VER}" \
    "https://download.gnome.org/sources/libxml2/${series}/libxml2-${LIBXML2_VER}.tar.xz" \
    "libxml2-${LIBXML2_VER}"
  log "♻️ Compiling libxml2"
  (
    cd "${COMPILED}/libxml2-${LIBXML2_VER}"
    configure_static --without-python
    run_make
  )
}

build_libiconv() {
  [ "${TARGET_OS}" != "linux" ] || return 0
  prepare_tarball "libiconv" "${ICONV_VER}" \
    "https://ftp.gnu.org/pub/gnu/libiconv/libiconv-${ICONV_VER}.tar.gz" \
    "libiconv-${ICONV_VER}"
  log "♻️ Compiling libiconv"
  (
    cd "${COMPILED}/libiconv-${ICONV_VER}"
    configure_static
    run_make
  )
}

build_lame() {
  prepare_git "lame" "${LAME_TAG}" "https://github.com/rbrito/lame.git" "lame"
  log "♻️ Compiling LAME"
  (
    cd "${COMPILED}/lame"
    # Only libmp3lame is needed. The lame(.exe) frontend picks up the host's
    # termcap/ncurses (outside the isolated prefix) and fails to link on MSYS2.
    configure_static --disable-frontend
    run_make
  )
}

build_x264() {
  prepare_git "x264" "${X264_TAG}" "https://code.videolan.org/videolan/x264.git" "x264"
  log "♻️ Compiling x264"
  local host=()
  if [ -n "${HOST_TRIPLET}" ]; then
    host=(--host="${HOST_TRIPLET}")
  fi
  (
    cd "${COMPILED}/x264"
    # The locked stable commit is on upstream master. version.sh counts its
    # history relative to this ref, which an isolated checkout does not fetch.
    git update-ref refs/remotes/origin/master HEAD
    ./configure --prefix="${SOURCE}" --enable-static --enable-pic \
      ${host[@]+"${host[@]}"}
    run_make
  )
}

build_x265() {
  prepare_git "x265" "${X265_TAG}" "https://bitbucket.org/multicoreware/x265_git.git" "x265"
  log "♻️ Compiling x265"
  rm -f "${SOURCE}/include/x265"*.h "${SOURCE}/lib/libx265.a"
  patch_legacy_cmake "${COMPILED}/x265/source/CMakeLists.txt"
  # CMP0025 NEW (forced by CMake 4) reports AppleClang, which x265 3.x does
  # not treat as Clang/GCC: it then skips every .S file but still references
  # the NEON/x86 asm symbols. Accept any *Clang id.
  perl -pi -e 's/if\(\$\{CMAKE_CXX_COMPILER_ID\} STREQUAL "Clang"\)/if(CMAKE_CXX_COMPILER_ID MATCHES "Clang")/' \
    "${COMPILED}/x265/source/CMakeLists.txt"
  grep -q 'if(CMAKE_CXX_COMPILER_ID MATCHES "Clang")' "${COMPILED}/x265/source/CMakeLists.txt" ||
    die "x265 CMakeLists.txt no longer matches the AppleClang patch"
  # x265 3.6 reads the *build* host's /proc/cpuinfo and, if SVE/SVE2 is there
  # (GitHub's Neoverse N2 arm64 runners), compiles everything with
  # -march=armv8-a+sve2 and hard-codes SVE in cpu_detect(). That binary
  # SIGILLs on NEON-only arm64 (Graviton2, Altra, Raspberry Pi). Stay on NEON.
  perl -pi -e 's/^\s*find_package\(SVE2?\)\s*$//' "${COMPILED}/x265/source/CMakeLists.txt"
  prepend_include "${COMPILED}/x265/source/dynamicHDR10/json11/json11.cpp" cstdint
  # x265 < 3.6 sets ARM=1 for aarch64 too, and dynamicHDR10 (HDR10+, 10-bit
  # pass) then adds 32-bit ARM flags (-mfloat-abi=hard -mfpu=neon -marm
  # -mcpu=native) that aarch64 compilers reject. 3.6 only sets ARM on 32-bit.
  perl -pi -e 's/^(\s*)elseif\(ARM\)\s*$/$1elseif(ARM AND NOT ARM64)\n/' \
    "${COMPILED}/x265/source/dynamicHDR10/CMakeLists.txt"

  # x265's aarch64 asm is ELF/Mach-O only; MSYS2 builds it with asm off.
  local asm=()
  if [ "${TARGET_OS}-${TARGET_ARCH}" = "win-arm64" ]; then
    asm=(-DENABLE_ASSEMBLY=OFF)
  fi
  # x265 < 3.6 ships 8-bit-only aarch64 asm (its headers hard-code the
  # x265_ symbol prefix), so the 10/12-bit passes fail to compile with asm on.
  # Keep NEON for the 8-bit library and build the high-bit-depth ones in C.
  local hbd_asm=(${asm[@]+"${asm[@]}"})
  if [ "${TARGET_ARCH}" = "arm64" ] &&
    grep -q '^void x265_pixel_' "${COMPILED}/x265/source/common/aarch64/pixel.h" 2>/dev/null; then
    hbd_asm=(-DENABLE_ASSEMBLY=OFF)
  fi

  (
    cd "${COMPILED}/x265/source"
    cmake_configure -DHIGH_BIT_DEPTH=ON -DMAIN12=ON -DENABLE_SHARED=NO \
      -DEXPORT_C_API=NO -DENABLE_CLI=OFF -DENABLE_LIBNUMA=OFF ${hbd_asm[@]+"${hbd_asm[@]}"} .
    make -j "${JOBS}"
    mv libx265.a libx265_main12.a
    make clean-generated || true
    rm -f CMakeCache.txt

    cmake_configure -DHIGH_BIT_DEPTH=ON -DMAIN10=ON -DENABLE_HDR10_PLUS=ON \
      -DENABLE_SHARED=NO -DEXPORT_C_API=NO -DENABLE_CLI=OFF -DENABLE_LIBNUMA=OFF \
      ${hbd_asm[@]+"${hbd_asm[@]}"} .
    make -j "${JOBS}"
    mv libx265.a libx265_main10.a
    make clean-generated || true
    rm -f CMakeCache.txt

    local extra_link="-L."
    if [ "${TARGET_OS}" = "macos" ] && [ "${TARGET_ARCH}" = "x64" ]; then
      extra_link="-arch x86_64 -L."
    elif [ "${TARGET_OS}" = "macos" ]; then
      extra_link="-arch arm64 -L."
    fi
    cmake_configure -DEXTRA_LIB="x265_main10.a;x265_main12.a" \
      -DEXTRA_LINK_FLAGS="${extra_link}" -DLINKED_10BIT=ON -DLINKED_12BIT=ON \
      -DENABLE_SHARED=OFF -DENABLE_CLI=OFF -DENABLE_LIBNUMA=OFF ${asm[@]+"${asm[@]}"} .
    make clean || true
    make -j "${JOBS}"
    mv libx265.a libx265_main.a
    merge_static_libs libx265.a libx265_main.a libx265_main10.a libx265_main12.a
    make install
  )
  if [ "${TARGET_OS}" = "win" ]; then
    # x265.pc copies CMake's implicit C++ link libs, which on MinGW GCC include
    # -lgcc_s (libgcc_s.a there is the libgcc_s_seh-1.dll import lib). Pin the
    # static C++ runtime instead, as BtbN/FFmpeg-Builds does.
    set_pc_libs_private x265.pc "$(cxx_runtime_libs)"
  fi
}

build_vpx() {
  prepare_git "libvpx" "${VPX_TAG}" "https://chromium.googlesource.com/webm/libvpx.git" "libvpx"
  log "♻️ Compiling libvpx"
  local target_flag=()
  case "${TARGET_OS}-${TARGET_ARCH}" in
    win-x64) target_flag=(--target=x86_64-win64-gcc) ;;
    win-arm64) target_flag=(--target=arm64-win64-gcc) ;;
  esac
  (
    cd "${COMPILED}/libvpx"
    if [ "${TARGET_OS}" = "win" ]; then
      # libvpx links with "${CROSS}gcc" by default; CLANGARM64 has no gcc.
      export LD="${CC}"
    fi
    ./configure --prefix="${SOURCE}" --enable-vp8 --enable-postproc \
      --enable-vp9-postproc --enable-vp9-highbitdepth --disable-examples \
      --disable-tools --disable-docs --enable-multi-res-encoding --disable-unit-tests \
      --enable-pic --disable-shared ${target_flag[@]+"${target_flag[@]}"}
    run_make
  )
}

build_expat() {
  local under="${EXPAT_VER//./_}"
  prepare_tarball "expat" "${EXPAT_VER}" \
    "https://github.com/libexpat/libexpat/releases/download/R_${under}/expat-${EXPAT_VER}.tar.gz" \
    "expat-${EXPAT_VER}"
  log "♻️ Compiling expat"
  (
    cd "${COMPILED}/expat-${EXPAT_VER}"
    if [ "${USE_HARDCODED}" = false ]; then
      apply_source_backport "scripts/lib/patches/expat.patch" patch
    fi
    configure_static
    run_make
  )
}

build_gettext() {
  # Not linked into ffmpeg; skip the multi-hour gettext tree on every OS.
  return 0
}

build_libpng() {
  prepare_tarball "libpng" "${LIBPNG_VER}" \
    "https://downloads.sourceforge.net/project/libpng/libpng16/${LIBPNG_VER}/libpng-${LIBPNG_VER}.tar.${DIST_TARBALL_EXT}" \
    "libpng-${LIBPNG_VER}"
  log "♻️ Compiling libpng"
  (
    cd "${COMPILED}/libpng-${LIBPNG_VER}"
    # libpng < 1.6.38 includes Classic Mac OS <fp.h> whenever TARGET_OS_MAC
    # is defined (every modern macOS SDK). Backport 1.6.38: drop that test.
    perl -0pi -e 's/ \|\| \\\n    defined\(THINK_C\) \|\| defined\(__SC__\) \|\| defined\(TARGET_OS_MAC\)/ || \\\n    defined(THINK_C) || defined(__SC__)/' pngpriv.h
    configure_static --disable-dependency-tracking --disable-silent-rules
    run_make
  )
}

build_enca() {
  [ "${TARGET_OS}" != "win" ] || return 0
  prepare_tarball "enca" "${ENCA_VER}" \
    "https://github.com/nijel/enca/archive/refs/tags/${ENCA_VER}.tar.gz" \
    "enca-${ENCA_VER}"
  log "♻️ Compiling enca"
  (
    cd "${COMPILED}/enca-${ENCA_VER}"
    legacy_cflags
    configure_static
    run_make
  )
}

build_fribidi() {
  prepare_tarball "fribidi" "${FRIBIDI_VER}" \
    "https://github.com/fribidi/fribidi/releases/download/v${FRIBIDI_VER}/fribidi-${FRIBIDI_VER}.tar.xz" \
    "fribidi-${FRIBIDI_VER}"
  log "♻️ Compiling fribidi"
  (
    cd "${COMPILED}/fribidi-${FRIBIDI_VER}"
    if [ "${USE_HARDCODED}" = true ]; then
      configure_static --disable-silent-rules --disable-debug --disable-dependency-tracking
      run_make
    else
      meson setup build --prefix="$(native_path "${SOURCE}")" --libdir=lib \
        --default-library=static --buildtype=release --wrap-mode=nodownload \
        -Db_staticpic=true -Ddocs=false -Dbin=false -Dtests=false
      meson compile -C build -j "${JOBS}"
      meson install -C build --no-rebuild
    fi
  )
  if [ "${TARGET_OS}" = "win" ]; then
    add_pc_cflags fribidi.pc -DFRIBIDI_LIB_STATIC
  fi
}

build_freetype() {
  prepare_tarball "freetype" "${FREETYPE_VER}" \
    "https://downloads.sourceforge.net/project/freetype/freetype2/${FREETYPE_VER}/freetype-${FREETYPE_VER}.tar.${DIST_TARBALL_EXT}" \
    "freetype-${FREETYPE_VER}"
  log "♻️ Compiling freetype"
  (
    cd "${COMPILED}/freetype-${FREETYPE_VER}"
    # Pin freetype's optional deps instead of letting it probe the host:
    # zlib/libpng come from our prefix; bzip2 and brotli (only for .bz2 fonts
    # and WOFF2) would otherwise link the host's libbz2/libbrotli whenever
    # their -dev packages happen to be installed; harfbuzz is built after it.
    configure_static --enable-freetype-config --with-zlib=yes --with-png=yes \
      --with-bzip2=no --with-brotli=no --with-harfbuzz=no
    run_make
  )
}

build_fontconfig() {
  [ "${TARGET_OS}" != "win" ] || return 0
  prepare_tarball "fontconfig" "${FONTCONFIG_VER}" \
    "https://www.freedesktop.org/software/fontconfig/release/fontconfig-${FONTCONFIG_VER}.tar.gz" \
    "fontconfig-${FONTCONFIG_VER}"
  log "♻️ Compiling fontconfig"
  local extra=(--enable-iconv --disable-libxml2 --disable-dependency-tracking --disable-silent-rules --disable-nls --disable-docs --with-libuuid=no --disable-cache-build)
  if [ "${TARGET_OS}" = "linux" ]; then
    # Bake the distro's config/cache locations into the static lib; the
    # default (${SOURCE}/etc/fonts) only exists on the build machine.
    extra+=(--sysconfdir=/etc --localstatedir=/var --with-templatedir=/usr/share/fontconfig/conf.avail)
  fi
  (
    cd "${COMPILED}/fontconfig-${FONTCONFIG_VER}"
    if [ "${USE_HARDCODED}" = false ]; then
      apply_source_backport "scripts/lib/patches/fontconfig.patch" patch
    fi
    configure_static "${extra[@]}"
    make -j "${JOBS}"
    if [ "${TARGET_OS}" = "linux" ]; then
      # Install only the library, headers and .pc; do not touch /etc or /var.
      make -C fontconfig install
      make -C src install
      make install-pkgconfigDATA
    else
      make install
    fi
  )
}

build_harfbuzz() {
  prepare_tarball "harfbuzz" "${HARFBUZZ_VER}" \
    "https://github.com/harfbuzz/harfbuzz/releases/download/${HARFBUZZ_VER}/harfbuzz-${HARFBUZZ_VER}.tar.xz" \
    "harfbuzz-${HARFBUZZ_VER}"
  log "♻️ Compiling harfbuzz"
  (
    cd "${COMPILED}/harfbuzz-${HARFBUZZ_VER}"
    if [ "${USE_HARDCODED}" = true ]; then
      configure_static
      run_make
    else
      meson setup build --prefix="$(native_path "${SOURCE}")" --libdir=lib \
        --default-library=static --buildtype=release --wrap-mode=nodownload \
        -Db_staticpic=true -Dauto_features=disabled -Dfreetype=enabled \
        -Dutilities=disabled -Dtests=disabled -Dsubset=disabled
      meson compile -C build -j "${JOBS}"
      meson install -C build --no-rebuild
    fi
  )
  if [ "${TARGET_OS}" = "win" ]; then
    # harfbuzz is C++ and its autotools .pc lists neither the C++ runtime nor
    # winpthreads, so FFmpeg's hb_buffer_create link test fails on MinGW.
    add_pc_libs_private harfbuzz.pc "$(cxx_runtime_libs)"
  fi
}

build_libass() {
  prepare_tarball "libass" "${LIBASS_VER}" \
    "https://github.com/libass/libass/releases/download/${LIBASS_VER}/libass-${LIBASS_VER}.tar.xz" \
    "libass-${LIBASS_VER}"
  log "♻️ Compiling libass"
  # libass needs a system font provider: CoreText (macOS), DirectWrite
  # (Windows) or fontconfig (Linux). Only macOS/Windows can skip fontconfig.
  local extra=()
  if [ "${TARGET_OS}" = "linux" ]; then
    extra+=(--enable-fontconfig)
  else
    extra+=(--disable-fontconfig)
  fi
  (
    cd "${COMPILED}/libass-${LIBASS_VER}"
    if [ "${USE_HARDCODED}" = false ]; then
      apply_source_backport "scripts/lib/patches/libass.patch" patch
    fi
    configure_static ${extra[@]+"${extra[@]}"}
    run_make
  )
}

build_opus() {
  prepare_tarball "opus" "${OPUS_VER}" \
    "https://downloads.xiph.org/releases/opus/opus-${OPUS_VER}.tar.gz" \
    "opus-${OPUS_VER}"
  log "♻️ Compiling opus"
  local extra=()
  if [ "${TARGET_OS}-${TARGET_ARCH}" = "win-arm64" ]; then
    # celt/arm/armcpu.c has no MinGW CPU detection; NEON is baseline on arm64.
    extra+=(--disable-rtcd)
  fi
  (
    cd "${COMPILED}/opus-${OPUS_VER}"
    configure_static ${extra[@]+"${extra[@]}"}
    run_make
  )
}

build_libogg() {
  prepare_tarball "libogg" "${LIBOGG_VER}" \
    "https://downloads.xiph.org/releases/ogg/libogg-${LIBOGG_VER}.tar.gz" \
    "libogg-${LIBOGG_VER}"
  log "♻️ Compiling libogg"
  (
    cd "${COMPILED}/libogg-${LIBOGG_VER}"
    configure_static --disable-dependency-tracking
    run_make
  )
}

build_libvorbis() {
  prepare_tarball "libvorbis" "${LIBVORBIS_VER}" \
    "https://downloads.xiph.org/releases/vorbis/libvorbis-${LIBVORBIS_VER}.tar.gz" \
    "libvorbis-${LIBVORBIS_VER}"
  log "♻️ Compiling libvorbis"
  (
    cd "${COMPILED}/libvorbis-${LIBVORBIS_VER}"
    remove_obsolete_darwin_flags
    configure_static \
      --with-ogg-libraries="${SOURCE}/lib" \
      --with-ogg-includes="${SOURCE}/include/"
    run_make
  )
}

build_theora() {
  local extension=gz
  if [ "${USE_HARDCODED}" = true ]; then extension=bz2; fi
  prepare_tarball "libtheora" "${THEORA_VER}" \
    "https://downloads.xiph.org/releases/theora/libtheora-${THEORA_VER}.tar.${extension}" \
    "libtheora-${THEORA_VER}"
  log "♻️ Compiling theora"
  (
    cd "${COMPILED}/libtheora-${THEORA_VER}"
    legacy_cflags
    configure_static --disable-asm --disable-examples \
      --with-ogg-libraries="${SOURCE}/lib" \
      --with-ogg-includes="${SOURCE}/include/" \
      --with-vorbis-libraries="${SOURCE}/lib" \
      --with-vorbis-includes="${SOURCE}/include/"
    run_make
  )
}

build_vidstab() {
  prepare_git "vid.stab" "${VIDSTAB_TAG}" "https://github.com/georgmartius/vid.stab.git" "vidstab"
  log "♻️ Compiling vid.stab"
  local extra=()
  if [ "${TARGET_ARCH}" = "arm64" ]; then
    extra+=(-DSSE2_FOUND=FALSE -DSSE_FOUND=FALSE)
  fi
  (
    cd "${COMPILED}/vidstab"
    cmake_configure -DLIBTYPE=STATIC -DUSE_OMP=OFF -DENABLE_SHARED=off \
      ${extra[@]+"${extra[@]}"} .
    run_make
  )
}

build_snappy() {
  prepare_tarball "snappy" "${SNAPPY_VER}" \
    "https://github.com/google/snappy/archive/refs/tags/${SNAPPY_VER}.tar.gz" "snappy"
  log "♻️ Compiling snappy"
  (
    cd "${COMPILED}/snappy"
    # snappy adds -Werror for any Clang; newer MSYS2/Homebrew clang releases
    # add warnings that then fail the build. Keep the warnings, drop -Werror.
    perl -pi -e 's/^(\s*set\(CMAKE_CXX_FLAGS "\$\{CMAKE_CXX_FLAGS\}) -Werror"\)/$1")/' CMakeLists.txt
    cmake_configure -DENABLE_SHARED=OFF -DSNAPPY_BUILD_TESTS=OFF \
      -DSNAPPY_BUILD_BENCHMARKS=OFF .
    run_make
  )
}

build_openjpeg() {
  prepare_tarball "openjpeg" "${OPENJPEG_VER}" \
    "https://github.com/uclouvain/openjpeg/archive/refs/tags/v${OPENJPEG_VER}.tar.gz" \
    "openjpeg-${OPENJPEG_VER}"
  log "♻️ Compiling OpenJPEG"
  (
    cd "${COMPILED}/openjpeg-${OPENJPEG_VER}"
    if [ "${USE_HARDCODED}" = false ]; then
      apply_source_backport "scripts/lib/patches/openjpeg.patch" patch
    fi
    # OpenJPEG < 2.5.1 only installs libopenjp2.pc by default on UNIX, and
    # FFmpeg finds it through pkg-config. Ask for it explicitly (no-op later).
    cmake_configure -DBUILD_CODEC=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_PKGCONFIG_FILES=ON .
    run_make
  )
  remove_installed_shared libopenjp2
}

build_aom() {
  prepare_git "aom" "${AOM_TAG}" "https://aomedia.googlesource.com/aom.git" "aom"
  log "♻️ Compiling libaom"
  # Keep runtime CPU detection on everywhere. With it off, aom >= 3.9 calls
  # the best *compiled* flavor directly (SVE/SVE2 on arm64), which SIGILLs on
  # Apple Silicon and on NEON-only arm64 hosts. aom 3.9 detects features via
  # sysctlbyname on macOS, getauxval on Linux, IsProcessorFeaturePresent on
  # Windows; aom 3.5 reports plain NEON on Apple (and MinGW, patched below).
  (
    cd "${COMPILED}/aom"
    if [ "${AOM_TAG}" = v3.5.0 ]; then
      # NASM 3.x moved -Ox from `nasm -hf` to `nasm -hO`; backport upstream
      # aom 6d2b7f71b9 (in v3.14+) so Homebrew/MSYS2 NASM 3 passes test_nasm.
      # Reuse the variable of the existing -hf call (AS_EXECUTABLE in aom 3.5,
      # CMAKE_ASM_NASM_COMPILER in aom 3.9).
      perl -0pi -e 's/(execute_process\(COMMAND (\$\{\w+\}) -hf\s+OUTPUT_VARIABLE nasm_helptext\)\n\n)( *)if\(NOT "\$\{nasm_helptext\}" MATCHES "-Ox"\)/$1$3execute_process(COMMAND $2 -hO OUTPUT_VARIABLE nasm_helptext_o ERROR_QUIET)\n$3if(NOT "\${nasm_helptext}\${nasm_helptext_o}" MATCHES "-Ox")/' \
        build/cmake/aom_optimization.cmake
      grep -q 'nasm_helptext_o' build/cmake/aom_optimization.cmake ||
        die "libaom aom_optimization.cmake no longer matches the NASM 3 patch"
    fi
    # aom < 3.8 (aom_ports/arm_cpudetect.c) only detects arm CPU features with
    # MSVC, Android, Linux or Apple and #errors on MinGW. Those versions have
    # no SVE code, so report plain NEON (baseline on AArch64) like Apple does.
    if [ -f aom_ports/arm_cpudetect.c ]; then
      perl -pi -e 's/^#if !CONFIG_RUNTIME_CPU_DETECT \|\| defined\(__APPLE__\)$/#if !CONFIG_RUNTIME_CPU_DETECT || defined(__APPLE__) || (defined(_WIN32) \&\& !defined(_MSC_VER))/' \
        aom_ports/arm_cpudetect.c
      grep -q 'defined(_WIN32) && !defined(_MSC_VER)' aom_ports/arm_cpudetect.c ||
        die "libaom arm_cpudetect.c no longer matches the MinGW patch"
    fi
    rm -rf aom_build
    mkdir aom_build
    cd aom_build
    local targets=(-DENABLE_TESTS=0 -DENABLE_EXAMPLES=0 -DENABLE_TOOLS=0 -DENABLE_DOCS=0)
    if [ "${USE_HARDCODED}" = false ]; then
      targets+=(-DENABLE_APPS=0)
    fi
    cmake_configure "${COMPILED}/aom" "${targets[@]}" -DLIBTYPE=STATIC \
      -DAOM_TARGET_CPU="$(aom_cpu)"
    run_make
  )
}

build_webp() {
  prepare_tarball "libwebp" "${WEBP_VER}" \
    "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-${WEBP_VER}.tar.gz" \
    "libwebp-${WEBP_VER}"
  log "♻️ Compiling libwebp"
  (
    cd "${COMPILED}/libwebp-${WEBP_VER}"
    cmake_configure \
      -DWEBP_BUILD_ANIM_UTILS=OFF -DWEBP_BUILD_CWEBP=OFF -DWEBP_BUILD_DWEBP=OFF \
      -DWEBP_BUILD_GIF2WEBP=OFF -DWEBP_BUILD_IMG2WEBP=OFF -DWEBP_BUILD_VWEBP=OFF \
      -DWEBP_BUILD_WEBPINFO=OFF -DWEBP_BUILD_WEBPMUX=OFF -DWEBP_BUILD_EXTRAS=OFF .
    run_make
  )
}

build_zimg() {
  prepare_tarball "zimg" "${ZIMG_VER}" \
    "https://github.com/sekrit-twc/zimg/archive/refs/tags/release-${ZIMG_VER}.tar.gz" \
    "zimg-release-${ZIMG_VER}"
  log "♻️ Compiling zimg"
  (
    cd "${COMPILED}/zimg-release-${ZIMG_VER}"
    prepend_include src/zimg/api/zimg.cpp exception
    ./autogen.sh
    local stl=()
    if [ "${TARGET_OS}" = "win" ]; then
      # zimg.pc defaults to Libs.private: -lstdc++ (wrong runtime on LLVM MinGW).
      stl=(STL_LIBS="$(cxx_runtime_libs)")
    fi
    configure_static ${stl[@]+"${stl[@]}"}
    run_make
  )
}

build_svtav1() {
  prepare_git "SVT-AV1" "${SVTAV1_TAG}" "https://gitlab.com/AOMediaCodec/SVT-AV1.git" "SVT-AV1"
  log "♻️ Compiling SVT-AV1"
  local svt_opts
  case "${SVTAV1_TAG}" in
  v1.*) svt_opts=(-DBUILD_DEC=OFF -DBUILD_APPS=OFF -DLIBTYPE=STATIC -DENABLE_SHARED=OFF -DENABLE_STATIC=ON) ;;
  # 4.x ignores LIBTYPE/ENABLE_*, defaults to shared libs, has no decoder,
  # and defaults SVT_AV1_LTO on (LTO bytecode in a static lib breaks FFmpeg's link).
  *) svt_opts=(-DBUILD_APPS=OFF -DBUILD_SHARED_LIBS=OFF -DSVT_AV1_LTO=OFF) ;;
  esac
  (
    cd "${COMPILED}/SVT-AV1"
    cmake_configure "${svt_opts[@]}" .
    run_make
  )
}

build_kvazaar() {
  prepare_tarball "kvazaar" "${KVAZAAR_VER}" \
    "https://github.com/ultravideo/kvazaar/archive/refs/tags/v${KVAZAAR_VER}.tar.gz" \
    "kvazaar-${KVAZAAR_VER}"
  log "♻️ Compiling kvazaar"
  local extra=()
  if [ "${TARGET_OS}" = "win" ]; then
    # clang's -pthread does not pull in winpthreads on MinGW (MSYS2/BtbN fix).
    extra+=(LIBS=-lpthread)
  fi
  (
    cd "${COMPILED}/kvazaar-${KVAZAAR_VER}"
    # The release tarball needs only autoconf. Its Git bootstrap searches parent checkouts.
    autoreconf -if
    configure_static ${extra[@]+"${extra[@]}"}
    run_make
  )
  if [ "${TARGET_OS}" = "win" ]; then
    add_pc_cflags kvazaar.pc -DKVZ_STATIC_LIB
  fi
}

build_udfread() {
  prepare_git "libudfread" "${UDFREAD_TAG}" \
    "https://code.videolan.org/videolan/libudfread.git" "libudfread"
  log "♻️ Compiling libudfread"
  (
    cd "${COMPILED}/libudfread"
    if [ -x ./bootstrap ]; then
      ./bootstrap
      configure_static
      run_make
    else
      build_mesonless_libudfread "${UDFREAD_TAG}"
    fi
  )
}

build_libbluray() {
  prepare_git "libbluray" "${BLURAY_TAG}" \
    "https://code.videolan.org/videolan/libbluray.git" "libbluray"
  log "♻️ Compiling libbluray"
  (
    cd "${COMPILED}/libbluray"
    if [ "${USE_HARDCODED}" = false ]; then
      apply_source_backport "scripts/lib/patches/libbluray.patch" patch
    fi
    namespace_libbluray_private_symbols
    ./bootstrap
    configure_static --disable-dependency-tracking --disable-silent-rules \
      --without-libxml2 --without-freetype --disable-doxygen-doc --disable-bdjava-jar
    run_make
  )
}

# GPU encoders are loaded from the user's driver at runtime (LoadLibrary/dlopen),
# so the binaries gain no new link dependency. NVENC/NVDEC: every Linux target and
# Windows x64. AMF and Quick Sync: Windows x64 only; Quick Sync is not built on
# Linux. Windows arm64 has no NVIDIA/AMD/Intel encoders, so it uses Media Foundation
# (enabled in ffmpeg.sh). VAAPI on Linux is wants_vaapi below.
wants_nvcodec() {
  [ "${TARGET_OS}" = "linux" ] || { [ "${TARGET_OS}" = "win" ] && [ "${TARGET_ARCH}" = "x64" ]; }
}

wants_amf_qsv() {
  [ "${TARGET_OS}" = "win" ] && [ "${TARGET_ARCH}" = "x64" ]
}

build_nvcodec_headers() {
  prepare_git "nv-codec-headers" "${NVCODEC_TAG}" \
    "https://github.com/FFmpeg/nv-codec-headers.git" "nv-codec-headers"
  log "♻️ Installing nv-codec-headers"
  (
    cd "${COMPILED}/nv-codec-headers"
    make PREFIX="${SOURCE}" install
  )
}

build_amf_headers() {
  prepare_tarball "AMF-headers" "${AMF_HEADERS_VER}" \
    "https://github.com/GPUOpen-LibrariesAndSDKs/AMF/releases/download/v${AMF_HEADERS_VER}/AMF-headers-v${AMF_HEADERS_VER}.tar.gz" \
    "amf-headers-v${AMF_HEADERS_VER}"
  log "♻️ Installing AMF headers"
  # FFmpeg includes them as <AMF/core/...>.
  mkdir -p "${SOURCE}/include"
  rm -rf "${SOURCE}/include/AMF"
  cp -R "${COMPILED}/amf-headers-v${AMF_HEADERS_VER}/AMF" "${SOURCE}/include/AMF"
}

build_libvpl() {
  prepare_tarball "libvpl" "${LIBVPL_VER}" \
    "https://github.com/intel/libvpl/archive/refs/tags/v${LIBVPL_VER}.tar.gz" \
    "libvpl-${LIBVPL_VER}"
  # Its wcscpy_s/wcscat_s statement macros break <windows.h> under MinGW GCC
  # (no _MSC_VER), so limit them to old MSVC.
  local dispatcher_defs="${COMPILED}/libvpl-${LIBVPL_VER}/libvpl/src/windows/mfx_dispatcher_defs.h"
  [ -f "${dispatcher_defs}" ] || die "libvpl mfx_dispatcher_defs.h not found"
  sed -i.bak 's/^#if _MSC_VER < 1400$/#if defined(_MSC_VER) \&\& _MSC_VER < 1400/' "${dispatcher_defs}"
  rm -f "${dispatcher_defs}.bak"
  grep -q '^#if defined(_MSC_VER) && _MSC_VER < 1400$' "${dispatcher_defs}" ||
    die "libvpl mfx_dispatcher_defs.h no longer matches the MSVC guard patch"
  log "♻️ Compiling libvpl"
  (
    cd "${COMPILED}/libvpl-${LIBVPL_VER}"
    cmake_configure -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=OFF -DINSTALL_EXAMPLES=OFF \
      -DENABLE_WARNING_AS_ERROR=OFF .
    run_make
  )
  # The dispatcher is C++, but vpl.pc never fills in the C++ runtime it needs.
  add_pc_libs_private vpl.pc "$(cxx_runtime_libs)"
}

# VAAPI on Linux. libva is wrapped in Implib.so stubs, so the binary starts
# without libva; libdrm is static and only needed to compile libva-drm.
wants_vaapi() {
  [ "${TARGET_OS}" = "linux" ]
}

build_libdrm() {
  prepare_tarball "libdrm" "${LIBDRM_VER}" \
    "https://dri.freedesktop.org/libdrm/libdrm-${LIBDRM_VER}.tar.xz" \
    "libdrm-${LIBDRM_VER}"
  log "♻️ Compiling libdrm"
  (
    cd "${COMPILED}/libdrm-${LIBDRM_VER}"
    meson_configure --default-library=static \
      -Dintel=disabled -Dradeon=disabled -Damdgpu=disabled -Dnouveau=disabled \
      -Dvmwgfx=disabled -Domap=disabled -Dexynos=disabled -Dfreedreno=disabled \
      -Dtegra=disabled -Dvc4=disabled -Detnaviv=disabled \
      -Dtests=false -Dman-pages=disabled -Dcairo-tests=disabled -Dvalgrind=disabled
    ninja -C build -j "${JOBS}" install
  )
}

build_libva() {
  prepare_tarball "libva" "${LIBVA_VER}" \
    "https://github.com/intel/libva/releases/download/${LIBVA_VER}/libva-${LIBVA_VER}.tar.bz2" \
    "libva-${LIBVA_VER}"
  prepare_git "Implib.so" "${IMPLIB_TAG}" "https://github.com/yugr/Implib.so.git" "implib"
  log "♻️ Compiling libva"
  (
    cd "${COMPILED}/libva-${LIBVA_VER}"
    meson_configure --default-library=shared \
      -Dwith_x11=no -Dwith_glx=no -Dwith_wayland=no -Denable_docs=false -Ddisable_drm=false
    ninja -C build -j "${JOBS}" install
  )
  generate_libva_stubs
}

# Callback for Implib.so: it must dlopen the soname itself. A missing library
# prints one hint line and exits 1 (never abort).
write_libva_loader() {
  local file=$1 callback=$2
  cat > "${file}" <<EOF
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>

void *${callback}(const char *lib_name) {
  void *handle = dlopen(lib_name, RTLD_LAZY | RTLD_GLOBAL);
  if (handle) {
    return handle;
  }
  fprintf(stderr, "ffmpeg: %s not found; install your distro's libva package (libva2 / libva-drm2) and a VA driver to use VAAPI\n", lib_name);
  exit(1);
}
EOF
}

# Usage: wrap_libva_soname <va|va-drm> <callback> <implib target> <dir>
wrap_libva_soname() {
  local lib=$1 callback=$2 target=$3 dir=$4
  local soname="lib${lib}.so.2"
  cp -L "${SOURCE}/lib/${soname}" "${dir}/${soname}"
  # Keep only the libva API. libva-drm has no version script, so libdrm's
  # exports would otherwise be wrapped as well.
  nm -D --defined-only "${dir}/${soname}" |
    awk '$2 ~ /^[TW]$/ { sub(/@.*/, "", $3); if ($3 ~ /^va/) print $3 }' |
    sort -u > "${dir}/${lib}.symbols"
  [ -s "${dir}/${lib}.symbols" ] || die "No VA-API symbols found in ${soname}"
  "$(python_bin)" "${COMPILED}/implib/implib-gen.py" --target "${target}" \
    --dlopen-callback "${callback}" --library-load-name "${soname}" \
    --symbol-list "${dir}/${lib}.symbols" --outdir "${dir}" "${dir}/${soname}"
  write_libva_loader "${dir}/${lib}-load.c" "${callback}"
  ${CC} ${CFLAGS} -c "${dir}/${soname}.tramp.S" -o "${dir}/${lib}-tramp.o"
  ${CC} ${CFLAGS} -c "${dir}/${soname}.init.c" -o "${dir}/${lib}-init.o"
  ${CC} ${CFLAGS} -c "${dir}/${lib}-load.c" -o "${dir}/${lib}-load.o"
  rm -f "${SOURCE}/lib/lib${lib}.a"
  ${AR:-ar} rcs "${SOURCE}/lib/lib${lib}.a" \
    "${dir}/${lib}-tramp.o" "${dir}/${lib}-init.o" "${dir}/${lib}-load.o"
}

# Replaces meson's .pc files: headers from the prefix, no libdrm, no shared libva.
write_libva_pc() {
  local name=$1 libs=$2
  cat > "${SOURCE}/lib/pkgconfig/${name}.pc" <<EOF
prefix=${SOURCE}
exec_prefix=\${prefix}
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: ${name}
Description: VA-API ${name} (lazy-loaded stubs; the system library is loaded at runtime)
Version: ${LIBVA_VER}
Libs: -L\${libdir} ${libs} -ldl -lpthread
Cflags: -I\${includedir}
EOF
}

# Stubs are built from the shared libva the recipe just installed. The
# .so files are then removed so that -lva/-lva-drm resolve to the stub archives.
generate_libva_stubs() {
  local target stub_dir="${COMPILED}/libva-stubs"
  case "${TARGET_ARCH}" in
    x64) target=x86_64-linux-gnu ;;
    arm64) target=aarch64-linux-gnu ;;
    *) die "No Implib.so target for ${TARGET_ARCH}" ;;
  esac
  rm -rf "${stub_dir}"
  mkdir -p "${stub_dir}"
  wrap_libva_soname va ffmpeg_vaapi_load_va "${target}" "${stub_dir}"
  wrap_libva_soname va-drm ffmpeg_vaapi_load_va_drm "${target}" "${stub_dir}"
  rm -f "${SOURCE}"/lib/libva*.so*
  write_libva_pc libva "-lva"
  write_libva_pc libva-drm "-lva-drm -lva"
}

build_all_deps() {
  build_xz
  build_zlib
  build_libxml2
  build_libiconv
  build_lame
  build_x264
  build_x265
  build_vpx
  build_expat
  build_gettext
  build_libpng
  build_enca
  build_fribidi
  build_freetype
  build_fontconfig
  build_harfbuzz
  build_libass
  build_opus
  build_libogg
  build_libvorbis
  build_theora
  build_vidstab
  build_snappy
  build_openjpeg
  build_aom
  build_webp
  build_zimg
  build_svtav1
  build_kvazaar
  build_udfread
  build_libbluray
  if wants_vaapi; then
    build_libdrm
    build_libva
  fi
  if wants_nvcodec; then
    build_nvcodec_headers
  fi
  if wants_amf_qsv; then
    build_amf_headers
    build_libvpl
  fi
}

platform_build_script() {
  case "${TARGET_OS}" in
    macos) echo "${SCRIPTS_DIR}/macos/build.sh" ;;
    linux) echo "${SCRIPTS_DIR}/linux/build.sh" ;;
    win) echo "${SCRIPTS_DIR}/windows/build.sh" ;;
    *) die "No build script for ${TARGET_OS}" ;;
  esac
}

# Hash of everything that can change the contents of ${SOURCE}: the recipes,
# the pinned versions and source locks, the target, the prefix path baked into
# .pc/.la files, the build flags and the toolchain versions. ffmpeg.sh is left
# out on purpose: FFmpeg-only changes must not force a dependency rebuild.
deps_fingerprint() {
  {
    echo "deps-fingerprint-v1"
    if [ "${DBUILD_PRODUCT:-}" = "libmpv" ]; then
      echo "libmpv $(sha256_file "${REPO_DIR}/libmpv/native.sh")"
    fi
    echo "target=${TARGET_OS}-${TARGET_ARCH} hardcoded=${USE_HARDCODED} prefix=${SOURCE}"
    local file digest
    for file in "${LIB_DIR}/common.sh" "${LIB_DIR}/deps.sh" "${LIB_DIR}/versions.sh" "${LIB_DIR}"/patches/*.patch \
      "${REPO_DIR}/scripts/source-notices.py" "${REPO_DIR}/scripts/source-provenance.py" \
      "$(platform_build_script)" "${SOURCE_CHECKSUMS}" "${SOURCE_GIT_LOCKS}"; do
      digest=$(sha256_file "${file}") || return 1
      echo "$(basename "${file}") ${digest}"
    done
    echo "CC=${CC:-} CXX=${CXX:-} MSYSTEM=${MSYSTEM:-} HOST=${HOST_TRIPLET}"
    echo "MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-}"
    echo "CFLAGS=${CFLAGS:-} CXXFLAGS=${CXXFLAGS:-} CPPFLAGS=${CPPFLAGS:-} LDFLAGS=${LDFLAGS:-}"
    echo "CMAKE=${CMAKE_PLATFORM_ARGS[*]:-}"
    ${CC} --version 2>&1 || true
    ${CXX} --version 2>&1 || true
    echo "SDKROOT=${SDKROOT:-} AR=${AR:-ar} RANLIB=${RANLIB:-ranlib}"
    local tool
    for tool in cmake autoconf automake "${PKG_CONFIG:-pkg-config}"; do
      "${tool}" --version || return 1
    done
    if [ "${USE_HARDCODED}" = false ] || [ "${TARGET_OS}" = linux ] || [ "${DBUILD_PRODUCT:-}" = libmpv ]; then
      meson --version || return 1
      ninja --version || return 1
    fi
    nasm -v 2>&1 || true
    case "${TARGET_OS}" in
      macos) xcrun --show-sdk-version 2>&1 || true ;;
      linux) ldd --version 2>&1 | head -n 1 || true ;;
      win)
        # The CRT and Windows headers are baked into every static lib.
        pacman -Q "${MINGW_PACKAGE_PREFIX:-}-crt" "${MINGW_PACKAGE_PREFIX:-}-headers" \
          "${MINGW_PACKAGE_PREFIX:-}-winpthreads" 2>&1 || true
        ;;
    esac
  } | sha256_stdin
}

# Build every dependency into ${SOURCE}, or, with FFMPEG_REUSE_DEPS=1, keep a
# prefix left by an earlier build (or restored by CI) whose fingerprint still
# matches. A missing or stale prefix is wiped and rebuilt from scratch.
build_or_reuse_deps() {
  local stamp="${SOURCE}/.deps-fingerprint"
  local NOTICE_PARTS="${COMPILED}/.dependency-notices"
  local notices="${SOURCE}/.dependency-notices.txt"
  local fingerprint
  fingerprint=$(deps_fingerprint)
  if [ "${FFMPEG_REUSE_DEPS:-0}" = "1" ] && [ -f "${stamp}" ] &&
    [ "$(cat "${stamp}")" = "${fingerprint}" ] && [ -s "${notices}" ] &&
    [ -f "${notices}.sha256" ] && [ "$(sha256_file "${notices}")" = "$(cat "${notices}.sha256")" ]; then
    log "♻️ Reusing dependency prefix ${SOURCE} (fingerprint ${fingerprint:0:12})"
    run_prepare_prefix
    return 0
  fi
  if [ "${FFMPEG_REUSE_DEPS:-0}" = "1" ]; then
    log "♻️ No reusable dependency prefix (fingerprint ${fingerprint:0:12}); building all dependencies"
  fi
  rm -rf "${SOURCE}"
  mkdir -p "${SOURCE}"
  run_prepare_prefix
  build_all_deps
  "$(python_bin)" "${REPO_DIR}/scripts/source-notices.py" merge "${notices}" "${NOTICE_PARTS}"
  sha256_file "${notices}" > "${notices}.sha256"
  printf '%s\n' "${fingerprint}" > "${stamp}"
}

# Platform scripts may define prepare_prefix() to seed ${SOURCE} before the
# dependencies build (it also runs when a prefix is reused).
run_prepare_prefix() {
  if declare -F prepare_prefix >/dev/null; then
    prepare_prefix
  fi
}
