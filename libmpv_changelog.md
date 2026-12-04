# libmpv changelog

## libmpv-9.0.2 — 2026-12-03

### Release notes

Initial six-target libmpv playback release, built from mpv **0.42.0** and FFmpeg **9.0.2**, with libplacebo **7.387.0**. The release number follows the builder's FFmpeg version.

Shared libraries and public C headers are provided for macOS, Linux, and Windows on arm64 and x64. Windows archives also include the import library. Each archive includes upstream copyright notices, `COPYING.LGPLv2.1`, `DISTRIBUTION.md`, and target-specific `THIRD-PARTY-NOTICES.txt`.

The playback recipe selects mpv's LGPL mode with `-Dgpl=false` and builds FFmpeg without `--enable-gpl`, `--enable-nonfree`, or `--enable-version3`. mpv and FFmpeg are used under their LGPL-2.1-or-later licensing conditions. Included dependencies retain their respective licenses and notices. The exact compiled configuration and linked dependencies determine the applicable terms. [mpv copyright and licensing](https://github.com/mpv-player/mpv/blob/v0.42.0/Copyright) · [FFmpeg licensing](https://ffmpeg.org/legal.html)

This software uses libraries from the FFmpeg project and code from the mpv project. Copyright remains with their respective authors. This software is distributed without warranty, including warranties of merchantability or fitness for a particular purpose, to the extent permitted by applicable law.

