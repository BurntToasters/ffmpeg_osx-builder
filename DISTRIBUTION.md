# Binary distribution notes

This builder produces two products with different configurations.

- The FFmpeg command-line tools use GPL features and include the GNU General Public License version 2 in `COPYING.GPLv2`. FFmpeg licenses these builds under GPL version 2 or later.
- The libmpv playback build disables mpv's GPL-only components and uses a separate FFmpeg configuration. Its archive includes `Copyright` from the pinned mpv source and the GNU Lesser General Public License text in `COPYING.LGPLv2.1`. The upstream notice explains the licensing conditions for this configuration. Linux playback uses the system OpenSSL runtime. The local Ubuntu 24.04 build requires `libssl.so.3` and `libcrypto.so.3`, which receive updates through the distribution.

Each linked dependency retains its own notices and terms. Identify the source for a particular build using its builder revision, dependency profile and platform. The builder repository includes the FFmpeg source in `ffmpeg_src/`, dependency versions in `scripts/lib/versions.sh`, checksums in `source-checksums.sha256`, Git revisions in `source-git-locks.txt`, and build transformations in `scripts/lib/deps.sh`, `scripts/lib/patches/` and `libmpv/`.

Both products include `THIRD-PARTY-NOTICES.txt`. The native build collects upstream notice files as it prepares locked sources, records selected Git submodules, and binds the result to the packaged binaries and public headers by SHA-256. The document lists build inputs, including components used during compilation. A dependency cache can be reused when its notice digest and build fingerprint match. Older loose binaries need an original notice record or a new build before packaging.

The Windows build resolves its compiler builtins, C++ runtime, threading library, CRT and SDK inputs against the installed MSYS2 package database. It includes the files under each selected owner’s license directory, the package version and the digests of those inputs. A change to these inputs invalidates the cached dependency prefix. Confirm corresponding-source delivery and file-specific attribution for the distributed configuration.

This software is based in part on the work of the Independent JPEG Group. The generated notices include the IJG terms from FFmpeg’s source headers. When modifying the three IJG files named in FFmpeg’s LICENSE.md, provide `ffmpeg_src/IJG-CHANGES.txt` describing the edits and listing each changed relative path and its SHA-256.

To compare an extracted archive with a candidate source checkout or unpacked source distribution, run `python3 scripts/source-provenance.py verify EXTRACTED_ARCHIVE CANDIDATE_SOURCE` from a trusted builder checkout. The recorded profile, recipe and backport hashes, and preconfigure FFmpeg file count and content digest identify the inputs even on builders without Git. The FFmpeg digest excludes Git and Finder metadata, timestamps and filesystem modes. The check validates packaged bytes and source identity. Toolchain reproduction and availability of the locked dependency sources need separate checks.

The original FFmpeg 9.0.2 release notes identify the recipes used to produce those six historical binaries. Subsequent builds may use different library versions. Distributors should supply the corresponding source and notices for the binaries they actually provide.

[Builder repository](https://github.com/BurntToasters/ffmpeg_osx-builder) · [Historical FFmpeg 9.0.2 source and recipes](https://github.com/BurntToasters/ffmpeg_osx-builder/blob/d185681ac01d263c3037904cbcf5cb9b5c2883a7/SOURCE_RELEASE_NOTES_9.0.2.md)
