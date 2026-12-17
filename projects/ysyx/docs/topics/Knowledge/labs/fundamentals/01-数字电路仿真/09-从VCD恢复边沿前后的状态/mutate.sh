#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
src=../../../E/04-仿真与验证/07-一拍缓存从波形到反例
bash check.sh
for defect in 's/pre = old.copy()/pre = values.copy()/' 's/summary.append((pre, post))/summary.append((pre, pre))/' ; do
  sed "$defect" decode.py > build/mut.py
  if python3 build/mut.py > build/mut.log 2>&1; then exit 1; fi
  grep '^SNAPSHOT mismatch ' build/mut.log
done
echo 'MUTATE SUMMARY: 2 OK, 0 BAD'
