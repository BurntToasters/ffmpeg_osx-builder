# Shared helpers for native FFmpeg builds. Requires bash.

set -euo pipefail
# If SHELLOPTS/BASHOPTS came in via the environment, bash re-exports them with
# our errexit/nounset/pipefail, which breaks every autoconf ./configure.
export -n SHELLOPTS BASHOPTS 2>/dev/null || true

LIB_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPTS_DIR=$(cd "${LIB_DIR}/.." && pwd)

die() {
  echo "❌ $*" >&2
  exit 1
}

log() {
  echo "$*"
}

host_os_name() {
  case "$(uname -s)" in
    Darwin) echo macos ;;
    Linux) echo linux ;;
    MINGW*|MSYS*|CYGWIN*|CLANG*|UCRT*) echo win ;;
    *) echo unknown ;;
  esac
}

# MSYS2's own runtime is x86_64 even on Windows ARM64 (it runs emulated), so
# uname -m reports x86_64 inside CLANGARM64. Trust MSYSTEM there instead.
host_machine() {
  if [ "$(host_os_name)" = "win" ]; then
    case "${MSYSTEM:-}" in
      CLANGARM64) echo aarch64 ; return ;;
      MINGW64|UCRT64|CLANG64) echo x86_64 ; return ;;
    esac
  fi
  uname -m
}

# Native Windows tools (MINGW cmake) need C:/... paths, not /c/... ones.
native_path() {
  if [ "${TARGET_OS:-}" = "win" ]; then
    cygpath -m "$1"
  else
    printf '%s\n' "$1"
  fi
}

# CMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF also hides PATH from
# find_program, so CMake cannot find make, compilers, nasm, or perl.
# Hand it the (already sanitized) PATH as a program-only search path.
cmake_program_path() {
  local entry out=""
  local IFS=:
  for entry in ${PATH}; do
    [ -n "${entry}" ] && [ -d "${entry}" ] || continue
    out="${out:+${out};}$(native_path "${entry}")"
  done
  printf '%s\n' "${out}"
}

require_os() {
  local expected=$1
  local actual
  actual=$(host_os_name)
  if [ "${actual}" != "${expected}" ]; then
    die "This script must run on ${expected} (host is ${actual})."
  fi
}

require_arch() {
  local host
  host=$(host_machine)
  case "${TARGET_ARCH}" in
    arm64)
      case "${host}" in
        arm64|aarch64) ;;
        *) die "arm64 build requires an arm64/aarch64 shell (uname -m=${host})." ;;
      esac
      ;;
    x64)
      case "${host}" in
        x86_64|amd64) ;;
        *) die "x64 build requires an x86_64 shell (uname -m=${host})." ;;
      esac
      ;;
    *)
      die "Unsupported TARGET_ARCH '${TARGET_ARCH}'."
      ;;
  esac
}

ffmpeg_arch() {
  case "${TARGET_OS}-${TARGET_ARCH}" in
    macos-arm64) echo arm64 ;;
    macos-x64) echo x86_64 ;;
    linux-arm64|win-arm64) echo aarch64 ;;
    linux-x64|win-x64) echo x86_64 ;;
    *) die "No FFmpeg --arch mapping for ${TARGET_OS}/${TARGET_ARCH}" ;;
  esac
}

aom_cpu() {
  case "${TARGET_ARCH}" in
    arm64) echo arm64 ;;
    x64) echo x86_64 ;;
    *) die "No AOM CPU mapping for ${TARGET_ARCH}" ;;
  esac
}

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{ print $1 }'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{ print $1 }'
  else
    die "Need sha256sum or shasum to verify archives."
  fi
}

sha256_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | awk '{ print $1 }'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | awk '{ print $1 }'
  else
    die "Need sha256sum or shasum."
  fi
}

python_bin() {
  if command -v python3 >/dev/null 2>&1; then
    command -v python3
  elif command -v python >/dev/null 2>&1; then
    command -v python
  else
    die "python3 is required."
  fi
}

detect_jobs() {
  if command -v nproc >/dev/null 2>&1; then
    nproc
  elif command -v sysctl >/dev/null 2>&1; then
    sysctl -n hw.ncpu
  else
    echo 4
  fi
}

