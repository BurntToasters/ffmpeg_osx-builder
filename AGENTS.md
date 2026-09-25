# Workspace Rules - Static FFmpeg Builder

These rules define guidelines for AI agents editing or executing code within this workspace.
Edits and additions are allowed to be as detailed or not as the AGENT deems necessary.

## Build and Workspace Isolation
- Compile dependencies into an isolated prefix (`$WORK_ROOT/sw`). Do not link against Homebrew, MacPorts, or distro media libraries.
- Keep `PKG_CONFIG_LIBDIR` pointed only at the isolated prefix. CMake must set `CMAKE_PREFIX_PATH` to that prefix, `CMAKE_INSTALL_LIBDIR=lib`, `CMAKE_POSITION_INDEPENDENT_CODE=ON`, and `CMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF`.
- On macOS, pass `CMAKE_IGNORE_PATH` for Homebrew/`/usr/local` **lib and include** (not `bin` — host tools live there). On Linux, ignore `/usr/local` lib/include. FFmpeg is configured with `--disable-autodetect` plus explicit `--enable-*` for the libraries we built.
- On a local Mac with **≥64 GiB** RAM, the builder may use a per-arch HFS ramdisk at `/Volumes/tempdisk-<arch>`. GitHub-hosted runners, `GITHUB_ACTIONS`, `FFMPEG_FORCE_DISK=1`, and machines under 64 GiB must use `./work/<os>-<arch>` or `$RUNNER_TEMP`.
- Copy final binaries (`ffmpeg`, `ffprobe`, or the Windows `.exe` pair) to `./bin/<os>/<arch>` before tearing down the workspace. Then pack `./dist/ffmpeg_<os>_<arch>.7z`.
- Match the build shell architecture: arm64/aarch64 for `*:arm64`, x86_64 for `*:x64`. Native builds only — no cross-compile from another OS.
- On Apple Silicon, `build:mac:x64` runs `scripts/macos/build.sh` under `arch -x86_64` with `/bin/bash` (or Intel Homebrew bash). Never wrap the arm64 Node binary in `arch -x86_64`, and never pick `/opt/homebrew/bin/bash` for an x64 build.

## Platform specifics
- **macOS**: `/usr/bin/clang`, VideoToolbox + neon on arm64, `-arch x86_64` on Rosetta x64. Extra link: `-liconv -lc++ -framework CoreText` (not `-lstdc++`). libiconv is built; gettext is not.
- **Linux**: gcc, static `.a` deps, **dynamic glibc** (do not pass `-static`). `CFLAGS=-fPIC`, `configure --with-pic` for autotools deps. Skip libiconv (glibc). fontconfig uses `--with-libuuid=no` so `uuid-dev` is not required. Extra link: `-lstdc++ -lm -lpthread -ldl`. `setup:deb` is Debian/Ubuntu; Fedora/Arch are unsupported. Prefer `p7zip-full`; the `7zip` apt package is Ubuntu 24.04+ only.
- **Windows**: MSYS2 `MINGW64`+gcc for x64, `CLANGARM64`+clang for arm64. zlib uses `./configure --static` (CMake would install `libzlib.a`, not `libz.a`). libvpx is `x86_64-win64-gcc` on x64 and `generic-gnu` on arm64. Skip fontconfig and enca; FFmpeg uses DirectWrite via libass. Link with `-static -static-libgcc -static-libstdc++` (MINGW64) or `-static -lc++` (CLANGARM64). Node must set `MSYS2_ARG_CONV_EXCL=*` when spawning `bash.exe`. Scripts are LF (`.gitattributes`).

## Dependency and Cache Management
- All downloads (tarballs and git checkouts) must use the local `./src_cache` directory.
- When adding/modifying dependencies, support both the latest stable release (default) and the hardcoded fallback (via `--use-hardcoded`).
- Host tools (cmake, nasm, autoconf, pkg-config, python3, gperf, 7-Zip) come from the OS, Homebrew, or MSYS2. Only libraries are built into the isolated prefix.
- Local (non-CI) machines install those host tools with `npm run setup:mac`, `npm run setup:deb`, or `npm run setup:win`.
- CMake 4 host tools need `CMAKE_POLICY_VERSION_MINIMUM=3.5` and `patch_legacy_cmake` (CMP0025/CMP0054 OLD→NEW) on ancient trees such as x265.
- Old C89 trees (theora, enca) need `-Wno-error=implicit-function-declaration`. vid.stab on arm64 must force SSE off. x265 must pass `-DENABLE_LIBNUMA=OFF`. OpenJPEG is library-only (`-DBUILD_CODEC=OFF`).

## Versioning
- Release numbers follow the vendored FFmpeg tree. `package.json` `version`, `ffmpeg_src/RELEASE`, and the current `CHANGELOG.md` heading must stay the same (now `9.0.2`).
- Draft GitHub Releases are tagged `v<FFmpeg version>`.

## Branching
- Feature work happens on `development`.
- Merging into `main` is the only trigger for the 6-way native compile matrix (`macos-15` arm64 + Rosetta x64, `ubuntu-24.04`, `ubuntu-24.04-arm`, `windows-latest` MINGW64, `windows-11-arm` CLANGARM64) and the draft GitHub Release.
