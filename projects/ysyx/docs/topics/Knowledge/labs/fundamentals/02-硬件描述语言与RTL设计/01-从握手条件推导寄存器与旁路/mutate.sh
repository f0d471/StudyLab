#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
src=../../../E/04-仿真与验证/07-一拍缓存从波形到反例
bash check.sh
for defect in 's/offer,rb,din/offer,take,din/' 's/va,take,da/va,take,din/'; do
  sed "$defect" chain.sv > build/bad.sv
  iverilog -g2012 -s tb -o build/bad "$src/slot.sv" build/bad.sv
  if vvp build/bad > build/bad.log 2>&1; then exit 1; fi
  grep -F CHAIN_MISMATCH build/bad.log
done
echo 'MUTATE SUMMARY: 2 OK, 0 BAD'