validate_positive_integer() {
  local name=$1
  local value=$2
  if [[ ! "${value}" =~ ^[1-9][0-9]*$ ]]; then
    die "${name} must be a positive integer (got '${value}')."
  fi
}

macos_total_ram() {
  sysctl -n hw.memsize
}

should_use_macos_ramdisk() {
  [ "${TARGET_OS}" = "macos" ] || return 1
  [ -z "${GITHUB_ACTIONS:-}" ] || return 1
  [ "${FFMPEG_FORCE_DISK:-0}" != "1" ] || return 1
  local ram
  ram=$(macos_total_ram)
  # 64 GiB or more: a 35.8 GB ramdisk still leaves headroom for the OS.
  [ "${ram}" -ge 68719476736 ]
}

macos_ramdisk_volume() {
  echo "tempdisk-${TARGET_ARCH}"
}

macos_ramdisk_mount() {
  echo "/Volumes/$(macos_ramdisk_volume)"
}

cleanup_ramdisk() {
  local mount="${1:-$(macos_ramdisk_mount)}"
  if [ -d "${mount}" ] && command -v df >/dev/null 2>&1 && df | grep -q "${mount}"; then
    log "⏏ Ejecting ramdisk ${mount}..."
    diskutil eject "${mount}" || true
    sleep 1
  fi
}

create_macos_ramdisk() {
  local volume mount disk_id
  volume=$(macos_ramdisk_volume)
  mount=$(macos_ramdisk_mount)
  cleanup_ramdisk "${mount}"
  log "♻️ Creating ramdisk (35.8 GB) at ${mount}..."
  disk_id=$(hdid -nomount ram://70000000 | awk '{ print $1 }')
  newfs_hfs -v "${volume}" "${disk_id}"
  diskutil mount "${disk_id}"
  sleep 1
}

init_build() {
  SUCCESS=false
  TARGET_OS="${FFMPEG_BUILD_OS:-}"
  TARGET_ARCH="${FFMPEG_BUILD_ARCH:-}"
  REPO_DIR="${FFMPEG_REPO_DIR:-$(pwd)}"
  USE_HARDCODED=false

  if [ "${FFMPEG_USE_HARDCODED:-0}" = "1" ]; then
    USE_HARDCODED=true
  fi
  local arg
  for arg in "$@"; do
    case "${arg}" in
      --use-hardcoded) USE_HARDCODED=true ;;
    esac
  done

  [ -n "${TARGET_OS}" ] || die "FFMPEG_BUILD_OS is not set."
  [ -n "${TARGET_ARCH}" ] || die "FFMPEG_BUILD_ARCH is not set."

  if [ -f "${REPO_DIR}/ffmpeg_src/RELEASE" ] && [ -f "${REPO_DIR}/package.json" ]; then
    local ffmpeg_version pkg_version
    ffmpeg_version=$(tr -d '[:space:]' < "${REPO_DIR}/ffmpeg_src/RELEASE")
    pkg_version=$(sed -n 's/.*"version": "\([^"]*\)".*/\1/p' "${REPO_DIR}/package.json" | head -n 1)
    if [ -n "${pkg_version}" ] && [ "${pkg_version}" != "${ffmpeg_version}" ]; then
      die "package.json version (${pkg_version}) must match ffmpeg_src/RELEASE (${ffmpeg_version})."
    fi
    log "🎬 Release version ${ffmpeg_version}"
  fi

  # shellcheck source=versions.sh
  source "${LIB_DIR}/versions.sh"

  if [ -n "${FFMPEG_SRC_CACHE:-}" ]; then
    # The cache may be shared by repeated builds, but each concurrent dbuild
    # target supplies its own directory.  Reject control characters before the
    # path reaches mkdir/curl so a malformed environment cannot alter a shell
    # command's meaning.
    case "${FFMPEG_SRC_CACHE}" in
      *$'\n'*|*$'\r'*|*$'\t'*)
        die "FFMPEG_SRC_CACHE contains a control character."
        ;;
    esac
    SRC_CACHE="${FFMPEG_SRC_CACHE}"
  else
    SRC_CACHE="${REPO_DIR}/src_cache"
  fi
  [ -n "${SRC_CACHE}" ] || die "FFMPEG_SRC_CACHE must not be empty."
  SOURCE_CHECKSUMS="${REPO_DIR}/source-checksums.sha256"
  SOURCE_GIT_LOCKS="${REPO_DIR}/source-git-locks.txt"
  BIN_OUT="${REPO_DIR}/bin/${TARGET_OS}/${TARGET_ARCH}"
  CMAKE_PLATFORM_ARGS=()
  # GNU triplet for --build/--host; only set where config.guess is wrong (win).
  HOST_TRIPLET=""
  FFMPEG_EXTRA_CFLAGS=()
  FFMPEG_EXTRA_LDFLAGS=()
  FFMPEG_EXTRA_LIBS=()
  FFMPEG_PLATFORM_FLAGS=()
  WORKSPACE_KIND=disk

  mkdir -p "${SRC_CACHE}" "${BIN_OUT}"

  if [ "${USE_HARDCODED}" = "true" ]; then
    log "⚠️ Using exact hardcoded versions."
  else
    log "🚀 Using latest stable/tested dependency versions."
  fi

  if [ -n "${FFMPEG_BUILD_JOBS:-}" ]; then
    validate_positive_integer FFMPEG_BUILD_JOBS "${FFMPEG_BUILD_JOBS}"
    JOBS="${FFMPEG_BUILD_JOBS}"
  else
    JOBS=$(detect_jobs)
    validate_positive_integer detected_jobs "${JOBS}"
  fi
  log "🚀 Using up to ${JOBS} compile threads."
}

