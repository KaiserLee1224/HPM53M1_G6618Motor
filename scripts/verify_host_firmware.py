"""Check the host updater package directly, without a sidecar manifest or loose images."""
import argparse
import hashlib
import json
import struct
from pathlib import Path

from gen_firmware_package import ENTRY_SIZE, HEADER_SIZE, build_package
from gen_image_header import verify_image


def verify_package(ota: bytes, expected: int | None = None) -> dict:
    """Reconstruct the canonical GOTA after checking each embedded image."""
    if len(ota) < HEADER_SIZE:
        raise ValueError("truncated OTA header")
    version = struct.unpack_from("<I", ota, 8)[0]
    if expected is not None and version != expected:
        raise ValueError(f"unexpected firmware: fw{version}, expected fw{expected}")
    images = []
    for slot in range(2):
        entry = 0x20 + slot * ENTRY_SIZE
        size, _, offset = struct.unpack_from("<III", ota, entry + 8)
        if offset < HEADER_SIZE or offset + size > len(ota):
            raise ValueError(f"invalid OTA bounds for slot {slot}")
        data = ota[offset:offset + size]
        info = verify_image(data, expected_slot=slot)
        if info["version"] != version:
            raise ValueError(f"unexpected version in slot {slot}")
        images.append(data)
    # Checks magic, format, count, offsets, full-image CRCs, padding and total size.
    if build_package(*images) != ota:
        raise ValueError("OTA differs from canonical package")
    return {"version": version, "sha256": hashlib.sha256(ota).hexdigest(), "bytes": len(ota)}


def verify_export(root: Path, expected: int | None = None) -> dict:
    path = root / "g6618_firmware.ota" if root.is_dir() else root
    return verify_package(path.read_bytes(), expected)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--version", type=int)
    args = parser.parse_args()
    print(json.dumps(verify_export(args.root, args.version)))
