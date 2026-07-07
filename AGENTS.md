# Workspace Rules - Static FFmpeg macOS Builder

These rules define guidelines for AI agents editing or executing code within this workspace.
Edits and additions are allowed to be as detailed or not as the AGENT deems necessary.

## Build and Workspace Isolation
- **Always Use Ramdisk**: Compiling dependencies must be done entirely within the `/Volumes/tempdisk` Ramdisk workspace. Never compile directly on the host SSD/filesystem.
- **Strict Environment Isolation**: When configuring/compiling dependencies, temporarily strip PATH/PKG_CONFIG_PATH/CFLAGS/LDFLAGS of standard Homebrew or MacPorts directories (like `/opt/homebrew` or `/usr/local`) to guarantee the builds link statically and do not leak dynamic symbols.
- **Copy Final Artifacts**: Always ensure compiled binaries (`ffmpeg`, `ffprobe`, `ffplay`) are copied from the Ramdisk back to `./bin/arm64` or `./bin/x86_64` before unmounting/ejecting.
- **Match the Build Shell Architecture**: `build_arm64.sh` must run from an arm64 shell. `build_x86_64.sh` must run from an x86_64 shell; on Apple Silicon, start Rosetta first with `arch -x86_64 /bin/zsh` and confirm `uname -m` prints `x86_64`.

## Dependency and Cache Management
- **Automated Caching**: All downloads (tarballs and git checkouts) must utilize the local `./src_cache` directory to avoid redundant network requests.
- **Dual Version Configurations**: When adding/modifying dependencies, support both the latest stable release (default) and the hardcoded fallback version (via `--use-hardcoded`).
