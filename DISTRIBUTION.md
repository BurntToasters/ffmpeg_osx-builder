# Binary distribution notes

Check the product, target and dependency profile in `THIRD-PARTY-NOTICES.txt`. Keep that file and all accompanying license and copyright files with the software. The software is provided without warranty to the extent permitted by the applicable licenses.

## FFmpeg command-line tools

The `ffmpeg` and `ffprobe` recipes enable GPL components with `--enable-gpl`. They omit `--enable-nonfree` and `--enable-version3`. FFmpeg licenses this configuration under GPL version 2 or later. See `COPYING.GPLv2` and [FFmpeg's license notes](https://github.com/FFmpeg/FFmpeg/blob/n9.1/LICENSE.md).

These programs use [LAME](https://lame.sourceforge.io/) for MP3 encoding. The CLI uses [FreeType's GPL option](https://freetype.org/license.html). The collected notices reproduce both upstream FreeType license choices and the separate terms for individual files.

### Default FFmpeg 9.1 build inputs

This table summarizes the main terms for the default recipes. Some packages contain files under other terms. See each archive's notices for the source URLs, revisions, license texts, copyright holders, disclaimers and patent documents. The `--use-hardcoded` profile uses older pins.

| Input | Default version or revision | Principal terms | Targets |
|---|---|---|---|
| FFmpeg | 9.1 | GPL-2.0-or-later configuration | All |
| x264, x265, vid.stab | `b35605a`, 3.6, 1.1.1 | GPL-2.0-or-later | All |
| FreeType | 2.15.0 | GPL-2.0-or-later option | All |
| LAME (libmp3lame) | `ab5a540` | LGPL-2.0-or-later | All |
| libbluray, libudfread, FriBidi | 1.3.4, 1.2.0, 1.0.18 | LGPL-2.1-or-later | All |
| GNU libiconv | 1.17 | LGPL-2.1-or-later for the library | macOS, Windows |
| libaom | 3.15.3 | BSD-2-Clause and AOM patent license | All |
| SVT-AV1 | 4.3.0 | BSD-3-Clause-Clear, BSD-2-Clause and AOM patent license | All |
| libvpx, libwebp | 1.17.0, 1.6.0 | BSD-3-Clause and separate patent grants | All |
| Opus, libogg, libvorbis, libtheora | 1.6.1, 1.3.5, 1.3.7, 1.2.0 | BSD-3-Clause, see also Opus and Theora patent notices | All |
| Kvazaar, Snappy | 2.3.1, 1.2.1 | BSD-3-Clause | All |
| OpenJPEG | 2.5.4 | BSD-2-Clause | All |
| zimg | 3.0.5 | WTFPL v2 | All |
| zlib, libpng | 1.4, 1.6.59 | Zlib, PNG Reference Library License v2 | All |
| HarfBuzz, libass | 15.2.0, 0.17.5 | Old MIT, ISC | All |
| fontconfig | 2.15.0 | MIT-style with publicity restrictions | macOS, Linux |
| Expat | 2.11.0 | MIT | Built on all targets for the dependency prefix |
| nv-codec-headers | n12.1.14.0 | MIT-style header licenses | Linux, Windows x64 |
| AMF headers, Intel libvpl | 1.5.3, 2.17.0 | MIT, see also AMD's standards notice | Windows x64 |
| libva, Implib.so | 2.20.0, `a3e167c` | MIT-style headers and generated loader stubs | Linux |
| libdrm | 2.4.134 | File-specific permissive terms | Linux, used to build libva-drm |
| XZ (liblzma), libxml2 | 5.6.2, 2.12.7 | 0BSD for liblzma, MIT-style for libxml2 | Dependency prefix on all targets |
| Enca | 1.19 | GPL-2.0-only | Dependency prefix on macOS and Linux |

The prefix contains build inputs beyond the code linked into the programs. Linux loads the system's libva libraries at runtime. GPU drivers are supplied separately. Preserve patent documents, including the Alliance for Open Media Patent License, when redistributing covered implementations. Copyright licenses alone do not establish clearance for every codec, use or jurisdiction. Observe restrictions on endorsement and advertising.

## Separate libmpv playback library

The libmpv build uses a separate FFmpeg configuration and sets `-Dgpl=false` for mpv. Review the archive's `Copyright` from mpv and `COPYING.LGPLv2.1` for the conditions that apply to the actual combination. The CLI table above does not describe this product. Check mpv, libplacebo, its selected submodules, the text rendering libraries and the platform runtimes in the archive notices. Linux playback uses the system OpenSSL runtime (`libssl.so.3` and `libcrypto.so.3` on Ubuntu 24.04).

The playback library uses the FreeType License option. This software is based in part on the work of the [FreeType Team](https://freetype.org/). See the included FreeType notices for the specific revision and copyright years.

## Corresponding source and redistribution

For online releases, provide equivalent access to the complete corresponding source from the same download location as the binaries. Include the exact FFmpeg and incorporated dependency sources, required submodules, interface definitions, local modifications and scripts for compilation and installation. Preserve upstream notices and identify changed files and dates. Keep the license terms, disclaimers and required patent notices intact. Check the applicable exceptions for toolchain and operating system components.

For LGPL libraries, preserve the applicable notices and recipients' ability to modify and relink or replace the library. Supply any necessary source, object files and instructions for the chosen distribution method. Allow reverse engineering for debugging those modifications. See [GPL v2 §§1–3](https://www.gnu.org/licenses/old-licenses/gpl-2.0.html) and [LGPL v2.1 §§1–6](https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html).

## Verifying an archive

Each linked dependency retains its own notices and terms. Identify the source for a particular build using its builder revision, dependency profile and platform. The builder repository includes the FFmpeg source in `ffmpeg_src/`, dependency versions in `scripts/lib/versions.sh`, checksums in `source-checksums.sha256`, Git revisions in `source-git-locks.txt`, and build transformations in `scripts/lib/deps.sh`, `scripts/lib/patches/` and `libmpv/`.

Both products include `THIRD-PARTY-NOTICES.txt`. The native build collects upstream notice files as it prepares locked sources, records selected Git submodules, and binds the result to the packaged binaries and public headers by SHA-256. The document lists build inputs, including components used during compilation. A dependency cache can be reused when its notice digest and build fingerprint match. Older loose binaries need an original notice record or a new build before packaging.

The Windows build resolves its compiler builtins, C++ runtime, threading library, CRT and SDK inputs against the installed MSYS2 package database. It includes the files under each selected owner’s license directory, the package version and the digests of those inputs. A change to these inputs invalidates the cached dependency prefix. Confirm corresponding-source delivery and file-specific attribution for the distributed configuration.

This software is based in part on the work of the Independent JPEG Group. The generated notices include the IJG terms from FFmpeg’s source headers. When modifying the three IJG files named in FFmpeg’s LICENSE.md, provide `ffmpeg_src/IJG-CHANGES.txt` describing the edits and listing each changed relative path and its SHA-256.

To compare an extracted archive with a candidate source checkout or unpacked source distribution, run `python3 scripts/source-provenance.py verify EXTRACTED_ARCHIVE CANDIDATE_SOURCE` from a trusted builder checkout. The recorded profile, recipe and backport hashes, and preconfigure FFmpeg file count and content digest identify the inputs even on builders without Git. The FFmpeg digest excludes Git and Finder metadata, timestamps and filesystem modes. The check validates packaged bytes and source identity. Toolchain reproduction and availability of the locked dependency sources need separate checks.

[Builder repository](https://github.com/BurntToasters/ffmpeg_osx-builder) · [Historical FFmpeg 9.0.2 source and recipes](https://github.com/BurntToasters/ffmpeg_osx-builder/blob/d185681ac01d263c3037904cbcf5cb9b5c2883a7/SOURCE_RELEASE_NOTES_9.0.2.md)
