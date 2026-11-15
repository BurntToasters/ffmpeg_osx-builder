# Changelog <!-- Version # Below follows ffmpeg version release-->

## 9.0.2

- Cross-platform native builder for static-dep `ffmpeg` and `ffprobe` on macOS, Linux, and Windows (x64 and arm64).
- npm CLI: `build`, `build:<os>`, `build:<os>:<arch>`, `pack`, and `reset`.
- `ffplay` is no longer built. Release archives are flat 7z files matching `ffmpeg_<os>_<arch>.7z`.
- Manually dispatching the release workflow from `main` drafts a GitHub Release that attaches all six archives and uses this file as the notes. CI does not run on push or on `development`.
- `npm run dbuild` performs the six builds locally from Apple Silicon: four concurrent macOS/Linux targets, then two concurrent Windows targets in Parallels.
- Every CI build runs `scripts/smoke-test.sh`: it rejects non-system dylibs/.so/DLLs and encodes with each external library (x264, x265 8/10-bit, VP9, AV1 via aom and SVT-AV1, kvazaar, WebP, OpenJPEG, Theora, Opus, LAME, Vorbis, zscale, vid.stab; plus fontconfig text on Linux).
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

## General Information:
To comply with the GNU General Public License (GPL) version 3.0 (which governs the combined work due to statically linking GPL and LGPL-3.0 libraries), the full source code of all compiled components is made available or linked below.

---

## FFmpeg Static Build — Linked Components & Credits

The precompiled static binaries link the following components:

### 1. GPL-Licensed Components

