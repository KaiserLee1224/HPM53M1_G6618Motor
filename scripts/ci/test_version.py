"""Run with python scripts/ci/test_version.py from the repository root."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import collect
import version
from gen_firmware_package import build_package
from gen_image_header import build_image
from verify_host_firmware import verify_package


class TestSingleOTA(unittest.TestCase):
    def test_package_and_corruption(self):
        active = build_image(bytes(64) + b"first", 0, 351)
        backup = build_image(bytes(64) + b"second", 1, 351)
        ota = build_package(active, backup)
        self.assertEqual(verify_package(ota, 351)["version"], 351)
        with self.assertRaises(ValueError):
            verify_package(ota, 350)
        with self.assertRaises(ValueError):
            verify_package(build_package(build_image(bytes(65), 0, 350), backup))
        for bad in (ota[:92], ota[:-1], ota + b"!", b"BAD!" + ota[4:]):
            with self.assertRaises(ValueError):
                verify_package(bad)
        for index in (44, 48, 96 + 64, len(ota) - 1):
            damaged = bytearray(ota)
            damaged[index] ^= 1
            with self.assertRaises(ValueError):
                verify_package(bytes(damaged))


class TestVersion(unittest.TestCase):
    def test_count_mapping(self):
        for image, expected in [(1, "0.0.1"), (99, "0.0.99"), (100, "0.1.0"),
                                (349, "0.3.49"), (350, "0.3.50"), (400, "0.4.0"),
                                (1000, "0.10.0")]:
            self.assertEqual(version.test_release(image), expected)
        for image in [0, -1]:
            with self.assertRaises(ValueError):
                version.test_release(image)

    @patch.object(collect, "version", return_value=("0.3.50", 350))
    def test_bundle_versions(self, _version):
        config = Path("config/G6618_cfg.yaml").read_bytes()
        for record in [b"AliceDynamic_G6618 v0.3.50\nFirmware OTA: fw350",
                       b"AliceDynamic_G6618 Host Portable v0.3.50\r\nFirmware OTA: fw350 g6618_firmware.ota"]:
            collect.verify_desktop_metadata(record, config)
            for wrong in [record.replace(b"0.3.50", b"0.3.49"), record.replace(b"fw350", b"fw349"),
                          record.replace(b"AliceDynamic_G6618", b"old_name")]:
                with self.assertRaises(ValueError):
                    collect.verify_desktop_metadata(wrong, config)

    def test_shallow(self):
        with patch.object(version, "git", return_value="true"):
            with self.assertRaises(ValueError):
                version.version()

    def test_two_builds_and_dependency_integrity(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in version.FILES:
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(Path(name).read_bytes())
            lock = root / "Gui/Cargo.lock"
            extra = b'\n[[package]]\nname = "external"\nversion = "0.3.49"\nsource = "registry+https://example.invalid"\n'
            lock.write_bytes(lock.read_bytes() + extra)
            version.stamp(root, 349)
            self.assertIn("0.3.49+349", (root / "Gui/app/pubspec.yaml").read_text(encoding="utf8"))
            version.stamp(root, 350)
            expected = {name: (root / name).read_bytes() for name in version.FILES}
            version.stamp(root, 350)
            self.assertEqual(expected, {n: (root / n).read_bytes() for n in version.FILES})
            self.assertIn(b'"0.3.50"', expected["App/Comm/terminal/Inc/app_terminal.h"])
            self.assertIn(b"0,3,50,350", expected["Gui/app/windows/runner/Runner.rc"])
            self.assertTrue(lock.read_bytes().endswith(extra))


if __name__ == "__main__":
    unittest.main()
