<!-- Release notes for https://github.com/BurntToasters/ffmpeg-static-builds -->
# FFmpeg 9.0.2 — Corresponding Source Release

This release preserves the exact, unmodified FFmpeg source corresponding to the FFmpeg 9.0.2 static-dependency binaries distributed by BurntToasters.

## Build recipe identity

The build scripts, configure flags, dependency pins and patches are in [BurntToasters/ffmpeg_osx-builder](https://github.com/BurntToasters/ffmpeg_osx-builder). The macOS and Linux binaries were built at commit `33b2b6044689977a97a4ba9749adb25ee390ae6a`. The Windows binaries were built at commit `9cccb91a09a63e8068e442cfff7ca28455d19fdd`, which differs only by the libvpl patch described below. The Windows C and C++ runtimes (MinGW-w64, winpthreads, libstdc++ and libgcc on x86_64, libc++ and libunwind on arm64) came from the MSYS2 toolchain packages on the build machine.

## Exact FFmpeg source identity

- Protected source branch: [`ffmpeg-static-9.0.2`](https://github.com/BurntToasters/ffmpeg-static-builds/tree/ffmpeg-static-9.0.2)
- Source commit: [`8e3fc17631b300341ef33c9fbee1adf34a0f0523`](https://github.com/BurntToasters/ffmpeg-static-builds/commit/8e3fc17631b300341ef33c9fbee1adf34a0f0523)
- Upstream FFmpeg tag: [`n9.0.2`](https://github.com/FFmpeg/FFmpeg/tree/n9.0.2)
- Upstream FFmpeg commit: [`946fcce07b6dcd0331c8cc609192aeff5e1924f8`](https://github.com/FFmpeg/FFmpeg/commit/946fcce07b6dcd0331c8cc609192aeff5e1924f8)
- Git tree ID: `f314f188666de54687c464fc975e5ee43fae26e1`

The protected BurntToasters source branch and upstream FFmpeg `n9.0.2` have the same Git tree ID. No patches or other changes were applied to FFmpeg. The external libraries listed below were linked at build time; they were not added to or vendored in the FFmpeg source tree.

## License and distributed programs

FFmpeg was configured with `--enable-gpl`, without `--enable-nonfree` and without `--enable-version3`. The resulting `ffmpeg` and `ffprobe` programs are distributed under **GPL-2.0-or-later**. The source tree includes the applicable GPL and LGPL license texts, and every incorporated third-party component retains its own copyright and license notices.

The corresponding binaries were built for:

- macOS 15.0 or newer: arm64 and x86_64
- Linux: arm64 and x86_64, with static media dependencies and dynamic glibc/system libraries
- Windows: arm64 and x86_64, with static compiler runtimes and Windows system DLLs

`ffplay` is not included.

## FFmpeg configuration

The common FFmpeg feature configuration was:

```text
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
```

Platform-specific configuration was:

| Target | Additional configuration |
|---|---|
| macOS arm64 | `--arch=arm64 --target-os=darwin --enable-videotoolbox --enable-neon --enable-fontconfig` |
| macOS x86_64 | `--arch=x86_64 --target-os=darwin --enable-videotoolbox --enable-fontconfig` |
| Linux arm64 | `--arch=aarch64 --target-os=linux --enable-pic --enable-neon --enable-fontconfig --enable-ffnvcodec --enable-cuda --enable-nvenc --enable-nvdec --enable-cuvid --enable-vaapi` |
| Linux x86_64 | `--arch=x86_64 --target-os=linux --enable-pic --enable-fontconfig --enable-ffnvcodec --enable-cuda --enable-nvenc --enable-nvdec --enable-cuvid --enable-vaapi` |
| Windows arm64 | `--arch=aarch64 --target-os=mingw32 --enable-d3d11va --enable-mediafoundation` |
| Windows x86_64 | `--arch=x86_64 --target-os=mingw32 --enable-d3d11va --enable-mediafoundation --enable-ffnvcodec --enable-cuda --enable-nvenc --enable-nvdec --enable-cuvid --enable-amf --enable-libvpl` |

All non-system libraries were installed into an isolated prefix. `PKG_CONFIG_LIBDIR` was limited to that prefix, and FFmpeg received only that prefix through `--extra-cflags` and `--extra-ldflags`.

## Incorporated third-party sources

The release binaries used the exact default sources below.

| Component | Exact source used | Platform scope |
|---|---|---|
| LAME | [`ab5a540ff8ea8af7619365479f62799232192118`](https://github.com/rbrito/lame/commit/ab5a540ff8ea8af7619365479f62799232192118) | All |
| x264 | `stable` at [`b35605ace3ddf7c1a5d67a2eb553f034aef41d55`](https://code.videolan.org/videolan/x264/-/commit/b35605ace3ddf7c1a5d67a2eb553f034aef41d55) | All |
| x265 | `3.6` at [`aa7f602f7592eddb9d87749be7466da005b556ee`](https://bitbucket.org/multicoreware/x265_git/commits/aa7f602f7592eddb9d87749be7466da005b556ee) | All |
| libvpx | `v1.14.1` at [`12f3a2ac603e8f10742105519e0cd03c3b8f71dd`](https://chromium.googlesource.com/webm/libvpx/+/12f3a2ac603e8f10742105519e0cd03c3b8f71dd) | All |
| libaom | `v3.9.1` at [`8ad484f8a18ed1853c094e7d3a4e023b2a92df28`](https://aomedia.googlesource.com/aom/+/8ad484f8a18ed1853c094e7d3a4e023b2a92df28) | All |
| SVT-AV1 | `v4.3.0` at [`e3d63405f9ba8219913a7276c2c47d10e5d022fe`](https://gitlab.com/AOMediaCodec/SVT-AV1/-/commit/e3d63405f9ba8219913a7276c2c47d10e5d022fe) | All |
| vid.stab | `v1.1.1` at [`90c76aca2cb06c3ff6f7476a7cd6851b39436656`](https://github.com/georgmartius/vid.stab/commit/90c76aca2cb06c3ff6f7476a7cd6851b39436656) | All |
| libudfread | `1.2.0` at [`c3cd5cbb097924557ea4d9da1ff76a74620c51a8`](https://code.videolan.org/videolan/libudfread/-/commit/c3cd5cbb097924557ea4d9da1ff76a74620c51a8) | All |
| libbluray | `1.3.4` at [`bb5bc108ec695889855f06df338958004ff289ef`](https://code.videolan.org/videolan/libbluray/-/commit/bb5bc108ec695889855f06df338958004ff289ef) | All |
| zlib | [`1.3.1`](https://zlib.net/fossils/zlib-1.3.1.tar.gz) | All |
| libiconv | [`1.17`](https://ftp.gnu.org/pub/gnu/libiconv/libiconv-1.17.tar.gz) | macOS and Windows; Linux uses glibc iconv |
| Expat | [`2.6.2`](https://github.com/libexpat/libexpat/releases/download/R_2_6_2/expat-2.6.2.tar.gz) | macOS and Linux through fontconfig |
| libpng | [`1.6.43`](https://download.sourceforge.net/libpng/libpng-1.6.43.tar.gz) | All through FreeType |
| FriBidi | [`1.0.14`](https://github.com/fribidi/fribidi/releases/download/v1.0.14/fribidi-1.0.14.tar.xz) | All through libass |
| FreeType | [`2.13.2`](https://download-mirror.savannah.gnu.org/releases/freetype/freetype-2.13.2.tar.gz) | All |
| fontconfig | [`2.15.0`](https://www.freedesktop.org/software/fontconfig/release/fontconfig-2.15.0.tar.gz) | macOS and Linux |
| HarfBuzz | [`8.5.0`](https://github.com/harfbuzz/harfbuzz/releases/download/8.5.0/harfbuzz-8.5.0.tar.xz) | All |
| libass | [`0.17.1`](https://github.com/libass/libass/releases/download/0.17.1/libass-0.17.1.tar.xz) | All |
| Opus | [`1.5.2`](https://downloads.xiph.org/releases/opus/opus-1.5.2.tar.gz) | All |
| libogg | [`1.3.5`](https://downloads.xiph.org/releases/ogg/libogg-1.3.5.tar.gz) | All through Vorbis and Theora |
| libvorbis | [`1.3.7`](https://downloads.xiph.org/releases/vorbis/libvorbis-1.3.7.tar.gz) | All |
| libtheora | [`1.1.1`](https://downloads.xiph.org/releases/theora/libtheora-1.1.1.tar.bz2) | All |
| Snappy | [`1.2.1`](https://github.com/google/snappy/archive/refs/tags/1.2.1.tar.gz) | All |
| OpenJPEG | [`2.5.2`](https://github.com/uclouvain/openjpeg/archive/refs/tags/v2.5.2.tar.gz) | All |
| libwebp | [`1.4.0`](https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-1.4.0.tar.gz) | All |
| zimg | [`3.0.5`](https://github.com/sekrit-twc/zimg/archive/refs/tags/release-3.0.5.tar.gz) | All |
| Kvazaar | [`2.3.1`](https://github.com/ultravideo/kvazaar/archive/refs/tags/v2.3.1.tar.gz) | All |
| nv-codec-headers | `n12.1.14.0` at [`1889e62e2d35ff7aa9baca2bceb14f053785e6f1`](https://github.com/FFmpeg/nv-codec-headers/commit/1889e62e2d35ff7aa9baca2bceb14f053785e6f1) | Linux and Windows x86_64; headers only |
| AMF headers | [`1.5.3`](https://github.com/GPUOpen-LibrariesAndSDKs/AMF/releases/download/v1.5.3/AMF-headers-v1.5.3.tar.gz) | Windows x86_64; headers only |
| libvpl | [`2.17.0`](https://github.com/intel/libvpl/archive/refs/tags/v2.17.0.tar.gz) | Windows x86_64 |
| libva | [`2.20.0`](https://github.com/intel/libva/releases/download/2.20.0/libva-2.20.0.tar.bz2) | Linux; headers only, the library is loaded from the system at run time |
| Implib.so | `master` at [`a3e167cf978a5b8a38ec0f710d8c4331e8dcdd9a`](https://github.com/yugr/Implib.so/commit/a3e167cf978a5b8a38ec0f710d8c4331e8dcdd9a) | Linux; generated lazy-load stubs for libva |

### Archive SHA-256 checksums

```text
9a93b2b7dfdac77ceba5a558a580e74667dd6fede4585b91eefb60f03b72df23  zlib-1.3.1.tar.gz
8f74213b56238c85a50a5329f77e06198771e70dd9a739779f4c02f65d971313  libiconv-1.17.tar.gz
d4cf38d26e21a56654ffe4acd9cd5481164619626802328506a2869afab29ab3  expat-2.6.2.tar.gz
e804e465d4b109b5ad285a8fb71f0dd3f74f0068f91ce3cdfde618180c174925  libpng-1.6.43.tar.gz
76ae204a7027652ac3981b9fa5817c083ba23114340284c58e756b259cd2259a  fribidi-1.0.14.tar.xz
1ac27e16c134a7f2ccea177faba19801131116fd682efc1f5737037c5db224b5  freetype-2.13.2.tar.gz
f5f359d6332861bd497570848fcb42520964a9e83d5e3abe397b6b6db9bcaaf4  fontconfig-2.15.0.tar.gz
77e4f7f98f3d86bf8788b53e6832fb96279956e1c3961988ea3d4b7ca41ddc27  harfbuzz-8.5.0.tar.xz
f0da0bbfba476c16ae3e1cfd862256d30915911f7abaa1b16ce62ee653192784  libass-0.17.1.tar.xz
65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1  opus-1.5.2.tar.gz
0eb4b4b9420a0f51db142ba3f9c64b333f826532dc0f48c6410ae51f4799b664  libogg-1.3.5.tar.gz
0e982409a9c3fc82ee06e08205b1355e5c6aa4c36bca58146ef399621b0ce5ab  libvorbis-1.3.7.tar.gz
b6ae1ee2fa3d42ac489287d3ec34c5885730b1296f0801ae577a35193d3affbc  libtheora-1.1.1.tar.bz2
736aeb64d86566d2236ddffa2865ee5d7a82d26c9016b36218fcc27ea4f09f86  1.2.1.tar.gz
90e3896fed910c376aaf79cdd98bdfdaf98c6472efd8e1debf0a854938cbda6a  v2.5.2.tar.gz
61f873ec69e3be1b99535634340d5bde750b2e4447caa1db9f61be3fd49ab1e5  libwebp-1.4.0.tar.gz
a9a0226bf85e0d83c41a8ebe4e3e690e1348682f6a2a7838f1b8cbff1b799bcf  release-3.0.5.tar.gz
c5a1699d0bd50bc6bdba485b3438a5681a43d7b2c4fd6311a144740bfa59c9cc  v2.3.1.tar.gz
```

## Dependency build compatibility

There is no BurntToasters FFmpeg patch set. The build recipe does, however, make deterministic compatibility edits inside five temporary dependency work trees before compiling them. These edits do not alter the FFmpeg source:

- x265: CMake policy compatibility; AppleClang detection; NEON-only arm64 baseline instead of host-derived SVE/SVE2; a missing `<cstdint>` include; and corrected arm64 handling in the HDR10+ subproject.
- libaom: detection of the NASM 3 `-Ox` help option while retaining runtime CPU detection.
- Snappy: removed upstream `-Werror` so warnings from newer compilers do not abort compilation.
- zimg: added the missing standard `<exception>` include required by newer compilers.
- libvpl (Windows x86_64 only): limited its `wcscpy_s`/`wcscat_s` fallback macros to old MSVC, so that they do not break `<windows.h>` under MinGW GCC.

The following are build settings or generated static-link metadata, not source patches:

- OpenJPEG: disabled command-line codecs and built only the static library and pkg-config metadata.
- FreeType: explicitly used the isolated zlib and libpng while disabling optional bzip2 and Brotli integration.
- Windows static metadata: added the required static-library defines and C++ runtime dependencies to generated pkg-config files.

The exact machine-readable dependency transformations, or the resulting modified dependency source trees, and the scripts used to build and install the distributed executable must be available with its corresponding source. This requirement does not imply that FFmpeg itself was modified or that unrelated CI infrastructure must be published.

## Components built but not incorporated

XZ 5.6.2 and libxml2 2.12.7 were built in the isolated prefix but disabled in FFmpeg. libdrm 2.4.134 was built on Linux only to compile libva-drm and is not linked. Enca 1.19 was built on macOS and Linux but was not linked. Gettext was not built. CMake, NASM, pkg-config, Python, gperf, and 7-Zip were host tools and were not linked into the distributed programs.

## Corresponding-source availability

The GitHub-generated source archives for this tag contain the complete, unmodified FFmpeg 9.0.2 core source. The table above identifies the exact external source revisions incorporated into the binaries.

For a complete GPL corresponding-source distribution, keep the following publicly available for as long as the binaries are offered:

1. This exact FFmpeg source tag.
2. The exact linked dependency sources listed above.
3. The complete machine-readable dependency transformations or resulting modified dependency source trees used for compilation.
4. The scripts and instructions used to control compilation and installation.
5. The applicable license and copyright notices.

If items 2–5 are supplied as a release asset, a suitable name is `ffmpeg-9.0.2-corresponding-source.tar.xz`. Release notes and links to project homepages do not replace that material.
