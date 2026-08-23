# macOS Static FFmpeg Builder

This repository contains automated, production-grade Zsh scripts to compile **fully static** FFmpeg binaries (`ffmpeg`, `ffprobe`, and `ffplay`) for macOS. The scripts run on a Ramdisk workspace to optimize compilation speeds and prevent SSD wear.

## Prerequisites

1. **Xcode Command Line Tools**: Make sure you have Xcode Command Line Tools installed:
   ```bash
   xcode-select --install
   ```
2. **Local FFmpeg Clone**: You must clone the FFmpeg repository into `./ffmpeg_src` in this directory:
   ```bash
   git clone https://github.com/FFmpeg/FFmpeg.git ffmpeg_src
   ```

---

## Usage

Depending on your Mac's CPU architecture, run the corresponding build script:

### 🍏 Apple Silicon (M1/M2/M3)
By default, the script downloads and compiles the **latest stable releases** of all dependencies:
```bash
./build_arm64.sh
```

To build using the **original hardcoded versions** from the instructions:
```bash
./build_arm64.sh --use-hardcoded
```

### 💻 Intel Macs
By default, the script downloads and compiles the **latest stable releases** of all dependencies:
```bash
./build_x86_64.sh
```

To build using the **original hardcoded versions** from the instructions:
```bash
./build_x86_64.sh --use-hardcoded
```

### 🧩 Intel Build on Apple Silicon
On Apple Silicon, run the Intel build from a Rosetta-translated shell. Starting
`build_x86_64.sh` from a normal arm64 shell will compile dependencies as arm64
and fail partway through the build.

```bash
softwareupdate --install-rosetta --agree-to-license
arch -x86_64 /bin/zsh
cd /path/to/ffmpeg_osx-builder
uname -m # should print x86_64
./build_x86_64.sh
```

### 🧹 Cleaning/Resetting the Repository
To remove the downloaded source cache (`./src_cache`), the compiled binaries directory (`./bin`), and unmount/eject the build Ramdisk, run:
```bash
./reset.sh
```

---

## How It Works

1. **Ramdisk Workspace Creation**: Automatically creates and mounts an HFS+ Ramdisk (35.8 GB for ARM64, 33.9 GB for Intel) at `/Volumes/tempdisk` to compile dependencies in-memory.
2. **Source Download Caching**: Downloads and extracts tarballs/git repos to `./src_cache` so that subsequent compiles are instantaneous and don't download from the network again.
3. **Locked Source Integrity**: Verifies every source archive against `source-checksums.sha256`, rejects unsafe archive paths and links, and checks out git sources from `source-git-locks.txt` by immutable commit.
4. **Strict Path Isolation**: Temporarily unsets host paths (like Homebrew or MacPorts) to prevent compiler tools from dynamically linking against external libraries.
5. **Parallel Multi-core Compiles**: Automatically detects the host's CPU core counts and uses the optimum number of parallel threads (`make -j`).
6. **Artifact Preservation**: Automatically saves the final static binaries back to the host repository at `./bin/arm64` or `./bin/x86_64` before unmounting the Ramdisk.

When changing a source version, independently verify its upstream release, download it over HTTPS, and update the matching entry in `source-checksums.sha256` or `source-git-locks.txt` in the same commit. Builds fail closed when a source lock is missing or differs.

Run source-policy regression tests with:

```bash
python3 test-source-security.py
```

---

## Verification

To verify that your build is indeed statically compiled and has no external Homebrew dependencies, check the dynamic linker references:

```bash
# Apple Silicon
otool -L bin/arm64/ffmpeg

# Intel
otool -L bin/x86_64/ffmpeg
```

The output should show references only to standard macOS system libraries and frameworks (e.g. `libSystem.B.dylib`, `/System/Library/Frameworks/...`) and absolutely **no paths** referencing `/opt/homebrew` or `/usr/local/lib`.
