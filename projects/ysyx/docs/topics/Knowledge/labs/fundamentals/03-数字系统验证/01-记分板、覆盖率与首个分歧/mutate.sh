#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
src=../../../E/04-仿真与验证/07-一拍缓存从波形到反例
bash check.sh
for mode in corrupt truncate reorder empty; do
  python3 damage.py "$mode"
  if python3 "$src/trace.py" check > "build/$mode.log" 2>&1; then exit 1; fi
  case $mode in
    corrupt) grep -F 'MISMATCH edge=3 pre.data' build/corrupt.log ;;
    empty) grep -F 'MISMATCH edge=4 post.valid' build/empty.log ;;
    truncate) grep -x 'INCOMPLETE trace' build/truncate.log ;;
    reorder) grep -x 'INCOMPLETE fields' build/reorder.log ;;
  esac
done
cp build/golden build/out
echo 'MUTATE SUMMARY: 4 OK, 0 BAD'
