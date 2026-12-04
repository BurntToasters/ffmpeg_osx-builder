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

cleanup_ramdisk() {
  [ -n "${RAMDISK_DEVICE:-}" ] || return 0
  log "⏏ Detaching builder ramdisk ${RAMDISK_DEVICE}..."
  hdiutil detach "${RAMDISK_DEVICE}" || return 1
  RAMDISK_DEVICE=""
}

create_macos_ramdisk() {
  local volume="tempdisk-${TARGET_ARCH}"
  log "♻️ Creating ramdisk (35.8 GB) for ${volume}..."
  local device
  device=$(hdid -nomount ram://70000000 | awk 'NF { print $1 }')
  [[ "${device}" =~ ^/dev/disk[0-9]+$ ]] || die "Unexpected ramdisk device."
  RAMDISK_DEVICE=${device}
  newfs_hfs -v "${volume}" "${RAMDISK_DEVICE}"
  diskutil mount "${RAMDISK_DEVICE}"
  # A pre-existing volume can already occupy the preferred label.
  WORK_ROOT=$(diskutil info -plist "${RAMDISK_DEVICE}" |
    "$(python_bin)" -c 'import plistlib, sys
info = plistlib.load(sys.stdin.buffer)
if info.get("DeviceNode") != sys.argv[1] or not info.get("Mounted"):
    sys.exit("Could not verify builder ramdisk mount")
print(info["MountPoint"])' "${RAMDISK_DEVICE}")
  [[ "${WORK_ROOT}" = /Volumes/* ]] && [ -d "${WORK_ROOT}" ] || die "Unexpected ramdisk mount point."
}

init_build() {
  SUCCESS=false
  RAMDISK_DEVICE=""
  WORKSPACE_LOCK=""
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
  BIN_OUT="${FFMPEG_ARTIFACT_DIR:-${REPO_DIR}/bin/${TARGET_OS}/${TARGET_ARCH}}"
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
  local status=$?
  if [ -n "${WORKSPACE_LOCK:-}" ]; then
    rmdir "${WORKSPACE_LOCK}" || status=1
  fi
  if ! cleanup_ramdisk; then
    log "Could not detach builder ramdisk ${RAMDISK_DEVICE}." >&2
    [ "${status}" -ne 0 ] || status=1
  fi
  if [ "${status}" -eq 0 ] && [ "${SUCCESS:-false}" = "true" ]; then
    log "🎉 Build finished successfully!"
  else
    log "❌ Build failed. Check the error above."
  fi
  exit "${status}"
}

setup_workspace() {
  if [ -n "${WORK_ROOT:-}" ]; then
    WORKSPACE_KIND=preset
  elif should_use_macos_ramdisk; then
    create_macos_ramdisk
    WORKSPACE_KIND=ramdisk
  elif [ -n "${RUNNER_TEMP:-}" ]; then
    WORK_ROOT="${RUNNER_TEMP}/ffmpeg-build-${TARGET_OS}-${TARGET_ARCH}"
  else
    WORK_ROOT="${REPO_DIR}/work/${TARGET_OS}-${TARGET_ARCH}"
  fi

  mkdir -p "${WORK_ROOT}"
  WORK_ROOT=$(cd "${WORK_ROOT}" && pwd -P)
  [ "${WORK_ROOT}" != / ] || die "The filesystem root cannot be a build workspace."
  local lock="${WORK_ROOT}/.ffmpeg-build.lock"
  mkdir "${lock}" || die "Workspace busy: ${lock}. A crashed build can leave this empty directory."
  WORKSPACE_LOCK="${lock}"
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
  local profile=default
  if [ "${USE_HARDCODED}" = true ]; then profile=hardcoded; fi
  "$(python_bin)" "${REPO_DIR}/scripts/source-provenance.py" begin "${REPO_DIR}" \
    "${COMPILED}" "${DBUILD_PRODUCT:-ffmpeg}" "${TARGET_OS}" "${profile}"
  log "📂 Workspace ${WORKSPACE_KIND}: ${WORK_ROOT}"
}

cleanup_workspace() {
  if [ "${WORKSPACE_KIND}" != "ramdisk" ]; then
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
  local build_tools=()
  if [ "${USE_HARDCODED}" = false ]; then
    build_tools+=(patch)
  fi
  if [ "${USE_HARDCODED}" = false ] || [ "${TARGET_OS}" = linux ] || [ "${DBUILD_PRODUCT:-}" = libmpv ]; then
    build_tools+=(meson ninja)
  fi
  if ((${#build_tools[@]})); then
    for tool in "${build_tools[@]}"; do
      if ! command -v "${tool}" >/dev/null 2>&1; then
        missing+=("${tool}")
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
  REPLY=${actual}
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

record_source_notices() {
  "$(python_bin)" "${REPO_DIR}/scripts/source-notices.py" record \
    "${NOTICE_PARTS:-${COMPILED}/.product-notices}" "$@"
}

apply_source_backport() {
  local rel=$1 mode=$2 snapshot="${COMPILED}/.applied-backports/$1"
  mkdir -p "$(dirname "${snapshot}")"
  cp "${REPO_DIR}/${rel}" "${snapshot}"
  case "${mode}" in
    patch) patch -f -p1 < "${snapshot}" || return 1 ;;
    git) git apply "${snapshot}" || return 1 ;;
    *) die "Unknown backport mode: ${mode}" ;;
  esac
  "$(python_bin)" "${REPO_DIR}/scripts/source-provenance.py" backport \
    "${NOTICE_PARTS:-${COMPILED}/.product-notices}" "${rel}" "${snapshot}"
}

finish_product_notices() {
  local directory=$1 product=$2
  "$(python_bin)" "${REPO_DIR}/scripts/source-provenance.py" finish "${REPO_DIR}" \
    "${COMPILED}" "${SOURCE}/.dependency-notices.txt" || return 1
  "$(python_bin)" "${REPO_DIR}/scripts/source-notices.py" finish "${directory}" \
    "${product}" "${TARGET_OS}" "${TARGET_ARCH}" "${SOURCE}/.dependency-notices.txt" \
    "${COMPILED}/.product-notices"
}

prepare_tarball() (
  local name=$1 ver=$2 url=$3 target_folder=$4
  local archive_name cached scratch snapshot cached_tmp="" extracted_dir
  archive_name=$(basename "${url}")
  cached="${SRC_CACHE}/${archive_name}"
  scratch=$(mktemp -d "${COMPILED}/.archive.XXXXXXXX")
  trap 'rm -rf "${scratch}"; [ -z "${cached_tmp}" ] || rm -f "${cached_tmp}"' EXIT
  snapshot="${scratch}/${archive_name}"

  log "📥 Preparing ${name} ${ver}..."
  if [ -f "${cached}" ]; then
    cp "${cached}" "${snapshot}"
  else
    log "Downloading ${url}..."
    curl --proto '=https' --proto-redir '=https' --tlsv1.2 \
      --connect-timeout 30 --max-time 600 --retry 3 --retry-all-errors \
      -fL -o "${snapshot}" "${url}"
  fi
  verify_archive_checksum "${snapshot}"
  local sha256=${REPLY}
  validate_archive "${snapshot}"
  extracted_dir="${REPLY}"
  mkdir "${scratch}/tree"
  tar -xf "${snapshot}" -C "${scratch}/tree"

  if [ ! -f "${cached}" ]; then
    cached_tmp=$(mktemp "${SRC_CACHE}/.archive.XXXXXXXX")
    cp "${snapshot}" "${cached_tmp}"
    mv -f "${cached_tmp}" "${cached}"
    cached_tmp=""
  fi
  target_folder=${target_folder:-${extracted_dir}}
  rm -rf "${COMPILED}/${target_folder}"
  mv "${scratch}/tree/${extracted_dir}" "${COMPILED}/${target_folder}"
  record_source_notices "${name}" "${url} (SHA-256 ${sha256})" "${COMPILED}/${target_folder}"
)

# Existing caches can be worktrees. Use their object database only.
checkout_locked_tree() {
  local url=$1 commit=$2 cache=$3 dest=$4
  shift 4
  local git_dir="${cache}"
  local tag_options=(--tags)
  if [ "$#" -gt 0 ]; then tag_options=(--no-tags); fi
  if [ -d "${cache}/.git" ]; then
    git_dir="${cache}/.git"
  fi
  local options=(--no-replace-objects -c maintenance.auto=false -c gc.auto=0
    -c core.hooksPath=/dev/null -c core.longpaths=true -c fetch.fsckObjects=true)
  if [ ! -f "${git_dir}/HEAD" ]; then
    git "${options[@]}" init --bare --quiet "${git_dir}"
  fi
  if ! git "${options[@]}" --git-dir="${git_dir}" cat-file -e "${commit}^{commit}" 2>/dev/null; then
    # Keep the pinned object reachable even when upstream later moves a branch.
    if ! git "${options[@]}" --git-dir="${git_dir}" fetch --no-recurse-submodules "${tag_options[@]}" "$@" "${url}" \
      "${commit}:refs/ffmpeg-locks/${commit}"; then
      # Some servers only allow named refs.
      git "${options[@]}" --git-dir="${git_dir}" fetch --no-recurse-submodules "${url}" \
      '+refs/heads/*:refs/remotes/origin/*' '+refs/tags/*:refs/tags/*'
      git "${options[@]}" --git-dir="${git_dir}" update-ref "refs/ffmpeg-locks/${commit}" "${commit}"
    fi
  fi
  git "${options[@]}" init --quiet "${dest}"
  git "${options[@]}" -C "${dest}" remote add origin "${url}"
  git "${options[@]}" -C "${dest}" fetch --no-recurse-submodules "${tag_options[@]}" "$@" "${git_dir}" "${commit}"
  git "${options[@]}" -C "${dest}" checkout --detach "${commit}"
}

prepare_git() {
  local name=$1 ref=$2 url=$3 target_folder=$4
  shift 4
  local cache="${SRC_CACHE}/${name}" dest="${COMPILED}/${target_folder}" commit
  commit=$(expected_git_commit "${name}" "${ref}")
  log "📥 Preparing ${name} at ${commit}..."
  rm -rf "${dest}"
  checkout_locked_tree "${url}" "${commit}" "${cache}" "${dest}"
  record_source_notices "${name}" "${url} @ ${commit}" "${dest}"

  local subpath module suburl subcommit subcache
  for subpath in "$@"; do
    git -C "${dest}" submodule init -- "${subpath}"
    module=$(git -C "${dest}" config -f .gitmodules --get-regexp '^submodule\..*\.path$' |
      awk -v path="${subpath}" '$2 == path { key=$1; sub(/^submodule\./, "", key); sub(/\.path$/, "", key); print key }')
    [ -n "${module}" ] || die "Missing submodule ${subpath} in ${name}"
    suburl=$(git -C "${dest}" config --get "submodule.${module}.url")
    subcommit=$(git -C "${dest}" rev-parse "HEAD:${subpath}")
    subcache="${SRC_CACHE}/.submodules/${name}/${subpath}"
    if [ -d "${cache}/.git/modules/${module}" ]; then
      subcache="${cache}/.git/modules/${module}"
    fi
    checkout_locked_tree "${suburl}" "${subcommit}" "${subcache}" "${dest}/${subpath}" --depth 1
    record_source_notices "${name}/${subpath}" "${suburl} @ ${subcommit}" "${dest}/${subpath}"
  done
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
  if [ "${DBUILD_PRODUCT:-}" = "libmpv" ]; then
    build_libmpv
    finish_product_notices "${FFMPEG_ARTIFACT_DIR:-${REPO_DIR}/bin/libmpv/${TARGET_OS}/${TARGET_ARCH}}" libmpv
    return
  fi
  mkdir -p "${BIN_OUT}"
  local ext=""
  if [ "${TARGET_OS}" = win ]; then ext=".exe"; fi
  "$(python_bin)" - "${FFMPEG_PREFIX}/bin" "${BIN_OUT}" "${ext}" <<'PYTHON' || return 1
import os
import shutil
import sys
import tempfile
from pathlib import Path

source, dest = map(Path, sys.argv[1:3])
names = [name + sys.argv[3] for name in ("ffmpeg", "ffprobe")]
stage = Path(tempfile.mkdtemp(prefix=".install-", dir=dest))
keep_backup = False
try:
    for name in names:
        shutil.copy2(source / name, stage / name)
        if not sys.argv[3]:
            (stage / name).chmod((stage / name).stat().st_mode | 0o111)
        if (dest / name).is_dir():
            raise IsADirectoryError(dest / name)
    first, second = names
    backup = stage / "previous"
    if os.path.lexists(dest / first):
        try:
            os.link(dest / first, backup, follow_symlinks=False)
        except OSError:
            shutil.copy2(dest / first, backup, follow_symlinks=False)
    # New inodes keep macOS signature caching independent of previous builds.
    os.replace(stage / first, dest / first)
    try:
        os.replace(stage / second, dest / second)
    except OSError:
        if os.path.lexists(backup):
            keep_backup = True
            os.replace(backup, dest / first)
            keep_backup = False
        else:
            (dest / first).unlink()
        raise
finally:
    if keep_backup:
        print(f"Previous binary retained at {stage / 'previous'}", file=sys.stderr)
    else:
        shutil.rmtree(stage)
PYTHON
  finish_product_notices "${BIN_OUT}" ffmpeg
  log "💾 Saved binaries to ${BIN_OUT}"
}

# shellcheck source=deps.sh
source "${LIB_DIR}/deps.sh"
# shellcheck source=ffmpeg.sh
source "${LIB_DIR}/ffmpeg.sh"
if [ "${DBUILD_PRODUCT:-}" = "libmpv" ]; then
  source "${LIB_DIR}/../../libmpv/native.sh"
fi
