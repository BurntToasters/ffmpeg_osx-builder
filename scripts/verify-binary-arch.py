"""Check the container format and CPU of a native release binary."""
import struct
import sys


def machine(binary, platform):
    prefix = binary.read(64)
    if platform == "macos" and prefix.startswith(b"\xcf\xfa\xed\xfe"):
        cpu = struct.unpack_from("<I", prefix, 4)[0]
        return {0x01000007: "x64", 0x0100000C: "arm64"}.get(cpu)
    if platform == "linux" and prefix.startswith(b"\x7fELF\x02\x01"):
        cpu = struct.unpack_from("<H", prefix, 18)[0]
        return {62: "x64", 183: "arm64"}.get(cpu)
    if platform == "win" and prefix.startswith(b"MZ"):
        binary.seek(struct.unpack_from("<I", prefix, 60)[0])
        header = binary.read(6)
        if header.startswith(b"PE\0\0"):
            cpu = struct.unpack_from("<H", header, 4)[0]
            return {0x8664: "x64", 0xAA64: "arm64"}.get(cpu)
    return None


def main():
    platform, arch, *paths = sys.argv[1:]
    if not paths or arch not in ("arm64", "x64"):
        raise SystemExit("expected platform, architecture and binary path(s)")
    for path in paths:
        with open(path, "rb") as binary:
            actual = machine(binary, platform)
        if actual != arch:
            raise SystemExit(f"{path}: expected {platform}/{arch}, found {actual or 'unknown format'}")


if __name__ == "__main__":
    main()
