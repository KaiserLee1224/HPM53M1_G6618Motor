"""Check the host updater package against one complete make artifacts export."""
import argparse
import hashlib
import json
from pathlib import Path

from gen_firmware_package import build_package
from gen_image_header import verify_image


def verify_export(root: Path, expected: int | None = None) -> dict:
    manifest = json.loads((root / "ota/manifest.json").read_text(encoding="utf-8"))
    version = manifest["version"]
    if manifest["format"] != 1 or (expected is not None and version != expected):
        raise ValueError(f"unexpected firmware manifest: v{version}, expected {expected}")
    images = []
    for slot, name in enumerate(("active", "backup")):
        path = root / f"slot_{name}.bin"
        data = path.read_bytes()
        info = verify_image(data, expected_slot=slot)
        entry = manifest["slots"][name]
        if (entry["version"] != version or info["version"] != version
                or entry["image_size"] != info["image_size"]
                or any(int(entry[k], 0) != info[k] for k in ("image_crc32", "load_addr", "entry"))
                or (root / "ota" / path.name).read_bytes() != data):
            raise ValueError(f"manifest or slot copy differs: {path.name}")
        images.append(data)
    ota = (root / "g6618_firmware.ota").read_bytes()
    if build_package(*images) != ota:
        raise ValueError("OTA differs from verified slot images; run make artifacts ota-package")
    return {"version": version, "sha256": hashlib.sha256(ota).hexdigest(), "bytes": len(ota)}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--version", type=int)
    args = parser.parse_args()
    print(json.dumps(verify_export(args.root, args.version)))
