#!/usr/bin/env bash
# DM CAN 协议编解码/策略主机自测（含 MCAN 接口替身）
# 用法：scripts/tests/can/run.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

CC="${CC:-cc}"
INCLUDES=(
    "-I$ROOT/App/Comm/can/Inc"
    "-I$ROOT/App/Control/Inc"
    "-I$ROOT/App/Platform/Inc"
    "-I$ROOT/App/Algorithm/Inc"
    "-I$ROOT/App/Algorithm/FOC/Inc"
    "-I$ROOT/Interface"
    "-I$HERE"
)
BASE_FLAGS=(-std=c17 -Wall -Wextra -Werror)

SRC=(
    "$ROOT/App/Control/Src/app_control_lease.c"
    "$ROOT/App/Comm/can/Src/app_can_pid.c"
    "$ROOT/App/Comm/can/Src/app_can_protocol.c"
    "$ROOT/App/Comm/can/Src/app_can_policy.c"
    "$ROOT/App/Comm/can/Src/app_can_service.c"
    "$ROOT/App/Platform/Src/app_can.c"
    "$HERE/test_can_service.c"
    "$HERE/test_main.c"
    "$HERE/test_can_codec.c"
    "$HERE/test_can_policy.c"
)

echo "── pass 1: -O1（常规）"
"$CC" "${BASE_FLAGS[@]}" -O1 -g "${INCLUDES[@]}" "${SRC[@]}" -lm -o "$OUT/can_t1"
"$OUT/can_t1"

echo "── pass 2: -O2 -ffast-math"
"$CC" "${BASE_FLAGS[@]}" -O2 -ffast-math "${INCLUDES[@]}" "${SRC[@]}" -lm -o "$OUT/can_t2"
"$OUT/can_t2"
