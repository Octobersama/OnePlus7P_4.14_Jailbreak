#!/usr/bin/env python3
"""Minimal Android boot.img unpacker (v0-v4 header)."""
import hashlib
import os
import struct
import sys


def unpack(boot_path: str, out_dir: str) -> str:
    os.makedirs(out_dir, exist_ok=True)
    data = open(boot_path, "rb").read()
    if data[:8] != b"ANDROID!":
        raise SystemExit(f"bad magic: {data[:8]!r}")

    # Probe v3+ first (common on Android 12+)
    kernel_size, ramdisk_size = struct.unpack_from("<II", data, 8)
    header_version = struct.unpack_from("<I", data, 40)[0]
    # In v3, os_version is at 16, header_size at 20; header_version at 40 still for v2
    # Distinguish: v3 has page_size fixed 4096 and header_size field at offset 20.
    hdr_size_candidate = struct.unpack_from("<I", data, 20)[0]
    page_size = struct.unpack_from("<I", data, 36)[0] if header_version < 3 else 4096

    print(f"header_version_field={header_version}")
    print(f"hdr_size_candidate={hdr_size_candidate}")
    print(f"page_size_field={page_size}")
    print(f"kernel_size={kernel_size} ramdisk_size={ramdisk_size}")

    if hdr_size_candidate in (4096, 1580, 1648, 1660) or header_version >= 3:
        header_size = hdr_size_candidate if hdr_size_candidate >= 1580 else 4096
        cmdline = data[40 : 40 + 1536].split(b"\0", 1)[0]
        print(f"using v3+ layout header_size={header_size}")
        print(f"cmdline={cmdline[:160]!r}")
        off = header_size
        kern = data[off : off + kernel_size]
    else:
        page_size = struct.unpack_from("<I", data, 36)[0]
        name = data[48:64].split(b"\0", 1)[0]
        cmdline = data[64:576].split(b"\0", 1)[0]
        print(f"using legacy layout page_size={page_size} name={name!r}")
        print(f"cmdline={cmdline[:160]!r}")
        off = page_size
        kern = data[off : off + kernel_size]

    kpath = os.path.join(out_dir, "kernel")
    open(kpath, "wb").write(kern)
    digest = hashlib.sha256(kern).hexdigest()
    print(f"wrote {kpath} len={len(kern)} sha256={digest}")
    print(f"kernel_sig={kern[:8]!r}")
    return kpath


if __name__ == "__main__":
    boot = sys.argv[1]
    out = sys.argv[2] if len(sys.argv) > 2 else "boot_unpacked"
    unpack(boot, out)