cleanup_exit() {
  if [ "${SUCCESS:-false}" = "true" ]; then
    log "🎉 Build finished successfully!"
  else
    log "❌ Build failed. Check the error above."
  fi
}

setup_workspace() {
  if [ -n "${WORK_ROOT:-}" ]; then
    WORKSPACE_KIND=preset
  elif should_use_macos_ramdisk; then
    create_macos_ramdisk
    WORK_ROOT="$(macos_ramdisk_mount)"
    WORKSPACE_KIND=ramdisk
  elif [ -n "${RUNNER_TEMP:-}" ]; then
    WORK_ROOT="${RUNNER_TEMP}/ffmpeg-build-${TARGET_OS}-${TARGET_ARCH}"
  else
    WORK_ROOT="${REPO_DIR}/work/${TARGET_OS}-${TARGET_ARCH}"
  fi

  SOURCE="${WORK_ROOT}/sw"
  COMPILED="${WORK_ROOT}/compile"
  # FFmpeg installs outside ${SOURCE} so that ${SOURCE} holds only the
  # dependency prefix, which FFMPEG_REUSE_DEPS=1 may keep between builds.
  FFMPEG_PREFIX="${WORK_ROOT}/ffmpeg"
  if [ "${FFMPEG_REUSE_DEPS:-0}" = "1" ]; then
    # build_or_reuse_deps checks the prefix fingerprint and wipes it if stale.
    rm -rf "${COMPILED}" "${FFMPEG_PREFIX}"
  else
    rm -rf "${SOURCE}" "${COMPILED}" "${FFMPEG_PREFIX}"
  fi
  mkdir -p "${SOURCE}" "${COMPILED}"
  log "📂 Workspace ${WORKSPACE_KIND}: ${WORK_ROOT}"
}

cleanup_workspace() {
  if [ "${WORKSPACE_KIND}" = "ramdisk" ]; then
    cleanup_ramdisk
  else
    [ -z "${COMPILED:-}" ] || rm -rf "${COMPILED}"
    [ -z "${FFMPEG_PREFIX:-}" ] || rm -rf "${FFMPEG_PREFIX}"
  fi
}

isolate_env() {
  unset LIBRARY_PATH CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH LD_LIBRARY_PATH || true
  unset PKG_CONFIG_PATH || true
  export PKG_CONFIG_LIBDIR="${SOURCE}/lib/pkgconfig:${SOURCE}/share/pkgconfig"
  export PKG_CONFIG_PATH="${SOURCE}/lib/pkgconfig"
  export CMAKE_PREFIX_PATH="${SOURCE}"
  export ACLOCAL_PATH="${SOURCE}/share/aclocal${ACLOCAL_PATH:+:${ACLOCAL_PATH}}"
}

