# Static FFmpeg Builder

Native, production-grade scripts that compile **static-dep** FFmpeg binaries (`ffmpeg` and `ffprobe`) for macOS, Linux, and Windows. An npm CLI is the command surface; each target still builds on that OS/arch.

Each `ffmpeg_<os>_<arch>.7z` contains the two programs, `COPYING.GPLv2`, `DISTRIBUTION.md` and `THIRD-PARTY-NOTICES.txt` at its root.

## Prerequisites

1. **Node.js 26.13.0 LTS** (supports `^24.22.1 || >=26.13.0`, npm `>=12.2.1`)
2. **Vendored FFmpeg** in `./ffmpeg_src` (this repo already vendors 9.0.2)
3. Platform bootstrap, then `npm run setup:*` for the rest of the host toolchain:

```bash
npm run setup          # current machine
npm run setup:mac      # Homebrew + Xcode CLT + Rosetta
npm run setup:deb      # apt packages on Debian/Ubuntu (p7zip-full; 7zip if available)
npm run setup:win      # MSYS2 packages (+ 7-Zip via Chocolatey if present)
```

`setup:mac` needs [Homebrew](https://brew.sh). `setup:deb` is Debian/Ubuntu only (Fedora/Arch are unsupported). `setup:win` needs [MSYS2](https://www.msys2.org/) first (`MINGW64` on x64, `CLANGARM64` on arm64). The npm CLI locates `C:\msys64\usr\bin\bash.exe` or `MSYS2_BASH`. On Windows ARM64, also run `npm run setup:win -- --arch x64` before building the x64 target.

Intel macOS builds on Apple Silicon run `scripts/macos/build.sh` under Rosetta (`arch -x86_64 /bin/bash`), not the arm64 Node binary.

Both macOS architectures are compiled with a minimum deployment target of macOS 15.0.

## Usage

```bash
npm run setup                 # install local host tools
npm run build                 # current OS + arch
npm run build:mac             # current macOS arch
npm run build:mac:arm64
npm run build:mac:x64
npm run build:linux
npm run build:linux:x64
npm run build:linux:arm64
npm run build:win:x64
npm run build:win:arm64

npm run pack                  # pack every built bin/<os>/<arch>
npm run pack:mac:arm64
npm run reset                 # src_cache, bin, work, dist
```

On an Apple Silicon Mac, `npm run dbuild` builds all six targets locally. It
runs both macOS and both Docker Linux targets concurrently, then runs Windows
arm64 and x64 concurrently in the Parallels `Debug-Win` VM. The command needs
a clean committed worktree, Docker Desktop, Rosetta, Parallels shared folders,
and the platform setup tools. Use `DBUILD_JOBS_PER_TARGET` to override the
automatically bounded compile threads. Results and checksums are written to
`dist/dbuild-report.json`.

### Build the libmpv playback library

From a clean committed checkout on the same Apple Silicon host, run
`npm run build:libmpv`. It uses the same Rosetta, Docker and Parallels targets,
`.env` VM selection and job limit as `dbuild`. Install Meson and Ninja on
the Mac and in both MSYS2 environments (`npm run setup:mac` / `setup:win`).
For a single-target retry from the Mac, use the existing runner with
`DBUILD_PRODUCT=libmpv`, e.g. `DBUILD_PRODUCT=libmpv node scripts/dbuild-linux.js build --arch arm64 --jobs 6`.

The `libmpv/` recipe builds mpv against the vendored FFmpeg source, using
the playback libraries rather than the `ffmpeg` command. mpv v0.42.0 and
libplacebo v7.387.0 are pinned in `source-git-locks.txt`. The macOS recipe
applies upstream mpv fix `f32e7ef1e8` for OpenGL builds without Vulkan;
mpv's version string therefore includes `-dirty` on macOS. The six outputs
are `dist/libmpv_{macOS,linux,win}_{arm64,x64}.7z`. Each contains the native
library and C headers; Windows also includes the MinGW import library. The
macOS outputs are per-architecture dylibs, not a universal XCFramework.

`dist/libmpv-report.json` records the build commit, per-target status and
archive SHA-256. The target smoke test extracts its archive, loads libmpv,
checks the embedded FFmpeg version, and plays a WAV to EOF using null output.
This test does not verify hardware decoding or app signing.

To select your Parallels VM persistently, copy `.env.example` to `.env` in the
repository root, then set `DBUILD_WINDOWS_VM` to the exact name shown by
`prlctl list --all`:

```bash
cp .env.example .env
```

For example, `.env` can contain:

```dotenv
DBUILD_WINDOWS_VM=win-ffmpeg-builder
```

Both `npm run dbuild` and `node scripts/dbuild-windows.js preflight` read this
setting automatically, regardless of the terminal's current directory. An
existing environment variable takes precedence. VM names with spaces work;
single or double quotes are optional. `.env` is ignored by Git and excluded
from the Docker image build context; `.env.example` is tracked. If neither
the file nor the environment specifies a VM, the default remains `Debug-Win`.

For historical rebuilds, pass `--use-hardcoded` after `--` to select the older dependency table. It includes versions of Expat, libpng and libwebp with published security fixes in later releases. Use the default profile for new distributions.

```bash
npm run build:mac:arm64 -- --use-hardcoded
```

The original `./build_arm64.sh` and `./build_x86_64.sh` wrappers still work.

## Artifacts

| Target | Binaries | Archive |
|---|---|---|
| macOS arm64 | `bin/macos/arm64/{ffmpeg,ffprobe}` | `dist/ffmpeg_macOS_arm64.7z` |
| macOS x64 | `bin/macos/x64/{ffmpeg,ffprobe}` | `dist/ffmpeg_macOS_x64.7z` |
| Linux arm64 | `bin/linux/arm64/{ffmpeg,ffprobe}` | `dist/ffmpeg_linux_arm64.7z` |
| Linux x64 | `bin/linux/x64/{ffmpeg,ffprobe}` | `dist/ffmpeg_linux_x64.7z` |
| Windows arm64 | `bin/win/arm64/{ffmpeg.exe,ffprobe.exe}` | `dist/ffmpeg_win_arm64.7z` |
| Windows x64 | `bin/win/x64/{ffmpeg.exe,ffprobe.exe}` | `dist/ffmpeg_win_x64.7z` |

`ffplay` is not built.

## Branching and releases

Work on `development`. Release archives are built locally with `npm run dbuild`, which builds and smoke-tests all six targets and writes `dist/dbuild-report.json`. When every target passes, merge to `main` and create a **draft** GitHub Release tagged `v<FFmpeg version>` (currently `v9.0.2`) with the six 7z files and [`CHANGELOG.md`](CHANGELOG.md) as the notes:

```bash
python3 scripts/draft-release.py
```

The default draft command checks the six FFmpeg archive hashes against the successful build report and targets its exact commit. Review the draft, then publish it by hand.

For the separate libmpv release, validate the successful dist/libmpv-report.json and all six archive hashes offline, then create or update the libmpv-<version> draft with the exact report attached. Run python3 scripts/draft-release.py --libmpv --validate-only before python3 scripts/draft-release.py --libmpv.

Release numbers follow the vendored FFmpeg tree in `ffmpeg_src/RELEASE`. Keep `package.json` `version` and the changelog heading on the same number when you rebase FFmpeg.

GitHub Actions CI is shelved because local builds are faster and cheaper. `.github/workflows/release.yml` is kept for reference, but every job is disabled, so a manual dispatch builds nothing.

## How it works

1. **Isolated prefix**: libraries install into `$WORK_ROOT/sw`. `PKG_CONFIG_LIBDIR` points only there. CMake ignores Homebrew/`/usr/local` lib dirs. FFmpeg is configured with `--disable-autodetect` and installs to `$WORK_ROOT/ffmpeg`.
2. **Workspace**: a 35.8 GB ramdisk named `tempdisk-<arch>` on a local Mac with ≥64 GiB RAM; otherwise `./work/<os>-<arch>` or `$RUNNER_TEMP`. Each build holds an empty `.ffmpeg-build.lock` directory in its workspace. If a process is killed, confirm the workspace is idle before removing that directory. Build and pack operations also lock each product target under its binary directory. After an interruption, verify the owner exited and recover any `.build-*` files before removing `.build-pack.lock`. The release coordinator holds `work/.dbuild-coordinator.lock`. The build tracks its allocated device and detaches it on exit. Set `FFMPEG_FORCE_DISK=1` to skip the ramdisk.
3. **Source cache**: tarballs and Git object caches live in `./src_cache`. Builds create fresh checkouts of locked commits, including requested submodules.
4. **Locked sources**: every archive is checked against `source-checksums.sha256`; git deps check out commits from `source-git-locks.txt`.
5. **Host tools, built libraries**: cmake/nasm/pkg-config come from the OS or MSYS2 (Linux also needs meson and ninja for libva). Codecs are compiled static and linked into FFmpeg.
6. **Packaging**: `7zz`/`7z` writes both programs, their source-bound third-party notices and their core distribution notices to a temporary archive. After 7-Zip verifies it, the builder replaces the previous archive.
7. **Dependency reuse**: `FFMPEG_REUSE_DEPS=1` keeps `$WORK_ROOT/sw` when its `.deps-fingerprint` matches the current recipes, versions, locks, flags and toolchain, and only rebuilds FFmpeg. Any mismatch wipes the prefix and rebuilds everything. Off by default; CI turns it on. The ramdisk workspace is recreated on every build, so reuse needs `FFMPEG_FORCE_DISK=1` or `WORK_ROOT` on a local Mac with ≥64 GiB RAM.

```bash
FFMPEG_REUSE_DEPS=1 npm run build:mac:arm64
```

When changing a source version, verify the upstream release, download it over HTTPS, and update `source-checksums.sha256` or `source-git-locks.txt` in the same commit. Builds fail closed if a lock is missing or differs.

```bash
python3 test-source-security.py
```

## Verification

After a build, run the same smoke test `dbuild` runs. It checks the macOS 15.0 minimum deployment target, that the binaries only link OS-provided libraries, that the GPU encoders for that target are present (VideoToolbox on macOS; NVENC and VAAPI on Linux; NVENC, AMF, Quick Sync and Media Foundation on Windows x64; Media Foundation on Windows arm64), and encodes a short clip with every external encoder:

```bash
bash scripts/smoke-test.sh macos arm64     # or: macos x64, linux x64, linux arm64
bash scripts/smoke-test.sh win x64         # from an MSYS2 shell on Windows
```

To inspect the linked libraries by hand:

**macOS** — only system libraries/frameworks, no Homebrew paths:

```bash
otool -L bin/macos/arm64/ffmpeg
otool -L bin/macos/x64/ffmpeg
```

**Linux** — glibc and other system libs are expected; no extra prefix paths:

```bash
ldd bin/linux/x64/ffmpeg
```

**Windows** — PE console binaries statically linked against MinGW/libc++. System DLLs such as `d3d11.dll` are expected:

```text
dumpbin /dependents bin\win\x64\ffmpeg.exe
```

## License

The build scripts in this repository are licensed under GPL-2.0-or-later; see [`LICENSE`](LICENSE). `ffmpeg_src/` is the unmodified FFmpeg source tree and keeps its own license files. The FFmpeg command-line programs are built with GPL features. The libmpv product uses a separate configuration. Each product archive includes its core license text, binary-bound third-party notices and [distribution notes](DISTRIBUTION.md). The [original release notes](SOURCE_RELEASE_NOTES_9.0.2.md) identify the dependency versions and patches used in the published 9.0.2 binaries.
