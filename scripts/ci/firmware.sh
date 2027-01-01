#!/usr/bin/env bash
# Only run in a clean, disposable build workspace. No board access.
set -euo pipefail
[[ $1 =~ ^[1-9][0-9]*$ ]]
make CMAKE_BUILD_TYPE=Release OPT_LEVEL_REL=-O3 artifacts ota-package IMAGE_VERSION="$1"
out=build/output
for elf in "$out/HPM53M1_G6618Motor.elf" build/slot-{active,backup}/image.elf; do
  bash scripts/tests/layout/check_layout.sh "$elf"
  bash scripts/tests/layout/check_ilm_calls.sh "$elf"
done
test -s "$out/bootloader.elf"
test -s "$out/bootloader.bin"
test ! -d "$out/ota"
if compgen -G "$out/slot_*" >/dev/null; then exit 1; fi
for elf in "$out/HPM53M1_G6618Motor.elf" "$out/bootloader.elf"; do
  for section in .debug_info .debug_line .symtab; do
    grep -aFq "$section" "$elf"
  done
done
riscv32-unknown-elf-objcopy -O binary "$out/bootloader.elf" build/bootloader/from-elf.bin
cmp "$out/bootloader.bin" build/bootloader/from-elf.bin
python3 scripts/verify_host_firmware.py "$out" --version "$1"
