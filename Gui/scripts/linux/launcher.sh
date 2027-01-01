#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export LD_LIBRARY_PATH="$PWD/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
if [[ ${1:-} == --check ]]; then
  sha256sum --check --quiet SHA256SUMS
  test -x ./AliceDynamic_G6618.native
  for bin in ./AliceDynamic_G6618.native lib/libgui_frb.so lib/libflutter_linux_gtk.so lib/libapp.so lib/*_plugin.so; do
    [[ -e "$bin" ]] || { [[ $bin == 'lib/*_plugin.so' ]] && continue; exit 1; }
    libs=$(ldd "$bin")
    if grep -F 'not found' <<< "$libs"; then exit 1; fi
  done
  echo "AliceDynamic_G6618: bundle and libraries OK"
  exit 0
fi
exec ./AliceDynamic_G6618.native "$@"
