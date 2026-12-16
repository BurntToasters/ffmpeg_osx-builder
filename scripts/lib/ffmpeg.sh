# Configure, compile, and install vendored FFmpeg.

common_ffmpeg_enables() {
  FFMPEG_COMMON_FLAGS=(
    --enable-gpl
    --disable-autodetect
    --enable-zlib
    --enable-iconv
    --enable-libbluray
    --enable-libopenjpeg
    --enable-libopus
    --enable-libmp3lame
    --enable-libx264
    --enable-libx265
    --enable-libvpx
    --enable-libwebp
    --enable-libass
    --enable-libfreetype
    --enable-libtheora
    --enable-libvorbis
    --enable-libsnappy
    --enable-libaom
    --enable-libvidstab
    --enable-libzimg
    --enable-libsvtav1
    --enable-libkvazaar
    --enable-libharfbuzz
    --pkg-config-flags=--static
    --disable-ffplay
    --enable-runtime-cpudetect
  )
  if [ "${TARGET_OS}" != "win" ]; then
    FFMPEG_COMMON_FLAGS+=(--enable-fontconfig)
  fi
  # --disable-autodetect turns these off, so enable them explicitly.
  if wants_nvcodec; then
    FFMPEG_COMMON_FLAGS+=(--enable-ffnvcodec --enable-cuda --enable-nvenc --enable-nvdec --enable-cuvid)
  fi
  if wants_amf_qsv; then
    FFMPEG_COMMON_FLAGS+=(--enable-amf --enable-libvpl)
  fi
  if wants_vaapi; then
    FFMPEG_COMMON_FLAGS+=(--enable-vaapi)
  fi
  # Media Foundation loads mfplat.dll at runtime, so it adds no import.
  if [ "${TARGET_OS}" = "win" ]; then
    FFMPEG_COMMON_FLAGS+=(--enable-mediafoundation)
  fi
}

# OpenJPEG 2.5.4 prepends -l even when CMake already returned -lpthread
# on CLANGARM64. Give FFmpeg a corrected copy without changing cached deps.
prepare_openjpeg_pkg_config() {
  [ "${TARGET_OS}" = win ] || return 0
  local pc="${SOURCE}/lib/pkgconfig/libopenjp2.pc"
  local overrides="${COMPILED}/ffmpeg-pkgconfig"
  [ -f "${pc}" ] && grep -Eq '^Libs\.private:.*[[:space:]]-l-lpthread([[:space:]]|$)' "${pc}" || return 0

  mkdir -p "${overrides}"
  perl -pe 's/(?<!\S)-l-lpthread(?!\S)/-lpthread/g if /^Libs\.private:/' "${pc}" > "${overrides}/libopenjp2.pc"
  export PKG_CONFIG_PATH="${overrides}:${PKG_CONFIG_PATH}"
}

build_ffmpeg() {
  [ -x "${REPO_DIR}/ffmpeg_src/configure" ] || die "Missing ${REPO_DIR}/ffmpeg_src/configure"

  log "♻️ Compiling FFmpeg"
  rm -rf "${COMPILED}/ffmpeg"
  mkdir -p "${COMPILED}/ffmpeg"
  tar --exclude=.git --exclude=.DS_Store --exclude='._*' -C "${REPO_DIR}/ffmpeg_src" -cf - . |
    tar -C "${COMPILED}/ffmpeg" -xf -
  "$(python_bin)" "${REPO_DIR}/scripts/source-provenance.py" core "${COMPILED}" "${COMPILED}/ffmpeg"

  local release
  release=$(cat "${COMPILED}/ffmpeg/RELEASE")
  record_source_notices ffmpeg "vendored ffmpeg_src, release marker ${release}" "${COMPILED}/ffmpeg"
  common_ffmpeg_enables

  local extra_cflags="-I${SOURCE}/include"
  local extra_ldflags="-L${SOURCE}/lib"
  if [ "${#FFMPEG_EXTRA_CFLAGS[@]}" -gt 0 ]; then
    extra_cflags="${extra_cflags} ${FFMPEG_EXTRA_CFLAGS[*]}"
  fi
  if [ "${#FFMPEG_EXTRA_LDFLAGS[@]}" -gt 0 ]; then
    extra_ldflags="${extra_ldflags} ${FFMPEG_EXTRA_LDFLAGS[*]}"
  fi
  local config_args=(
    --prefix="${FFMPEG_PREFIX}"
    --arch="$(ffmpeg_arch)"
    --cc="${CC}"
    # FFmpeg links the programs with its C++ driver (LDXX) when C++ libs are
    # enabled; its default is g++, which CLANGARM64 does not have.
    --cxx="${CXX}"
    --extra-cflags="${extra_cflags}"
    --extra-ldflags="${extra_ldflags}"
  )
  if [ -n "${PKG_CONFIG:-}" ]; then
    config_args+=(--pkg-config="${PKG_CONFIG}")
  fi
  if [ "${#FFMPEG_EXTRA_LIBS[@]}" -gt 0 ]; then
    config_args+=(--extra-libs="${FFMPEG_EXTRA_LIBS[*]}")
  fi

  (
    cd "${COMPILED}/ffmpeg"
    # ffbuild/version.sh runs `git describe`; when the workspace is ./work
    # inside this repo it would stamp the builder's tag (e.g. v9.0-3-gXXXX)
    # instead of ffmpeg_src/RELEASE. Keep git from looking above COMPILED.
    export GIT_CEILING_DIRECTORIES="${COMPILED}"
    prepare_openjpeg_pkg_config
    ./configure \
      "${config_args[@]}" \
      "${FFMPEG_COMMON_FLAGS[@]}" \
      ${FFMPEG_PLATFORM_FLAGS[@]+"${FFMPEG_PLATFORM_FLAGS[@]}"}
    make -j "${JOBS}"
    make install
  )
}
