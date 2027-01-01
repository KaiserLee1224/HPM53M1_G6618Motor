"""Install a checksum-pinned Flutter desktop SDK in the ephemeral runner."""
import hashlib
import os
import subprocess
import sys
from pathlib import Path

WINDOWS = sys.platform == "win32"
ARCHIVE, DIGEST = (
    ("windows/flutter_windows_3.47.9-stable.zip",
     "d8e2b5977e09082c6440f89dc1aa887b94c8fbcc3b39222797046295a3f68a9e")
    if WINDOWS else
    ("linux/flutter_linux_3.47.9-stable.tar.xz",
     "25ed8c3c29d51a7353f2a944310b478af8214920639524b19c50a19e6c044c5a")
)


def main():
    temp = Path(os.environ["RUNNER_TEMP"])
    archive = temp / Path(ARCHIVE).name
    url = "https://storage.googleapis.com/flutter_infra_release/releases/stable/" + ARCHIVE
    subprocess.run(["curl", "-fsSL", "--retry", "3", url, "-o", str(archive)], check=True)
    digest = hashlib.sha256()
    with archive.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != DIGEST:
        raise ValueError("Flutter SDK archive checksum mismatch")
    print(ARCHIVE, DIGEST)
    cmd = ["7z", "x", "-y", "-bd", "-o" + str(temp), str(archive)] if WINDOWS else [
        "tar", "-xf", str(archive), "-C", str(temp)]
    subprocess.run(cmd, check=True)
    archive.unlink()
    with open(os.environ["GITHUB_PATH"], "a", encoding="utf-8") as f:
        print(temp / "flutter" / "bin", file=f)


if __name__ == "__main__":
    main()
