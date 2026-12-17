#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bash check.sh
mkdir -p build/mut
for spec in 'ready:s/(!valid || take)/(!valid)/' 'hold:s/else if (ready)/else if (1)/' 'data:s/dout <= din;/dout <= din ^ 1;/' 'clear:s/valid <= 0;/valid <= 1;/'; do
  d=build/mut/${spec%%:*}
  mkdir -p "$d"
  cp tb.sv trace.py check.sh "$d"
  sed "${spec#*:}" slot.sv > "$d/slot.sv"
  if bash "$d/check.sh" > "$d/log" 2>&1; then exit 1; fi
  grep '^MISMATCH edge=' "$d/log"
done
echo "MUTATE SUMMARY: 4 OK, 0 BAD"
