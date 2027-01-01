#!/usr/bin/env bash
# Only run in a clean, disposable build workspace. No board access.
set -euo pipefail
[[ $1 =~ ^[1-9][0-9]*$ ]]
make CMAKE_BUILD_TYPE=Release OPT_LEVEL_REL=-O3 artifacts ota-package IMAGE_VERSION="$1"
out=build/output
for elf in "$out"/{HPM53M1_G6618Motor,slot_active,slot_backup}.elf; do
  bash scripts/tests/layout/check_layout.sh "$elf"
  bash scripts/tests/layout/check_ilm_calls.sh "$elf"
done
test -s "$out/bootloader.elf"
cmp "$out/bootloader.bin" "$out/ota/bootloader.bin"
python3 scripts/verify_host_firmware.py "$out" --version "$1"
