# Record MSYS2 packages supplying this native target's runtime inputs.
collect_windows_toolchain_notices() {
  local root="${COMPILED}/.windows-runtime-inputs"
  local builtins cxx file selected owner pkg identity listing archive path rel copies input_digest
  local inputs=("${MINGW_PREFIX}/include/windows.h" "${MINGW_PREFIX}/lib/libmingw32.a"
    "${MINGW_PREFIX}/lib/libmingwex.a" "${MINGW_PREFIX}/lib/libwinpthread.a")
  builtins=$(${CC} -print-libgcc-file-name) || die "Cannot resolve compiler builtins."
  inputs+=("${builtins}")
  if [ "${MSYSTEM}" = CLANGARM64 ]; then
    inputs+=("${MINGW_PREFIX}/lib/libc++.a" "${MINGW_PREFIX}/lib/libunwind.a")
  else
    cxx=$(${CXX} -print-file-name=libstdc++.a) || die "Cannot resolve libstdc++."
    inputs+=("${cxx}")
  fi
  mkdir -p "${root}"
  for selected in "${inputs[@]}"; do
    file=$(realpath "$(cygpath -u "${selected}")") || die "Missing Windows runtime input: ${selected}"
    [[ "${file}" = "${MINGW_PREFIX}/"* ]] && [ -f "${file}" ] ||
      die "Windows runtime input is outside ${MINGW_PREFIX}: ${selected}"
    owner=$(pacman -Qqo "${file}") || die "No installed package owns ${file}."
    [[ "${owner}" = "${MINGW_PACKAGE_PREFIX}-"* ]] || die "Unexpected runtime package for ${file}: ${owner}"
    mkdir -p "${root}/${owner}/source/licenses"
    input_digest=$(sha256_file "${file}") || die "Cannot hash Windows runtime file: ${file}"
    printf '%s  %s\n' "${input_digest}" "${file#"${MINGW_PREFIX}/"}" >> "${root}/${owner}/inputs"
  done

  for pkg in "${root}"/*; do
    owner=${pkg##*/}
    identity=$(pacman -Q "${owner}") || die "Cannot identify installed runtime package ${owner}."
    listing=$(pacman -Qlq "${owner}") || die "Cannot list installed files of ${owner}."
    copies=0
    while IFS= read -r path; do
      [[ "${path}" = "${MINGW_PREFIX}/share/licenses/"* ]] && [ -f "${path}" ] || continue
      rel=${path#"${MINGW_PREFIX}/share/licenses/"}
      mkdir -p "${pkg}/source/licenses/$(dirname "${rel}")"
      cp -L "${path}" "${pkg}/source/licenses/${rel}"
      copies=$((copies + 1))
    done <<< "${listing}"
    [ "${copies}" -gt 0 ] || die "Installed runtime package ${identity} has no license files in ${MINGW_PREFIX}/share/licenses."
    archive=$(LC_ALL=C sort -u "${pkg}/inputs")
    record_source_notices "MSYS2/${owner//++/xx}" "pacman ${identity}
Selected toolchain files (SHA-256):
${archive}" "${pkg}/source"
  done
}
