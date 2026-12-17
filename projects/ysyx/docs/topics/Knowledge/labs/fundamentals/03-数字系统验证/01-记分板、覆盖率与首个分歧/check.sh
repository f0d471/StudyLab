#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
src=../../../E/04-仿真与验证/07-一拍缓存从波形到反例
python3 "$src/trace.py" emit
iverilog -g2012 -s tb -o build/sim "$src/slot.sv" "$src/tb.sv"
vvp build/sim > build/out
python3 "$src/trace.py" check
cp build/out build/golden
echo 'SUMMARY: 1 PASS, 0 FAIL, 0 SKIP'
