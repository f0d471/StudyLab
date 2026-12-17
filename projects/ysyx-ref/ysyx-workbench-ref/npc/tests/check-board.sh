#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
[[ ${STUDYLAB_PROJECT:-} == ysyx-ref ]]

make board-build
switch_dir=obj_dir/board/top
light_dir=obj_dir/board/light

grep -Fq '&top->a, 1, SW0' "$switch_dir/auto_bind.cpp"
grep -Fq '&top->b, 1, SW1' "$switch_dir/auto_bind.cpp"
grep -Fq '&top->f, 1, LD0' "$switch_dir/auto_bind.cpp"
grep -Fq '&top->led, 16, LD15, LD14, LD13, LD12, LD11, LD10, LD9, LD8, LD7, LD6, LD5, LD4, LD3, LD2, LD1, LD0' "$light_dir/auto_bind.cpp"
echo 'PASS: generated bindings SW0/SW1 -> a/b, f -> LD0, led[15:0] -> LD15..LD0'

switch_output=$(SDL_VIDEODRIVER=dummy timeout 10s "$switch_dir/run" --check)
printf '%s\n' "$switch_output"
grep -Fxq 'PASS: all four switch combinations match XOR' <<< "$switch_output"

light_output=$(SDL_VIDEODRIVER=dummy timeout 10s "$light_dir/run" --check)
printf '%s\n' "$light_output"
grep -Fxq 'PASS: light reset, dwell, 16 positions and wraparound' <<< "$light_output"
