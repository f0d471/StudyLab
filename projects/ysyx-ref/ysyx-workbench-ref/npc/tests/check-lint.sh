#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
[[ ${STUDYLAB_PROJECT:-} == ysyx-ref ]]

make lint
echo 'PASS: both RTL tops lint clean with -Wall'

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
sed 's/output f/output f,\n  output orphan/' vsrc/top.v > "$scratch/top.v"
if make lint BOARD_RTL_top="$scratch/top.v" > "$scratch/lint.log" 2>&1; then
  echo 'FAIL: lint accepted the undriven output' >&2
  exit 1
fi
grep -E '^%Warning-UNDRIVEN: .*orphan' "$scratch/lint.log"
echo 'PASS: lint rejected the undriven output'