| Component | License | Source Repository / Homepage |
| :--- | :--- | :--- |
| **FFmpeg** (Core) | GPL-3.0-or-later | [https://git.ffmpeg.org/ffmpeg](https://git.ffmpeg.org/ffmpeg) |
| **x264** | GPL-2.0-or-later | [https://code.videolan.org/videolan/x264](https://code.videolan.org/videolan/x264) |
| **x265** | GPL-2.0-or-later | [https://bitbucket.org/multicoreware/x265_git](https://bitbucket.org/multicoreware/x265_git) |
| **vidstab** (libvidstab) | GPL-2.0-or-later | [https://github.com/georgmartius/vid.stab](https://github.com/georgmartius/vid.stab) |
| **frei0r** | GPL-2.0-or-later | [https://frei0r.dyne.org](https://frei0r.dyne.org) |
| **rubberband** | GPL-2.0-or-later | [https://breakfastquay.com/rubberband](https://breakfastquay.com/rubberband) |
| **xavs2** | GPL-2.0-or-later | [https://github.com/pkuvcl/xavs2](https://github.com/pkuvcl/xavs2) |
| **xvid** (libxvidcore) | GPL-2.0-or-later | [https://www.xvid.com](https://www.xvid.com) |
| **zvbi** | GPL-2.0-or-later | [https://sourceforge.net/projects/zapping](https://sourceforge.net/projects/zapping) |
| **enca** | GPL-2.0-only | [https://github.com/mharc/enca](https://github.com/mharc/enca) |
| **avisynth** (Windows only) | GPL-2.0-or-later | [https://github.com/AviSynth/AviSynthPlus](https://github.com/AviSynth/AviSynthPlus) |

### 2. LGPL-Licensed Components

| Component | License | Source Repository / Homepage |
| :--- | :--- | :--- |
| **lame** (libmp3lame) | LGPL-2.0-or-later | [https://lame.sourceforge.io](https://lame.sourceforge.io) |
| **fribidi** | LGPL-2.1-or-later | [https://github.com/fribidi/fribidi](https://github.com/fribidi/fribidi) |
| **libiconv** | LGPL-2.1-only | [https://www.gnu.org/software/libiconv](https://www.gnu.org/software/libiconv) |
| **libudfread** | LGPL-2.1-or-later | [https://code.videolan.org/videolan/libudfread](https://code.videolan.org/videolan/libudfread) |
| **libbluray** | LGPL-2.1-or-later | [https://code.videolan.org/videolan/libbluray](https://code.videolan.org/videolan/libbluray) |
| **gettext (libintl)** | LGPL-2.1-or-later | [https://www.gnu.org/software/gettext](https://www.gnu.org/software/gettext) |
| **libssh** | LGPL-2.1-or-later | [https://www.libssh.org](https://www.libssh.org) |
| **chromaprint** | LGPL-2.1-or-later | [https://github.com/acoustid/chromaprint](https://github.com/acoustid/chromaprint) |
| **libplacebo** | LGPL-2.1-or-later | [https://code.videolan.org/videolan/libplacebo](https://code.videolan.org/videolan/libplacebo) |
| **openal-soft** | LGPL-2.0-or-later | [https://openal-soft.org](https://openal-soft.org) |
| **soxr** (libsoxr) | LGPL-2.1-or-later | [https://sourceforge.net/projects/soxr](https://sourceforge.net/projects/soxr) |
| **twolame** | LGPL-2.1-or-later | [http://www.twolame.org](http://www.twolame.org) |
| **xz / liblzma** | LGPL-2.1-or-later | [https://tukaani.org/xz](https://tukaani.org/xz) |
| **gme** (Game Music Emu) | LGPL-2.1-or-later | [https://github.com/libgme/game-music-emu](https://github.com/libgme/game-music-emu) |
| **gmp** (GNU Multiple Precision) | LGPL-3.0-or-later | [https://gmplib.org](https://gmplib.org) |
| **libzmq** (ZeroMQ) | LGPL-3.0-or-later | [https://zeromq.org](https://zeromq.org) |

### 3. Permissive-Licensed Components (MIT, BSD, ISC, Zlib, WTFPL, Public Domain)

| Component | License | Source Repository / Homepage |
| :--- | :--- | :--- |
| **expat** | MIT | [https://github.com/libexpat/libexpat](https://github.com/libexpat/libexpat) |
| **libxml2** | MIT | [https://gitlab.gnome.org/GNOME/libxml2](https://gitlab.gnome.org/GNOME/libxml2) |
| **harfbuzz** | MIT-like | [https://harfbuzz.github.io](https://harfbuzz.github.io) |
| **whisper.cpp** | MIT | [https://github.com/ggerganov/whisper.cpp](https://github.com/ggerganov/whisper.cpp) |
| **nv-codec-headers** (NVENC/NVDEC, Linux + Windows x64) | MIT | [https://github.com/FFmpeg/nv-codec-headers](https://github.com/FFmpeg/nv-codec-headers) |
| **AMF headers** (AMD AMF, Windows x64) | MIT | [https://github.com/GPUOpen-LibrariesAndSDKs/AMF](https://github.com/GPUOpen-LibrariesAndSDKs/AMF) |
| **libva** (VAAPI, Linux; loaded at runtime) | MIT | [https://github.com/intel/libva](https://github.com/intel/libva) |
| **libdrm** (Linux; builds libva-drm only) | MIT | [https://gitlab.freedesktop.org/mesa/drm](https://gitlab.freedesktop.org/mesa/drm) |
| **Implib.so** (Linux VAAPI lazy-load stubs) | MIT | [https://github.com/yugr/Implib.so](https://github.com/yugr/Implib.so) |
| **libvpl** (Intel Quick Sync, Windows x64) | MIT | [https://github.com/intel/libvpl](https://github.com/intel/libvpl) |
| **openjpeg** | BSD-2-Clause | [https://github.com/uclouvain/openjpeg](https://github.com/uclouvain/openjpeg) |
| **kvazaar** | BSD-2-Clause | [https://github.com/ultravideo/kvazaar](https://github.com/ultravideo/kvazaar) |
| **vmaf** | BSD-2-Clause | [https://github.com/Netflix/vmaf](https://github.com/Netflix/vmaf) |
| **dav1d** | BSD-2-Clause | [https://code.videolan.org/videolan/dav1d](https://code.videolan.org/videolan/dav1d) |
| **openh264** | BSD-2-Clause | [https://www.openh264.org](https://www.openh264.org) |
| **libopus** (Opus) | BSD-3-Clause | [https://opus-codec.org](https://opus-codec.org) |
| **libogg** | BSD-3-Clause | [https://xiph.org/ogg](https://xiph.org/ogg) |
| **libvorbis** | BSD-3-Clause | [https://xiph.org/vorbis](https://xiph.org/vorbis) |
| **theora** (libtheora) | BSD-3-Clause | [https://theora.org](https://theora.org) |
| **snappy** | BSD-3-Clause | [https://github.com/google/snappy](https://github.com/google/snappy) |
| **libwebp** (WebP) | BSD-3-Clause | [https://developers.google.com/speed/webp](https://developers.google.com/speed/webp) |
| **libvpx** (VP8/VP9) | BSD-3-Clause | [https://www.webmproject.org](https://www.webmproject.org) |
| **aom** (libaom AV1) | BSD-3-Clause + Patent | [https://aomedia.googlesource.com/aom](https://aomedia.googlesource.com/aom) |
| **rav1e** | BSD-3-Clause | [https://github.com/xiph/rav1e](https://github.com/xiph/rav1e) |
| **openapv** | BSD-3-Clause | [https://github.com/isg-apv/openapv](https://github.com/isg-apv/openapv) |
| **openmpt** (libopenmpt) | BSD-3-Clause | [https://lib.openmpt.org/libopenmpt/](https://lib.openmpt.org/libopenmpt/) |
| **uavs3d** | BSD-3-Clause | [https://github.com/uavs3/uavs3d](https://github.com/uavs3/uavs3d) |
| **svt-av1** (SVT-AV1) | BSD-3-Clause-Clear | [https://gitlab.com/AOMediaCodec/SVT-AV1](https://gitlab.com/AOMediaCodec/SVT-AV1) |
| **lcevcdec** (MPEG-5 LCEVC) | BSD-3-Clause-Clear | [https://github.com/v-nova/lcevcdec](https://github.com/v-nova/lcevcdec) |
| **libass** | ISC | [https://github.com/libass/libass](https://github.com/libass/libass) |
| **zlib** | Zlib | [https://zlib.net](https://zlib.net) |
| **sdl2** (Simple DirectMedia Layer) | Zlib | [https://www.libsdl.org](https://www.libsdl.org) |
| **libpng** | Libpng | [http://www.libpng.org/pub/png/libpng.html](http://www.libpng.org/pub/png/libpng.html) |
| **zimg** (libzimg) | WTFPL | [https://github.com/sekrit-twc/zimg](https://github.com/sekrit-twc/zimg) |

### 4. Apache & MPL-Licensed Components

| Component | License | Source Repository / Homepage |
| :--- | :--- | :--- |
| **openssl** | Apache-2.0 | [https://www.openssl.org](https://www.openssl.org) |
| **opencore-amr** | Apache-2.0 | [https://sourceforge.net/projects/opencore-amr](https://sourceforge.net/projects/opencore-amr) |
| **libaribcaption** | Apache-2.0 | [https://github.com/xqq/libaribcaption](https://github.com/xqq/libaribcaption) |
| **srt** (Secure Reliable Transport) | MPL-2.0 | [https://github.com/Haivision/srt](https://github.com/Haivision/srt) |

### 5. Build Tools

| Tool | License | Source Repository / Homepage |
| :--- | :--- | :--- |
| **cmake** | BSD-3-Clause | [https://cmake.org](https://cmake.org) |
| **nasm** | BSD-2-Clause | [https://www.nasm.us](https://www.nasm.us) |
| **yasm** | BSD-3-Clause | [http://www.tortall.net/projects/yasm](http://www.tortall.net/projects/yasm) |
| **pkg-config** | GPL-2.0-or-later | [https://pkg-config.freedesktop.org](https://pkg-config.freedesktop.org) |