prepend_path() {
  local entry
  for entry in "$@"; do
    if [ -n "${entry}" ] && [ -d "${entry}" ]; then
      PATH="${entry}:${PATH}"
    fi
  done
  export PATH
}

require_host_tools() {
  local missing=()
  local tool
  for tool in cmake autoconf automake make git curl perl tar; do
    if ! command -v "${tool}" >/dev/null 2>&1; then
      missing+=("${tool}")
    fi
  done
  # The CLANGARM64 MSYS2 environment does not currently ship a usable NASM
  # binary.  win/arm64 recipes disable assembly where needed; every other
  # target still requires NASM.
  if [ "${TARGET_OS}" != "win" ] || [ "${TARGET_ARCH}" != "arm64" ]; then
    if ! command -v nasm >/dev/null 2>&1; then
      missing+=("nasm")
    fi
  fi
  if command -v pkg-config >/dev/null 2>&1; then
    :
  elif command -v pkgconf >/dev/null 2>&1; then
    export PKG_CONFIG=pkgconf
  else
    missing+=("pkg-config")
  fi
  if ! command -v python3 >/dev/null 2>&1 && ! command -v python >/dev/null 2>&1; then
    missing+=("python3")
  fi
  if ! command -v glibtoolize >/dev/null 2>&1 && ! command -v libtoolize >/dev/null 2>&1; then
    missing+=("libtoolize")
  fi
  if [ "${TARGET_OS}" != "win" ] && ! command -v gperf >/dev/null 2>&1; then
    missing+=("gperf")
  fi
  # Only the Linux VAAPI recipes (libdrm, libva) build with meson.
  if [ "${TARGET_OS}" = "linux" ]; then
    local meson_tool
    for meson_tool in meson ninja; do
      if ! command -v "${meson_tool}" >/dev/null 2>&1; then
        missing+=("${meson_tool}")
      fi
    done
  fi
  if ((${#missing[@]} > 0)); then
    die "Missing host tools: ${missing[*]}"
  fi
}

refresh_config_scripts() {
  local automake_libdir
  automake_libdir=$(automake --print-libdir 2>/dev/null || true)
  if [ ! -f "${automake_libdir}/config.guess" ] || [ ! -f "${automake_libdir}/config.sub" ]; then
    return 0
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

  ${CC} -DHAVE_CONFIG_H=1 -D_ISOC99_SOURCE -D_POSIX_C_SOURCE=200809L \
    -I. -Isrc -Isrc/udfread -O3 -fPIC -c src/default_blockinput.c -o "${build_dir}/default_blockinput.o"
  ${CC} -DHAVE_CONFIG_H=1 -D_ISOC99_SOURCE -D_POSIX_C_SOURCE=200809L \
    -I. -Isrc -Isrc/udfread -O3 -fPIC -c src/ecma167.c -o "${build_dir}/ecma167.o"
  ${CC} -DHAVE_CONFIG_H=1 -D_ISOC99_SOURCE -D_POSIX_C_SOURCE=200809L \
    -I. -Isrc -Isrc/udfread -O3 -fPIC -c src/udfread.c -o "${build_dir}/udfread.o"
  ${CC} -DHAVE_CONFIG_H=1 -D_ISOC99_SOURCE -D_POSIX_C_SOURCE=200809L \
    -I. -Isrc -Isrc/udfread -O3 -fPIC -c src/udfread-version.c -o "${build_dir}/udfread-version.o"

  ar cr "${SOURCE}/lib/libudfread.a" "${build_dir}"/*.o
  ranlib "${SOURCE}/lib/libudfread.a"

  install -c -m 644 src/udfread.h "${SOURCE}/include/udfread/udfread.h"
  install -c -m 644 src/blockinput.h "${SOURCE}/include/udfread/blockinput.h"
  install -c -m 644 src/udfread-version.h "${SOURCE}/include/udfread/udfread-version.h"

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

validate_archive() {
  local archive=$1
  local archive_root
  archive_root=$("$(python_bin)" "${REPO_DIR}/verify-source-archive.py" "${archive}") || {
    die "Archive safety validation failed: ${archive}"
  }
  REPLY="${archive_root}"
}

verify_archive_checksum() {
  local archive=$1
  local filename
  filename=$(basename "${archive}")
  local expected actual
  expected=$(awk -v filename="${filename}" '$2 == filename { print $1 }' "${SOURCE_CHECKSUMS}")
  if [[ ! "${expected}" =~ ^[0-9a-f]{64}$ ]]; then
    die "Missing or invalid SHA-256 lock for ${filename}"
  fi
  actual=$(sha256_file "${archive}")
  if [ "${actual}" != "${expected}" ]; then
    die "SHA-256 mismatch for ${filename} (expected ${expected}, got ${actual})"
  fi
}

expected_git_commit() {
  local expected
  expected=$(awk -v name="$1" -v ref="$2" '$1 == name && $2 == ref { print $3 }' "${SOURCE_GIT_LOCKS}")
  if [[ ! "${expected}" =~ ^[0-9a-f]{40}$ ]]; then
    echo "❌ No immutable commit lock for $1 ref $2" >&2
    return 1
  fi
  echo "${expected}"
}

prepare_tarball() {
  local name=$1
  local ver=$2
  local url=$3
  local target_folder=$4
  local archive_name
  archive_name=$(basename "${url}")

  log "📥 Preparing ${name} ${ver}..."
  if [ ! -f "${SRC_CACHE}/${archive_name}" ]; then
    log "Downloading ${url}..."
    rm -f "${SRC_CACHE}/${archive_name}.part"
    curl --proto '=https' --proto-redir '=https' --tlsv1.2 \
      --connect-timeout 30 --max-time 600 --retry 3 --retry-all-errors \
      -fL -o "${SRC_CACHE}/${archive_name}.part" "${url}"
    mv "${SRC_CACHE}/${archive_name}.part" "${SRC_CACHE}/${archive_name}"
  fi

  verify_archive_checksum "${SRC_CACHE}/${archive_name}"
  if ! tar -tf "${SRC_CACHE}/${archive_name}" >/dev/null 2>&1; then
    die "Cached archive is invalid: ${SRC_CACHE}/${archive_name}"
  fi

  validate_archive "${SRC_CACHE}/${archive_name}"
  local extracted_dir="${REPLY}"

  log "Extracting ${archive_name}..."
  tar -xf "${SRC_CACHE}/${archive_name}" -C "${COMPILED}"

  if [ -n "${target_folder}" ] && [ "${extracted_dir}" != "${target_folder}" ]; then
    rm -rf "${COMPILED}/${target_folder}"
    mv "${COMPILED}/${extracted_dir}" "${COMPILED}/${target_folder}"
  fi
}

prepare_git() {
  local name=$1
  local tag=$2
  local url=$3
  local target_folder=$4
  local expected_commit
  expected_commit=$(expected_git_commit "${name}" "${tag}")

  log "📥 Preparing ${name} (git ref ${tag})..."
  # Recent git runs `git maintenance --auto` detached after fetch; it creates
  # and deletes .git/objects/maintenance.lock while cp -R below is copying.
  local repo="${SRC_CACHE}/${name}"
  local nogc=(-c maintenance.auto=false -c gc.auto=0 -c core.longpaths=true)
  if [ ! -d "${repo}" ]; then
    git "${nogc[@]}" clone "${url}" "${repo}"
  else
    git "${nogc[@]}" -C "${repo}" remote set-url origin "${url}"
  fi
  git -C "${repo}" config maintenance.auto false
  git -C "${repo}" config gc.auto 0

  git "${nogc[@]}" -C "${repo}" fetch --all --tags --prune
  git "${nogc[@]}" -C "${repo}" checkout --detach "${expected_commit}"
  local actual_commit
  actual_commit=$(git -C "${repo}" rev-parse HEAD)
  if [ "${actual_commit}" != "${expected_commit}" ]; then
    die "Git source lock mismatch for ${name}: expected ${expected_commit}, got ${actual_commit}"
  fi

  rm -rf "${COMPILED}/${target_folder}"
  cp -R "${SRC_CACHE}/${name}" "${COMPILED}/${target_folder}"
}

remove_installed_shared() {
  local stem=$1
  rm -f "${SOURCE}/lib/${stem}.so" "${SOURCE}/lib/${stem}.so."* \
    "${SOURCE}/lib/${stem}."*.dylib "${SOURCE}/lib/${stem}.dylib" \
    "${SOURCE}/lib/${stem}.dll" "${SOURCE}/lib/${stem}.dll.a" \
    "${SOURCE}/bin/${stem}.dll" 2>/dev/null || true
}

# Host CMake 4+ rejects ancient cmake_minimum_required and CMP00xx OLD.
patch_legacy_cmake() {
  local file
  for file in "$@"; do
    [ -f "${file}" ] || continue
    sed -i.bak \
      -e 's/cmake_policy(SET CMP0025 OLD)/cmake_policy(SET CMP0025 NEW)/g' \
      -e 's/cmake_policy(SET CMP0054 OLD)/cmake_policy(SET CMP0054 NEW)/g' \
      "${file}"
  done
}

cmake_configure() {
  patch_legacy_cmake ./CMakeLists.txt
  local arg
  for arg in "$@"; do
    if [ -f "${arg}/CMakeLists.txt" ]; then
      patch_legacy_cmake "${arg}/CMakeLists.txt"
    fi
  done
  local prefix
  prefix=$(native_path "${SOURCE}")
  cmake \
    -DCMAKE_INSTALL_PREFIX="${prefix}" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_PREFIX_PATH="${prefix}" \
    -DCMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF \
    -DCMAKE_PROGRAM_PATH="$(cmake_program_path)" \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    ${CMAKE_PLATFORM_ARGS[@]+"${CMAKE_PLATFORM_ARGS[@]}"} \
    "$@"
}

# Usage: meson_configure --default-library=<shared|static> [-Doption=value ...]
# Run from the source root. PKG_CONFIG_LIBDIR (isolate_env) keeps probes in ${SOURCE}.
meson_configure() {
  meson setup build \
    --prefix="${SOURCE}" \
    --libdir=lib \
    --buildtype=release \
    -Db_staticpic=true \
    "$@"
}

merge_static_libs() {
  local output=$1
  shift
  if [ "${TARGET_OS}" = "macos" ]; then
    /usr/bin/libtool -static -o "${output}" "$@" 2>/dev/null
    return
  fi
  local script
  script=$(mktemp)
  {
    echo "CREATE ${output}"
    local lib
    for lib in "$@"; do
      echo "ADDLIB ${lib}"
    done
    echo SAVE
    echo END
  } > "${script}"
  ar -M < "${script}"
  rm -f "${script}"
}

install_artifacts() {
  mkdir -p "${BIN_OUT}"
  # Remove first: macOS caches code signatures per vnode, so copying over a
  # binary that already ran leaves a stale signature (SIGKILL on launch).
  if [ "${TARGET_OS}" = "win" ]; then
    rm -f "${BIN_OUT}/ffmpeg.exe" "${BIN_OUT}/ffprobe.exe"
    cp "${FFMPEG_PREFIX}/bin/ffmpeg.exe" "${BIN_OUT}/ffmpeg.exe"
    cp "${FFMPEG_PREFIX}/bin/ffprobe.exe" "${BIN_OUT}/ffprobe.exe"
  else
    rm -f "${BIN_OUT}/ffmpeg" "${BIN_OUT}/ffprobe"
    cp "${FFMPEG_PREFIX}/bin/ffmpeg" "${BIN_OUT}/ffmpeg"
    cp "${FFMPEG_PREFIX}/bin/ffprobe" "${BIN_OUT}/ffprobe"
    chmod +x "${BIN_OUT}/ffmpeg" "${BIN_OUT}/ffprobe"
  fi
  log "💾 Saved binaries to ${BIN_OUT}"
}

# shellcheck source=deps.sh
source "${LIB_DIR}/deps.sh"
# shellcheck source=ffmpeg.sh
source "${LIB_DIR}/ffmpeg.sh"
