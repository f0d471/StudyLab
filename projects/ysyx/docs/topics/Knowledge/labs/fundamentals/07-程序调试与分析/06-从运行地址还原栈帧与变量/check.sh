#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
mkdir -p build
passed=0
require() {
  if ! grep -Eq -- "$1" "$2"; then echo "FAIL $3"; tail -n 15 "$2"; exit 1; fi
  passed=$((passed+1))
  echo "PASS $3"
}
gcc -std=c17 -gdwarf-5 -fPIE -pie -O0 -fno-omit-frame-pointer request.c -o build/req
readelf -W -l build/req > build/segments
readelf -wL build/req > build/lines
readelf -wi build/req > build/types
readelf -wF build/req > build/frames
objdump -d build/req > build/code
line=$(grep -n READ request.c | cut -d: -f1)
cat >build/stop.gdb <<EOF
set pagination off
break request.c:$line if i==4
run
if \$_isvoid(\$_exitcode)
  printf "at=%p func=%p offset=%ld value=%d total=%d\n", \$pc, &collect, (long)((char *)&r->a[i]-(char *)r),r->a[i],total
  ptype /o struct Request
  x/6uw r
  info frame
  up
  print req
end
EOF
gdb -nx -batch -x build/stop.gdb build/req >build/gdb.log 2>&1
require '^at=' build/gdb.log extra
require 'offset=20 value=77 total=100$' build/gdb.log value
require 'DW_TAG_structure_type' build/types structure
require 'DW_AT_data_member_location.*4$' build/types member
require 'CFA' build/frames frame
python3 - "$line" <<'PY'
import re,sys,subprocess
from pathlib import Path
stop=re.search(r'at=(0x\w+) func=(0x\w+)',Path('build/gdb.log').read_text())
pc,func=map(lambda x:int(x,16),stop.groups())
sym=int(re.search(r'^([0-9a-f]+) T collect$',subprocess.check_output(['nm','build/req'],text=True),re.M)[1],16)
v=pc-(func-sym)
pos=subprocess.check_output(['addr2line','-e','build/req',hex(v)],text=True).strip()
print(f'load bias={func-sym:#x} ELF PC={v:#x} -> {pos}')
if not pos.endswith('request.c:'+sys.argv[1]):sys.exit(1)
PY
echo "SUMMARY: $passed PASS, 0 FAIL, 0 SKIP"
