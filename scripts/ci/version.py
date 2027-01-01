"""Derive test versions from the same full-history count as the OTA header."""
import argparse
import re
import subprocess
from pathlib import Path

CARGO = "Gui/Cargo.toml"
LOCK = "Gui/Cargo.lock"
FLUTTER = "Gui/app/pubspec.yaml"
TERMINAL = "App/Comm/terminal/Inc/app_terminal.h"
WINDOWS = "Gui/app/windows/runner/Runner.rc"
FILES = (CARGO, LOCK, FLUTTER, TERMINAL, WINDOWS)


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def test_release(image):
    if image <= 0:
        raise ValueError("Invalid IMAGE_VERSION")
    minor, patch = divmod(image, 100)
    return f"0.{minor}.{patch}"


def version():
    if git("rev-parse", "--is-shallow-repository") != "false":
        raise ValueError("Full history is required for IMAGE_VERSION")
    image = int(git("rev-list", "--count", "HEAD"))
    return test_release(image), image


def replace_once(text, pattern, replacement):
    # Match line contents only: leave both LF and CRLF (even in mixed files) intact.
    pattern = pattern.removesuffix("$") + r"(?=\r?$)"
    result, count = re.subn(pattern, replacement, text, flags=re.M)
    if count != 1:
        raise ValueError(f"Expected exactly one {pattern}, found {count}")
    return result


def stamp(root, image):
    """Materialize build metadata only in a disposable checkout, before compiling."""
    release = test_release(image)
    raw = {name: (root / name).read_bytes() for name in FILES}
    text = {name: data.decode("utf-8") for name, data in raw.items()}
    # Refuse to overwrite a future formal release. No changes to registry dependencies.
    field = r'^version = "0\.\d+\.\d+"$'
    value = f'version = "{release}"'
    text[CARGO] = replace_once(text[CARGO], field, value)
    packages = text[LOCK].split("[[package]]")
    members = 0
    for i, block in enumerate(packages[1:], 1):
        if not re.search(r"^source\s*=", block, re.M):
            packages[i] = replace_once(block, field, value)
            members += 1
    if not members:
        raise ValueError("No workspace packages in Cargo.lock")
    text[LOCK] = "[[package]]".join(packages)
    text[FLUTTER] = replace_once(text[FLUTTER], r"^version: 0\.\d+\.\d+(?:\+\d+)?$",
                                 f"version: {release}+{image}")
    text[TERMINAL] = replace_once(text[TERMINAL], r'^#define APP_TERMINAL_FW_VERSION "0\.\d+\.\d+"$',
                                  f'#define APP_TERMINAL_FW_VERSION "{release}"')
    text[WINDOWS] = replace_once(text[WINDOWS], r'^#define VERSION_AS_STRING "0\.\d+\.\d+"$',
                                 f'#define VERSION_AS_STRING "{release}"')
    text[WINDOWS] = replace_once(text[WINDOWS], r"^#define VERSION_AS_NUMBER 0,\d+,\d+,\d+$",
                                 f"#define VERSION_AS_NUMBER {release.replace('.', ',')},{image}")
    for name, data in raw.items():
        stamped = text[name].encode("utf-8")
        if data != stamped:
            (root / name).write_bytes(stamped)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stamp", action="store_true", help="Update the build checkout in place")
    args = parser.parse_args()
    release, image = version()
    if args.stamp:
        stamp(Path.cwd(), image)
    print(f"version={release}")
    print(f"image_version={image}")
