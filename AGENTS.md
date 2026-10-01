# Workspace Rules - Static FFmpeg Builder

These rules define guidelines for AI agents editing or executing code within this workspace.
Edits and additions are allowed to be as detailed or not as the AGENT deems necessary.

## Build and Workspace Isolation
- Compile dependencies into an isolated prefix (`$WORK_ROOT/sw`). Do not link against Homebrew, MacPorts, or distro media libraries. FFmpeg itself installs to `$WORK_ROOT/ffmpeg` so `sw/` holds only dependencies.
- `FFMPEG_REUSE_DEPS=1` (always on in CI) keeps `sw/` when `sw/.deps-fingerprint` matches `deps_fingerprint` (common.sh, deps.sh, versions.sh, the platform build.sh, source locks, target, prefix path, flags, compiler/cmake/nasm/SDK versions). Anything that changes dependency output must be covered by that hash; `ffmpeg.sh` is deliberately excluded. Seed files the prefix needs on every build in a `prepare_prefix` hook (it also runs on reuse), not inline in build.sh.
- Keep `PKG_CONFIG_LIBDIR` pointed only at the isolated prefix. CMake must set `CMAKE_PREFIX_PATH` to that prefix, `CMAKE_INSTALL_LIBDIR=lib`, `CMAKE_POSITION_INDEPENDENT_CODE=ON`, and `CMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF`. That flag also hides `PATH` from `find_program`, so `cmake_configure` passes the sanitized `PATH` as `CMAKE_PROGRAM_PATH` (otherwise CMake cannot find `make`, compilers, or nasm).
- On macOS, pass `CMAKE_IGNORE_PATH` for Homebrew/`/usr/local` **lib and include** (not `bin` — host tools live there). On Linux, ignore `/usr/local` lib/include. FFmpeg is configured with `--disable-autodetect` plus explicit `--enable-*` for the libraries we built.
- On a local Mac with **≥64 GiB** RAM, the builder may use a per-arch HFS ramdisk at `/Volumes/tempdisk-<arch>`. GitHub-hosted runners, `GITHUB_ACTIONS`, `FFMPEG_FORCE_DISK=1`, and machines under 64 GiB must use `./work/<os>-<arch>` or `$RUNNER_TEMP`.
- Copy final binaries (`ffmpeg`, `ffprobe`, or the Windows `.exe` pair) to `./bin/<os>/<arch>` before tearing down the workspace. Then pack `./dist/ffmpeg_<os>_<arch>.7z`.
- Match the build shell architecture: arm64/aarch64 for `*:arm64`, x86_64 for `*:x64`. Native builds only — no cross-compile from another OS.
- On Apple Silicon, `build:mac:x64` runs `scripts/macos/build.sh` under `arch -x86_64` with `/bin/bash` (or Intel Homebrew bash). Never wrap the arm64 Node binary in `arch -x86_64`, and never pick `/opt/homebrew/bin/bash` for an x64 build.

## Platform specifics
- **macOS**: `/usr/bin/clang`, VideoToolbox + neon on arm64, `-arch x86_64` on Rosetta x64. Extra link: `-liconv -lc++ -framework CoreText` (not `-lstdc++`). libiconv is built; gettext is not.
- **Linux**: gcc, static `.a` deps, **dynamic glibc** (do not pass `-static`). `CFLAGS=-fPIC`, `configure --with-pic` for autotools deps. Skip libiconv (glibc). fontconfig uses `--with-libuuid=no` so `uuid-dev` is not required, and is configured with `--sysconfdir=/etc --localstatedir=/var` so the static lib reads the distro's `/etc/fonts` at runtime (only lib/headers/.pc are installed). libass needs `--enable-fontconfig` on Linux (it has no other font provider there). Extra link: `-lstdc++ -lm -lpthread -ldl`. `setup:deb` is Debian/Ubuntu; Fedora/Arch are unsupported. Prefer `p7zip-full`; the `7zip` apt package is Ubuntu 24.04+ only.
- **Windows**: MSYS2 `MINGW64`+gcc for x64, `CLANGARM64`+clang for arm64. zlib uses `./configure --static` (CMake would install `libzlib.a`, not `libz.a`). libvpx is `x86_64-win64-gcc` on x64 and `arm64-win64-gcc` on arm64, with `LD=$CC`. Skip fontconfig and enca; FFmpeg uses DirectWrite via libass. Link with `-static -static-libgcc -static-libstdc++` (MINGW64) or `-static -lc++` (CLANGARM64); CLANGARM64 copies `libc++.a` to `$SOURCE/lib/libstdc++.a` because FFmpeg's snappy check and `zimg.pc` hard-code `-lstdc++`. `cli.js` must not pass `SHELLOPTS`/`BASHOPTS` to `bash.exe` (bash re-exports them, leaking `set -u` into every `./configure`). Scripts are LF (`.gitattributes`).
- **Windows paths**: never set `MSYS2_ARG_CONV_EXCL`. Native MINGW tools (curl, cmake, gcc) rely on MSYS2's automatic `/d/...` → `D:/...` argument conversion. CMake path arguments go through `native_path` (`cygpath -m`).
- **Windows ARM64**: the MSYS2 runtime itself is emulated x86_64, so `uname -m` and `config.guess` report x86_64. Use `host_machine` (reads `MSYSTEM`), and pass `--build/--host=$MINGW_CHOST` to autotools and `--host` to x264 (`HOST_TRIPLET`). x265 uses `-DENABLE_ASSEMBLY=OFF` and opus `--disable-rtcd` on win-arm64.
- **Windows static headers**: append `-DFRIBIDI_LIB_STATIC` and `-DKVZ_STATIC_LIB` to the `.pc` Cflags so consumers do not see `dllimport`. kvazaar also gets `LIBS=-lpthread`.
- **Windows C++ deps**: FFmpeg's configure link-tests with the C driver, so C++ static libs need the runtime in their `.pc`. `cxx_runtime_libs` is `-lstdc++ -lpthread` (MINGW64) or `-lc++ -lunwind -lpthread` (CLANGARM64; MSYS2's `libc++.a` bundles libc++abi, not libunwind). harfbuzz gets it appended, zimg gets it as `STL_LIBS`, and x265's `Libs.private` is replaced (CMake's implicit list contains `-lgcc_s`, a DLL import lib on MinGW).