The exact builder revision is `6cbd6cf7ced3ec97054b7d789796c2ad5b24461e`. It contains the vendored FFmpeg source, platform recipes, configure options, dependency checksums, Git source locks, and local patches. The macOS recipe applies `libmpv/mpv-no-vulkan.patch` to the Swift view for the OpenGL configuration. See the source references below for mpv, libplacebo, and their dependency inputs. [Build source and recipes](https://github.com/BurntToasters/ffmpeg_osx-builder/tree/6cbd6cf7ced3ec97054b7d789796c2ad5b24461e) · [Recipe source archive](https://github.com/BurntToasters/ffmpeg_osx-builder/archive/6cbd6cf7ced3ec97054b7d789796c2ad5b24461e.tar.gz)

All six library archives passed their target smoke tests, including library loading and the expected mpv and FFmpeg runtime versions. `libmpv-report.json` records the source commit and SHA-256 of each archive. Its SHA-256 is `3693b669ea5a9d8604a6aba4c895f4ab060b007249082fac9011de0648cb1cb4`. Keep that file unchanged when uploading or mirroring this release.

| Target | Archive | SHA-256 |
| --- | --- | --- |
| macos-arm64 | `libmpv_macOS_arm64.7z` | `4b4c5e1c5361f61ee05571a13973fdbc903337dd70ef8d732976e941b85684f3` |
| macos-x64 | `libmpv_macOS_x64.7z` | `9ac7fbba79e9fbfdf7bbc4a8f16b32197e042b6c4292ccfd409fea68bf97c737` |
| linux-arm64 | `libmpv_linux_arm64.7z` | `70d56cfabcf03e7d5693233bfc2cf2287b3d640a128cfcef8043e4ded1ada5f2` |
| linux-x64 | `libmpv_linux_x64.7z` | `260d1b3826ff1c5847f11234b6529fb394e319ff3ee9287725f21c88c00464b9` |
| win-arm64 | `libmpv_win_arm64.7z` | `99acea92971e56b89dde6dc3aa10af76bc7166402c2fc195e2f9cc36b55f2a04` |
| win-x64 | `libmpv_win_x64.7z` | `57a85c97af7f8b0ffe6609b3a6bf33710b673892911a762a77e86bf54dae23a5` |

### Source references

The following inputs were extracted from the packaged third-party notices and apply according to target. Full source URLs and tarball digests are retained in each archive's notices. Git submodules and Windows runtime package versions are recorded there as well.

| Component | Exact source input | Targets |
| --- | --- | --- |
| MSYS2/mingw-w64-clang-aarch64-compiler-rt | pacman mingw-w64-clang-aarch64-compiler-rt 22.1.8-3 | win-arm64 |
| MSYS2/mingw-w64-clang-aarch64-crt | pacman mingw-w64-clang-aarch64-crt 14.0.0.r426.g4564ee4b5-1 | win-arm64 |
| MSYS2/mingw-w64-clang-aarch64-headers | pacman mingw-w64-clang-aarch64-headers 14.0.0.r426.g4564ee4b5-1 | win-arm64 |
| MSYS2/mingw-w64-clang-aarch64-libcxx | pacman mingw-w64-clang-aarch64-libc++ 22.1.8-1 | win-arm64 |
| MSYS2/mingw-w64-clang-aarch64-libunwind | pacman mingw-w64-clang-aarch64-libunwind 22.1.8-1 | win-arm64 |
| MSYS2/mingw-w64-clang-aarch64-winpthreads | pacman mingw-w64-clang-aarch64-winpthreads 14.0.0.r426.g4564ee4b5-1 | win-arm64 |
| MSYS2/mingw-w64-x86_64-crt | pacman mingw-w64-x86_64-crt 14.0.0.r426.g4564ee4b5-1 | win-x64 |
| MSYS2/mingw-w64-x86_64-gcc | pacman mingw-w64-x86_64-gcc 16.2.0-4 | win-x64 |
| MSYS2/mingw-w64-x86_64-headers | pacman mingw-w64-x86_64-headers 14.0.0.r426.g4564ee4b5-1 | win-x64 |
| MSYS2/mingw-w64-x86_64-winpthreads | pacman mingw-w64-x86_64-winpthreads 14.0.0.r426.g4564ee4b5-1 | win-x64 |
| expat | https://github.com/libexpat/libexpat/releases/download/R_2_11_0/expat-2.11.0.tar.gz (SHA-256 b3e3fcbb629e4d357a9cc0af5b146b85959bcf1cefe87e529d2c0a9234be737f) | linux-arm64, linux-x64 |
| ffmpeg | vendored ffmpeg_src, release marker 9.0.2 | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| fontconfig | https://www.freedesktop.org/software/fontconfig/release/fontconfig-2.15.0.tar.gz (SHA-256 f5f359d6332861bd497570848fcb42520964a9e83d5e3abe397b6b6db9bcaaf4) | linux-arm64, linux-x64 |
| freetype | https://downloads.sourceforge.net/project/freetype/freetype2/2.15.0/freetype-2.15.0.tar.xz (SHA-256 93cd47eb719c325107f2d3cf087d06299e944c3b48a40b55537302304dea1dd5) | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| fribidi | https://github.com/fribidi/fribidi/releases/download/v1.0.18/fribidi-1.0.18.tar.xz (SHA-256 1de5e8073d035388b71d0b2d452b1da1f8caeea8a7702997b401fe1b6250727f) | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| harfbuzz | https://github.com/harfbuzz/harfbuzz/releases/download/15.2.0/harfbuzz-15.2.0.tar.xz (SHA-256 e2ec49090744383cdbe7df808c1cedaafba06a97be8dc4211fe546ba585f12cb) | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| libass | https://github.com/libass/libass/releases/download/0.17.5/libass-0.17.5.tar.xz (SHA-256 2dca25c0e0c837ddf00b52011b3f82cac1e4ddd3ad018227806b0c2288864acc) | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| libiconv | https://ftp.gnu.org/pub/gnu/libiconv/libiconv-1.17.tar.gz (SHA-256 8f74213b56238c85a50a5329f77e06198771e70dd9a739779f4c02f65d971313) | macos-arm64, macos-x64, win-arm64, win-x64 |
| libplacebo | https://github.com/haasn/libplacebo.git @ 275f7dea27924cdd34ab2e6c20e448b6bc4fab65 | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| libplacebo/3rdparty/Vulkan-Headers | https://github.com/KhronosGroup/Vulkan-Headers @ 74d8a6cb930c68ef617b202c3ff3c59d919e086b | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| libplacebo/3rdparty/fast_float | https://github.com/fastfloat/fast_float.git @ 97b54ca9e75f5303507699d27c6b4f4efe4641a1 | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| libplacebo/3rdparty/glad | https://github.com/Dav1dde/glad @ 73db193f853e2ee079bf3ca8a64aa2eaf6459043 | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| libplacebo/3rdparty/jinja | https://github.com/pallets/jinja @ 15206881c006c79667fe5154fe80c01c65410679 | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| libplacebo/3rdparty/markupsafe | https://github.com/pallets/markupsafe @ 297fc8e356e6836a62087949245d09a28e9f1b13 | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| libpng | https://downloads.sourceforge.net/project/libpng/libpng16/1.6.59/libpng-1.6.59.tar.xz (SHA-256 d80dd2a38a37f803cb9b6ac7b14bd6e74ddc3b654780a8380bdf93523fdb4389) | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| mpv | https://github.com/mpv-player/mpv.git @ b0841e8c4d156b8403dc1876c4cbd9011eb583f3 | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |
| zlib | https://zlib.net/fossils/zlib-1.4.tar.gz (SHA-256 02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584) | linux-arm64, linux-x64, macos-arm64, macos-x64, win-arm64, win-x64 |

### Publisher source-delivery check

The published release was checked on 2026-12-03. It contained six binary archives and `libmpv-report.json`. A complete corresponding-source bundle for all incorporated components has not been verified as available from that release.

Before describing this release as license-compliant, verify and provide the complete corresponding source for the distributed libraries, including incorporated LGPL dependencies, required dependency submodules, local modifications, and scripts needed to compile and install them. The builder archive contains FFmpeg and recipes, while the dependency references above identify additional source inputs that must be accounted for. Upstream links and a checksum report alone do not establish that this delivery obligation has been fulfilled. A source bundle hosted alongside the binaries gives recipients a durable download.

Preserve the per-target notice files and applicable license texts in redistribution. Downstream applications also need to meet the terms applicable to their linking and distribution method, including the LGPL's library replacement or relinking provisions where applicable. This changelog records the build and source-delivery status and does not certify downstream application compliance. [LGPL 2.1 license](https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html) · [FFmpeg compliance guidance](https://ffmpeg.org/legal.html)

For source verification, extract a binary archive and compare it with the exact builder source using the existing verifier.

```sh
python3 scripts/source-provenance.py verify /path/to/extracted-archive /path/to/builder-source
```

That check covers recorded source identity and packaged hashes. Separately verify the availability and completeness of dependency sources and any required relinking materials.
