# Sourced by the platform build after common.sh has loaded the FFmpeg recipes.
# Only the playback product uses these dependency and configure profiles.
# Linux SDK files must be refreshed even when the static dependency prefix is reused.
prepare_prefix() {
  [ "${TARGET_OS}" = linux ] || return 0
  local system_libdir system_pc sdk tls_lib tls_shared
  system_libdir="/usr/lib/$(${CC} -print-multiarch)"
  system_pc="${system_libdir}/pkgconfig"
  for sdk in alsa openssl libssl libcrypto; do
    [ -f "${system_pc}/${sdk}.pc" ] || die "Missing system SDK: ${system_pc}/${sdk}.pc"
  done
  [ -f "${system_libdir}/libasound.so" ] || die "Missing system ALSA SDK: ${system_libdir}/libasound.so"
  mkdir -p "${SOURCE}/lib/pkgconfig"
  cp "${system_pc}"/{alsa,openssl,libssl,libcrypto}.pc "${SOURCE}/lib/pkgconfig/"
  # Meson prefers static dependencies; retain the distribution's shared TLS runtime.
  for tls_lib in ssl crypto; do
    tls_shared="${system_libdir}/lib${tls_lib}.so"
    [ -f "${tls_shared}" ] || die "Missing system TLS SDK library: ${tls_shared}"
    sed -i "s|^Libs:.*|Libs: ${tls_shared}|" "${SOURCE}/lib/pkgconfig/lib${tls_lib}.pc"
  done
}

build_all_deps() {
  build_zlib
  build_libiconv
  build_libpng
  build_fribidi
  build_freetype
  if [ "${TARGET_OS}" = "linux" ]; then
    build_expat
    build_fontconfig
  fi
  build_harfbuzz
  build_libass
}

common_ffmpeg_enables() {
  FFMPEG_COMMON_FLAGS=(--disable-autodetect --enable-static --disable-shared
    --enable-pic --disable-programs --disable-doc --disable-encoders
    --enable-zlib --enable-iconv --pkg-config-flags=--static)
  case "${TARGET_OS}" in
    macos) FFMPEG_COMMON_FLAGS+=(--enable-securetransport) ;;
    win) FFMPEG_COMMON_FLAGS+=(--enable-schannel) ;;
    linux) FFMPEG_COMMON_FLAGS+=(--enable-openssl) ;;
  esac
}

build_libmpv() (
  set -e
  local prefix="${COMPILED}/mpv-install"
  local out="${FFMPEG_ARTIFACT_DIR:-${REPO_DIR}/bin/libmpv/${TARGET_OS}/${TARGET_ARCH}}"
  local common=(--buildtype=release --wrap-mode=nodownload --libdir=lib
    -Dauto_features=disabled -Db_staticpic=true)
  local platform=() library installed probe=probe
  prepare_git libplacebo v7.387.0 https://github.com/haasn/libplacebo.git libplacebo \
    3rdparty/glad 3rdparty/jinja 3rdparty/markupsafe 3rdparty/fast_float 3rdparty/Vulkan-Headers
  cd "${COMPILED}/libplacebo"
  meson setup build "${common[@]}" --prefix="$(native_path "${prefix}")" \
    --default-library=static -Dopengl=enabled -Ddemos=false
  meson compile -C build -j "${JOBS}"
  meson install -C build --no-rebuild
  # libplacebo's static archive includes C++ charconv functions, but its .pc
  # omits the runtime. libmpv is linked with the C driver.
  local runtime
  case "${TARGET_OS}" in
    macos) runtime=-lc++ ;;
    linux) runtime=-lstdc++ ;;
    win) runtime=$(cxx_runtime_libs) ;;
  esac
  printf '\nLibs.private: %s\n' "${runtime}" >> "${prefix}/lib/pkgconfig/libplacebo.pc"

  export PKG_CONFIG_PATH="${prefix}/lib/pkgconfig:${FFMPEG_PREFIX}/lib/pkgconfig:${SOURCE}/lib/pkgconfig"
  export PKG_CONFIG_LIBDIR="${PKG_CONFIG_PATH}"
  case "${TARGET_OS}" in
    macos)
      local cpu=arm64
      [ "${TARGET_ARCH}" != x64 ] || cpu=x86_64
      platform=(-Dcocoa=enabled -Dswift-build=enabled "-Dswift-flags=-target ${cpu}-apple-macosx15.0"
        -Dgl-cocoa=enabled -Dvideotoolbox-gl=enabled -Dcoreaudio=enabled)
      library=libmpv.2.dylib
      installed="${prefix}/lib/${library}" ;;
    linux)
      platform=(-Dalsa=enabled -Db_lundef=true)
      library=libmpv.so.2
      installed="${prefix}/lib/${library}" ;;
    win)
      platform=(-Dwasapi=enabled -Dwin32-threads=enabled)
      export LDFLAGS="${LDFLAGS} -static"
      library=libmpv-2.dll
      installed="${prefix}/bin/${library}"
      probe=probe.exe ;;
  esac
  local mpv_ref=v0.42.0
  prepare_git mpv "${mpv_ref}" https://github.com/mpv-player/mpv.git mpv
  cd "${COMPILED}/mpv"
  # mpv uses git describe for its runtime version, even on a locked checkout.
  git -c core.hooksPath=/dev/null tag --force "${mpv_ref}" HEAD
  if [ "${TARGET_OS}" = macos ]; then
    # Upstream f32e7ef1e8cd31378a3fb171ed1fa887f8df501f: the Swift view
    # referenced mpv's Vulkan-only MetalLayer even in an OpenGL libmpv build.
    apply_source_backport "libmpv/mpv-no-vulkan.patch" git
  fi
  meson setup build "${common[@]}" --prefix="$(native_path "${prefix}")" \
    --default-library=shared -Dprefer_static=true -Dlibmpv=true -Dcplayer=false \
    -Dgpl=false -Dgl=enabled -Dplain-gl=enabled "${platform[@]}"
  meson compile -C build -j "${JOBS}"
  meson install -C build --no-rebuild
  mkdir -p "${out}/include/mpv"
  cp "${prefix}/include/mpv/"*.h "${out}/include/mpv/"
  rm -f "${out}/${library}"
  cp -L "${installed}" "${out}/${library}"
  if [ "${TARGET_OS}" = "macos" ]; then
    install_name_tool -id "@rpath/${library}" "${out}/${library}"
    codesign --force --sign - "${out}/${library}"
  elif [ "${TARGET_OS}" = "win" ]; then
    cp "${prefix}/lib/libmpv.dll.a" "${out}/"
  fi
  local libs=()
  if [ "${TARGET_OS}" = linux ]; then libs=(-ldl); fi
  ${CC} -I"${out}/include" "${REPO_DIR}/libmpv/probe.c" \
    -o "${out}/${probe}" ${libs[@]+"${libs[@]}"}
)
