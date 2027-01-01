"""Refuse shallow image versions or mismatched desktop / terminal versions."""
import re
import subprocess
import tomllib
from pathlib import Path


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def version():
    if git("rev-parse", "--is-shallow-repository") != "false":
        raise ValueError("Full history is required for IMAGE_VERSION")
    gui = Path("Gui")
    semver = tomllib.loads((gui / "Cargo.toml").read_text())["workspace"]["package"]["version"]
    if not re.fullmatch(r"\d+\.\d+\.\d+", semver):
        raise ValueError(semver)
    for path, pattern in {
        "Gui/app/pubspec.yaml": r"^version: ([\d.]+)(?:\+\d+)?$",
        "App/Comm/terminal/Inc/app_terminal.h": r'^#define APP_TERMINAL_FW_VERSION "([\d.]+)"',
        "Gui/app/windows/runner/Runner.rc": r'^#define VERSION_AS_STRING "([\d.]+)"',
    }.items():
        match = re.search(pattern, Path(path).read_text(encoding="utf-8"), re.M)
        if not match or match[1] != semver:
            raise ValueError(f"Expected {semver} in {path}")
    for crate in tomllib.loads((gui / "Cargo.lock").read_text())["package"]:
        if "source" not in crate and crate["version"] != semver:
            raise ValueError(crate["name"])
    return semver, int(git("rev-list", "--count", "HEAD"))


if __name__ == "__main__":
    release, image = version()
    print(f"version={release}")
    print(f"image_version={image}")
