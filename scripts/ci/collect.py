"""Cross-check the three GitHub artifacts before assembling any draft assets."""
import hashlib
import json
import shutil
import sys
import tarfile
import zipfile
from pathlib import Path

from version import git, version

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from verify_host_firmware import verify_export


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def verify_desktop_metadata(manifest, config):
    release, image = version()
    header = manifest.decode("utf-8-sig").splitlines()
    if not header[0].endswith(f" v{release}") or f"fw{image}" not in header[1].split():
        raise ValueError("Desktop VERSION.txt differs from the OTA build")
    if config.replace(b"\r\n", b"\n") != Path("config/G6618_cfg.yaml").read_bytes().replace(b"\r\n", b"\n"):
        raise ValueError("Desktop defaults mismatch")


def validate_windows(path, ota):
    with zipfile.ZipFile(path) as bundle:
        bad = bundle.testzip()
        if bad:
            raise ValueError(f"Bad ZIP entry: {bad}")
        for name in ["g6618_gui.exe", "gui_frb.dll", "flutter_windows.dll", "data/app.so",
                     "msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"]:
            if bundle.getinfo(name).file_size == 0:
                raise ValueError(f"Empty file: {name}")
        if bundle.read("firmware/g6618_firmware.ota") != ota:
            raise ValueError("Windows OTA mismatch")
        verify_desktop_metadata(bundle.read("VERSION.txt"), bundle.read("config/G6618_cfg.yaml"))


def validate_linux(path, ota):
    name = path.name.removesuffix(".tar.gz")
    with tarfile.open(path, "r:gz") as bundle:
        for entry in ["Alice_Dynamic", "g6618_gui", "lib/libgui_frb.so", "lib/libflutter_linux_gtk.so", "lib/libapp.so"]:
            item = bundle.getmember(f"{name}/{entry}")
            if not item.size or ("/" not in entry and not item.mode & 0o111):
                raise ValueError(f"Empty or not executable: {entry}")
        if bundle.extractfile(f"{name}/firmware/g6618_firmware.ota").read() != ota:
            raise ValueError("Linux OTA mismatch")
        verify_desktop_metadata(bundle.extractfile(f"{name}/VERSION.txt").read(),
                                bundle.extractfile(f"{name}/config/G6618_cfg.yaml").read())


def main():
    release, image = version()
    source = git("rev-parse", "HEAD")
    root = Path("build/incoming")
    fw = root / "firmware"
    checked = verify_export(fw, image)
    prefix = f"v{release}_fw{image}"
    host = f"Alice_Dynamic_{prefix}"
    device = f"G6618_{prefix}"
    ota = (fw / "g6618_firmware.ota").read_bytes()
    windows = root / "Windows" / f"{host}_Windows_x64.zip"
    linux = root / "Linux" / f"{host}_Linux_x64.tar.gz"
    validate_windows(windows, ota)
    validate_linux(linux, ota)
    print("Independent OTA == Windows OTA == Linux OTA", checked)

    output = Path("build/assets")
    output.mkdir()
    for archive in [windows, linux]:
        shutil.copyfile(archive, output / archive.name)
    (output / f"{device}.ota").write_bytes(ota)
    with zipfile.ZipFile(output / f"{device}_Firmware.zip", "x", zipfile.ZIP_DEFLATED) as bundle:
        for stem in ["HPM53M1_G6618Motor", "bootloader", "slot_active", "slot_backup"]:
            for ext in ["elf", "bin"]:
                item = f"{stem}.{ext}"
                if (fw / item).stat().st_size == 0:
                    raise ValueError(item)
                bundle.write(fw / item, item)
        for item in ["g6618_firmware.ota", "FLASHING.txt", "ota/manifest.json",
                     "ota/bootloader.bin", "ota/slot_active.bin", "ota/slot_backup.bin"]:
            bundle.write(fw / item, item)
        for doc in ["can-protocol_v0.1.1.md", "protection-minimal.md"]:
            bundle.write(Path("docs") / doc, f"docs/{doc}")
        bundle.writestr("BUILD.json", json.dumps(dict(software=release, source=source, ota=checked), indent=2))
    lines = "".join(f"{digest(p)}  {p.name}\n" for p in sorted(output.iterdir()))
    (output / "SHA256SUMS.txt").write_text(lines, encoding="ascii")
    print(lines)
    template = Path("scripts/ci/notes.md").read_text(encoding="utf-8")
    Path("build/notes.md").write_text(template.format(release=release, image=image, source=source), encoding="utf-8")


if __name__ == "__main__":
    main()
