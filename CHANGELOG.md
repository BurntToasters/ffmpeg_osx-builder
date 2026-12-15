# Changelog <!-- Version # Below follows ffmpeg version release-->

## 9.1

- Updated the vendored FFmpeg source from 9.0.2 to [upstream n9.1](https://github.com/FFmpeg/FFmpeg/tree/n9.1).
- FFmpeg 9.1 improves the native AAC encoder, adds H.264 data partitioning support and handles JPEG Multi-Picture Format files.
- FFmpeg removed the `asf_o` demuxer. See the [upstream changelog](https://github.com/FFmpeg/FFmpeg/blob/n9.1/Changelog) for more changes.
- Fixed a `dbuild` check that could reject a clean checkout when `src_cache/` contained Git repositories. Ignored build products inside `ffmpeg_src/` still block the build.
- Expanded the archive notices to include FreeType driver credits and file-specific license terms from the dependency sources.

### FFmpeg 9.1 source and licenses

`ffmpeg` and `ffprobe` use FFmpeg's **GPL-2.0-or-later** configuration with x264, x265 and vid.stab. The build uses FreeType under its GPL option and [LAME](https://lame.sourceforge.io/) for MP3 encoding. This software is based in part on the work of the Independent JPEG Group.

Keep `COPYING.GPLv2`, `DISTRIBUTION.md` and `THIRD-PARTY-NOTICES.txt` with the programs. They contain the license, dependency guide, per-target credits, disclaimers and patent notices. The software comes without warranty. Each component retains its own terms.

The builder source contains [FFmpeg n9.1 at `74e4393`](https://github.com/FFmpeg/FFmpeg/commit/74e4393595cf2b5857f0da925c4e0dd74ea306e5), the build scripts, dependency locks and patches. GitHub's automatic source downloads omit the external dependency trees. For redistribution, preserve the complete corresponding source alongside the binaries, including the incorporated libraries and all changes needed to rebuild them. The component table below applies only to **9.0.2**.

## 9.0.2

- Cross-platform native builder for static-dep `ffmpeg` and `ffprobe` on macOS, Linux, and Windows (x64 and arm64).
- npm CLI: `build`, `build:<os>`, `build:<os>:<arch>`, `pack`, and `reset`.
- `ffplay` is no longer built. Release archives are flat 7z files matching `ffmpeg_<os>_<arch>.7z`.
- Release builds run locally. After all six smoke tests pass, maintainers can draft the release with these notes and the six verified archives. The GitHub Actions workflow is shelved.
- `npm run dbuild` performs the six builds locally from Apple Silicon: four concurrent macOS/Linux targets, then two concurrent Windows targets in Parallels.
- Every full local release build runs `scripts/smoke-test.sh`: it rejects non-system dylibs/.so/DLLs and encodes with each external library (x264, x265 8/10-bit, VP9, AV1 via aom and SVT-AV1, kvazaar, WebP, OpenJPEG, Theora, Opus, LAME, Vorbis, zscale, vid.stab; plus fontconfig text on Linux).
- SVT-AV1 is now 4.3.0 (faster multi-threaded encoding, deterministic output with overlays). The smoke test also encodes 10-bit with CONV2's parameters.
- freetype no longer links the build machine's libbz2 (it did on macOS and on Linux hosts with libbz2-dev); the smoke test now allows only the OS runtime libraries.
- `FFMPEG_REUSE_DEPS=1` keeps the built dependency prefix when its fingerprint (recipes, versions, locks, flags, toolchain) is unchanged, so only FFmpeg is recompiled. CI caches that prefix per target.
- Builder: Rosetta x64 runs `arch -x86_64 /bin/bash` (not arm64 Node); Windows zlib/`libz.a`, libvpx `arm64-win64-gcc` on ARM, and static MinGW/libc++ runtimes; Linux PIC + `--disable-autodetect` + fontconfig without libuuid.
- Fixes: libaom no longer crashes with "Illegal instruction" on Apple Silicon (runtime CPU detection stays on); x265 on macOS includes its NEON/SSE assembly again; x265 on Linux arm64 no longer compiles SVE2 code that crashes on NEON-only CPUs; autotools dependencies are built at `-O2` on Linux, macOS x64 and Windows; the vendored FFmpeg tree now includes every n9.0.2 file.
- `--use-hardcoded` builds again on all six targets with current toolchains (zlib 1.2.13 / libpng 1.6.37 on the macOS SDK, libaom 3.5.0 with NASM 3 and on Windows ARM64, x265 3.5 on arm64, OpenJPEG 2.5.0 with clang on Windows).
- CI uses the Node 24 releases of the GitHub actions.
- GPU encoding on Windows and Linux. NVIDIA NVENC/NVDEC (`h264_nvenc`, `hevc_nvenc`, `av1_nvenc`, `cuda` hwaccel, `*_cuvid` decoders) on Linux x64/arm64 and Windows x64; AMD AMF (`*_amf`) and Intel Quick Sync (`*_qsv`, via libvpl) on Windows x64. The encoders load the GPU driver at runtime, so the binaries still start on machines without that GPU and link no new libraries. nv-codec-headers stays on 12.1, the oldest series FFmpeg 9 accepts, so NVIDIA driver 531.61 (Windows) / 530.41 (Linux) or newer is enough. The smoke test now checks these encoders are present (CI has no GPU to encode with).
- VAAPI on Linux (`h264_vaapi`, `hevc_vaapi`, `av1_vaapi`, `vaapi` hwaccel) through libva 2.20.0, loaded at runtime by Implib.so stubs, so the binary still starts without libva installed. Media Foundation encoders (`h264_mf`, `hevc_mf`, `av1_mf`) on Windows x64 and arm64.
- Windows x64 MINGW64/GCC builds compile libvpl 2.17.0 again: its MSVC-only `wcscpy_s`/`wcscat_s` fallbacks no longer break `<windows.h>`.

### License and source for 9.0.2

The 9.0.2 programs used FFmpeg's **GPL-2.0-or-later** configuration. The [historical FFmpeg source](https://github.com/BurntToasters/ffmpeg-static-builds/releases/tag/ffmpeg-v9.0.2) and [9.0.2 build notes](https://github.com/BurntToasters/ffmpeg_osx-builder/blob/d185681ac01d263c3037904cbcf5cb9b5c2883a7/SOURCE_RELEASE_NOTES_9.0.2.md) identify the upstream tree, dependency versions and build changes for those binaries.

### Linked components for 9.0.2

This table records the pins used for the original 9.0.2 release. Current builds use the versions in `scripts/lib/versions.sh` and the backports in `scripts/lib/patches/`.

| Component | Version | License | Targets |
| :--- | :--- | :--- | :--- |
| FFmpeg | 9.0.2 | GPL-2.0-or-later | All |
| x264 | stable `b35605a` | GPL-2.0-or-later | All |
| x265 | 3.6 | GPL-2.0-or-later | All |
| vid.stab | 1.1.1 | GPL-2.0-or-later | All |
| FreeType | 2.13.2 | GPL-2.0-or-later (dual licensed: FTL or GPL; the FTL is not compatible with GPL version 2) | All |
| libbluray | 1.3.4 | LGPL-2.1-or-later | All |
| libudfread | 1.2.0 | LGPL-2.1-or-later | All |
| FriBidi | 1.0.14 | LGPL-2.1-or-later | All |
| libiconv | 1.17 | LGPL-2.1-or-later | macOS, Windows |
| LAME (libmp3lame) | master `ab5a540` | LGPL-2.0-or-later | All |
| libvpx | 1.14.1 | BSD-3-Clause + patent grant | All |
| libaom | 3.9.1 | BSD-2-Clause + patent grant | All |
| SVT-AV1 | 4.3.0 | BSD-3-Clause-Clear + patent grant | All |
| Kvazaar | 2.3.1 | BSD-3-Clause | All |
| Opus, libogg, libvorbis, libtheora | 1.5.2, 1.3.5, 1.3.7, 1.1.1 | BSD-3-Clause | All |
| Snappy | 1.2.1 | BSD-3-Clause | All |
| libwebp | 1.4.0 | BSD-3-Clause + patent grant | All |
| OpenJPEG | 2.5.2 | BSD-2-Clause | All |
| zimg | 3.0.5 | WTFPL | All |
| zlib | 1.3.1 | Zlib | All |
| libpng | 1.6.43 | libpng | All |
| HarfBuzz | 8.5.0 | MIT | All |
| libass | 0.17.1 | ISC | All |
| fontconfig | 2.15.0 | MIT-style | macOS, Linux |
| Expat | 2.6.2 | MIT | macOS, Linux |
| nv-codec-headers | n12.1.14.0 | MIT (headers only) | Linux, Windows x64 |
| AMF headers | 1.5.3 | MIT (headers only) | Windows x64 |
| libvpl | 2.17.0 | MIT | Windows x64 |
| libva | 2.20.0 | MIT (headers only; the library is loaded from the system at run time) | Linux |
| Implib.so | master `a3e167c` | MIT (generated lazy-load stubs) | Linux |
| MinGW-w64 runtime, winpthreads | MSYS2 toolchain | ZPL-2.1, MIT, BSD-3-Clause | Windows |
| libstdc++, libgcc | MSYS2 GCC | GPL-3.0-or-later WITH GCC Runtime Library Exception | Windows x64 |
| libc++, libunwind | MSYS2 LLVM | Apache-2.0 WITH LLVM-exception | Windows arm64 |

Built in the isolated prefix but not linked into the programs: XZ, libxml2, Enca and libdrm. Host tools (CMake, NASM, pkg-config, Python, gperf, meson, ninja, 7-Zip) are not linked.
