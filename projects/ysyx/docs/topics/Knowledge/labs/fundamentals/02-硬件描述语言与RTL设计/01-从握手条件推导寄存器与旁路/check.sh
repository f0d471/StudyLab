#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
src=../../../E/04-仿真与验证/07-一拍缓存从波形到反例
iverilog -g2012 -s tb -o build/sim "$src/slot.sv" chain.sv
vvp build/sim | tee build/log
grep -x 'DELIVERED 5 3 6' build/log
echo 'SUMMARY: 1 PASS, 0 FAIL, 0 SKIP'
