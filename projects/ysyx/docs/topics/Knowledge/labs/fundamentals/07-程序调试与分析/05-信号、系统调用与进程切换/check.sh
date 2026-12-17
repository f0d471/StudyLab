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
gcc -g -O0 -Wall -Werror events.c -o build/events
for policy in pass nopass; do
 gdb -nx -batch -ex "handle SIGUSR1 nostop noprint $policy" \
   -ex 'catch syscall getppid' -ex run -ex continue -ex continue \
   build/events > build/$policy.log 2>&1
done
require '^handled=1$' build/pass.log delivery
require '^handled=0$' build/nopass.log suppression
require 'call to syscall getppid' build/pass.log entry
require 'returned from syscall getppid' build/pass.log return
for follow in parent child; do
 gdb -nx -batch -ex 'handle SIGUSR1 nostop noprint pass' \
  -ex "set follow-fork-mode $follow" -ex 'set detach-on-fork on' \
  -ex 'catch fork' -ex 'break mark' -ex run -ex continue \
  -ex 'printf "selected=%d\n", tag' -ex continue build/events >build/$follow.log 2>&1
done
require '^selected=11$' build/parent.log parent
require '^selected=22$' build/child.log child
echo "SUMMARY: $passed PASS, 0 FAIL, 0 SKIP"