## Dependency and Cache Management
- All downloads (tarballs and git checkouts) must use `./src_cache` or the isolated `FFMPEG_SRC_CACHE` supplied by parallel `dbuild` targets. Git checkouts disable `maintenance.auto`/`gc.auto`, because a detached `git maintenance` races the `cp -R` into the workspace.
- When adding/modifying dependencies, support both the latest stable release (default) and the hardcoded fallback (via `--use-hardcoded`). Source patches must be no-ops (or guarded) on the version they do not apply to. The hardcoded set needs its own patches: zlib 1.2.13 and libpng 1.6.37 misread the macOS SDK's `TARGET_OS_MAC` as Classic Mac OS, and aom 3.5.0's `arm_cpudetect.c` has no MinGW branch.
- Host tools (cmake, nasm, autoconf, pkg-config, python3, gperf, 7-Zip) come from the OS, Homebrew, or MSYS2. Only libraries are built into the isolated prefix.
- Local (non-CI) machines install those host tools with `npm run setup:mac`, `npm run setup:deb`, or `npm run setup:win`.
- CMake 4 host tools need `CMAKE_POLICY_VERSION_MINIMUM=3.5` and `patch_legacy_cmake` (CMP0025/CMP0054 OLD→NEW) on ancient trees such as x265. CMP0025 NEW reports `AppleClang`, so x265's `STREQUAL "Clang"` check is patched to `MATCHES "Clang"`; otherwise macOS x265 silently drops all asm and fails to link. x265 3.6's host `/proc/cpuinfo` SVE/SVE2 probe is also removed so arm64 release binaries stay NEON-only (GitHub's Neoverse N2 runners have SVE2; many arm64 users do not).
- Old C89 trees (theora, enca) need `-Wno-error=implicit-function-declaration`. vid.stab on arm64 must force SSE off. x265 must pass `-DENABLE_LIBNUMA=OFF`. OpenJPEG is library-only (`-DBUILD_CODEC=OFF`).
- GCC 13+ dropped transitive standard includes: x265's `json11.cpp` gets `<cstdint>` and zimg's `zimg.cpp` gets `<exception>` via `prepend_include`.
- NASM 3.x (Homebrew, MSYS2) moved `-Ox` from `nasm -hf` to `nasm -hO`. libaom < 3.14 rejects it, so `build_aom` backports upstream `6d2b7f71b9` into `aom_optimization.cmake`.
- Never build libaom with `CONFIG_RUNTIME_CPU_DETECT=0`: aom 3.9 then calls its SVE/SVE2 code unconditionally and SIGILLs on Apple Silicon and NEON-only arm64.
- Any build script that exports `CFLAGS`/`CXXFLAGS` must include `-O2`, because a set `CFLAGS` replaces autoconf's default `-g -O2`. Windows also pins `-std=gnu17` (MSYS2 GCC 15+ defaults to C23, which breaks K&R declarations in libiconv) and `-Wno-error=incompatible-pointer-types` on GCC.
- lame is built with `--disable-frontend`; only libmp3lame is linked, and the frontend picks up host termcap on MSYS2.
- `scripts/smoke-test.sh <os> <arch>` runs after every CI build: it rejects non-system dylibs/.so/DLLs and runs each external encoder. Run it locally after changing a recipe.

## Versioning
- Release numbers follow the vendored FFmpeg tree. `package.json` `version`, `ffmpeg_src/RELEASE`, and the current `CHANGELOG.md` heading must stay the same (now `9.0.2`).
- Draft GitHub Releases are tagged `v<FFmpeg version>`.

## Branching
- Feature work happens on `development`.
- Manually dispatching the release workflow from `main` triggers the 6-way native compile matrix (`macos-15` arm64 + Rosetta x64, `ubuntu-24.04`, `ubuntu-24.04-arm`, `windows-latest` MINGW64, `windows-11-arm` CLANGARM64) and the draft GitHub Release. CI never runs on push or on `development` (a dispatch there skips every job) to save Actions minutes, so verify changes locally before release.
- Local test VMs on this Mac (both arm64): UTM `Debug-Linux-arm64` (Ubuntu 26.04, QEMU guest agent: `utmctl exec Debug-Linux-arm64 --cmd ...`) and Parallels `Debug-Win` (Windows 11 ARM, `prlctl exec Debug-Win ...`). Build linux arm64 and win arm64 natively there; win x64 runs under Windows' x64 emulation (MSYS2 MINGW64), which `cli.js` allows on an arm64 PC just like Rosetta on macOS. Copy code in as a `git bundle`, snapshot/clean up after yourself, and run `scripts/smoke-test.sh` on every result.
- `ffmpeg_src/` must be tracked in full (never gitignore it). After rebasing FFmpeg, compare `git ls-files ffmpeg_src` against the upstream tag; FFmpeg's own `.gitignore` hides a few reference files (e.g. `tests/ref/fate/*_g`) that need `git add -f`.
