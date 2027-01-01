#!/usr/bin/env bash
# Run from a clean Linux checkout: bash Gui/scripts/package_linux.sh IMAGE_VERSION
set -euo pipefail
cd "$(dirname "$0")/../.."
fw=${1:?expected integer IMAGE_VERSION}
[[ $fw =~ ^[1-9][0-9]*$ ]]
python3 scripts/verify_host_firmware.py build/output --version "$fw"
version=$(sed -En 's/^version: ([0-9.]+).*/\1/p' Gui/app/pubspec.yaml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
name="AliceDynamic_G6618_v${version}_fw${fw}_Linux_x64"
out="build/desktop/$name"
test ! -e "$out"
test ! -e "$out.tar.gz"
(cd Gui/app && flutter build linux --release --no-pub)
mkdir -p "$out/config" "$out/firmware"
cp -a Gui/app/build/linux/x64/release/bundle/. "$out/"
cp config/G6618_cfg.yaml "$out/config/"
cp build/output/g6618_firmware.ota "$out/firmware/"
# Keep the launcher next to the native executable so Flutter finds data/ and lib/.
mv "$out/AliceDynamic_G6618" "$out/AliceDynamic_G6618.native"
cp Gui/scripts/linux/launcher.sh "$out/AliceDynamic_G6618"
cp Gui/scripts/linux/README.txt "$out/"
chmod +x "$out/AliceDynamic_G6618"
printf 'AliceDynamic_G6618 v%s\nFirmware OTA: fw%s\n' "$version" "$fw" > "$out/VERSION.txt"
(
  cd "$out"
  find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS
)
tar -C build/desktop -czf "$out.tar.gz" "$name"
unpacked=$(mktemp -d -p build/desktop)
tar -C "$unpacked" -xzf "$out.tar.gz"
"$unpacked/$name/AliceDynamic_G6618" --check
cmp "$unpacked/$name/firmware/g6618_firmware.ota" build/output/g6618_firmware.ota
