#!/usr/bin/env python3
"""Build one G6618 rolling-update artifact from the two linked slot images.

The user-facing update file is a single ``.ota`` package.  It contains both
slot payloads (the MCU still needs slot-specific link addresses), but the
host selects the payload matching the DFU target slot automatically.

Package layout (little endian):
  0x00  4s  magic = b"GOTA"
  0x04  H   format = 1
  0x06  H   entry_count = 2
  0x08  I   package_version = max(slot versions)
  0x0C  I   header_size = 96
  0x10  I   total_size
  0x14  I   reserved
  0x18  Q   reserved
  0x20  entry[2] x 32 bytes
  0x60  payloads (each 16-byte aligned)

entry:
  0  u8  slot (0=A, 1=B)
  1  u8  flags (bit0 = valid)
  2  u16 reserved
  4  u32 version
  8  u32 image_size (full slot .bin including 64B header)
 12  u32 image_crc32 (full slot .bin)
 16  u32 data_offset
 20  u32 reserved[3]
"""
from __future__ import annotations

import argparse
import struct
import zlib
from pathlib import Path

MAGIC = b"GOTA"
FORMAT = 1
HEADER_SIZE = 96
ENTRY_SIZE = 32
ALIGN = 16


def crc32(data: bytes) -> int:
    return zlib.crc32(data) & 0xFFFFFFFF


def image_version(data: bytes) -> int:
    if len(data) < 64:
        raise ValueError("slot image smaller than 64-byte header")
    return struct.unpack_from("<I", data, 12)[0]


def build_package(active: bytes, backup: bytes) -> bytes:
    if len(active) < 64 or len(backup) < 64:
        raise ValueError("slot image has no 64-byte header")
    if active[10:12] != struct.pack("<H", 0) or backup[10:12] != struct.pack("<H", 1):
        raise ValueError("slot image headers must be A and B respectively")

    entries = [(0, active), (1, backup)]
    version = max(image_version(active), image_version(backup))
    offset = HEADER_SIZE
    blobs: list[bytes] = []
    packed_entries: list[bytes] = []
    for slot, data in entries:
        offset = (offset + ALIGN - 1) // ALIGN * ALIGN
        flags = 1
        packed = struct.pack(
            "<BBHIIIIIII",
            slot,
            flags,
            0,
            image_version(data),
            len(data),
            crc32(data),
            offset,
            0,
            0,
            0,
        )
        if len(packed) != ENTRY_SIZE:
            raise AssertionError(len(packed))
        packed_entries.append(packed)
        blobs.append((offset, data))
        offset += len(data)

    total_size = offset
    header = bytearray(HEADER_SIZE)
    struct.pack_into("<4sHHIIIIQ", header, 0, MAGIC, FORMAT, 2, version, HEADER_SIZE, total_size, 0, 0)
    for i, entry in enumerate(packed_entries):
        header[0x20 + i * ENTRY_SIZE : 0x20 + (i + 1) * ENTRY_SIZE] = entry
    out = bytearray(header)
    for start, data in blobs:
        out.extend(b"\x00" * (start - len(out)))
        out.extend(data)
    return bytes(out)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--active", required=True)
    ap.add_argument("--backup", required=True)
    ap.add_argument("--output", required=True)
    args = ap.parse_args()
    active = Path(args.active).read_bytes()
    backup = Path(args.backup).read_bytes()
    data = build_package(active, backup)
    out = Path(args.output)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(data)
    print(f"firmware package: {out} ({len(data)} bytes, version {struct.unpack_from('<I', data, 8)[0]})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
