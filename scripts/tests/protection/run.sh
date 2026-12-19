#!/usr/bin/env bash
# 保护算法（热模型 / 再生限幅 / 堵转判据）主机自测
# 用法：bash scripts/tests/protection/run.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

CC="${CC:-cc}"
INCLUDES=(
    "-I$ROOT/App/Algorithm/Inc"
    "-I$ROOT/App/Platform/Inc"
    "-I$HERE"
)
BASE_FLAGS=(-std=c17 -Wall -Wextra -Werror)

shopt -s nullglob
APP_SRC=(
    "$ROOT/App/Algorithm/Src/algo_thermal.c"
    "$ROOT/App/Algorithm/Src/algo_regen.c"
    "$ROOT/App/Algorithm/Src/algo_stall.c"
)
TEST_SRC=("$HERE"/test_*.c)

echo "── pass 1: -O1（常规）"
"$CC" "${BASE_FLAGS[@]}" -O1 -g "${INCLUDES[@]}" \
    -o "$OUT/test_prot" "${TEST_SRC[@]}" "${APP_SRC[@]}" -lm
"$OUT/test_prot"

echo "── pass 2: -O2 -ffast-math"
"$CC" "${BASE_FLAGS[@]}" -O2 -ffast-math "${INCLUDES[@]}" \
    -o "$OUT/test_prot_fm" "${TEST_SRC[@]}" "${APP_SRC[@]}" -lm
"$OUT/test_prot_fm"
