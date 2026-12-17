#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
python3 trace.py emit
iverilog -g2012 -s tb -o build/sim slot.sv tb.sv
vvp build/sim > build/out
head -7 build/out
python3 trace.py check
echo "SUMMARY: 1 PASS, 0 FAIL, 0 SKIP"
