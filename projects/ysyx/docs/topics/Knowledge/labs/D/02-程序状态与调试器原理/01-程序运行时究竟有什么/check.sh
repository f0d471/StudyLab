#!/usr/bin/env bash
set -u
export LC_ALL=C

PASS=0
FAIL=0
check() {
  local name="$1"; shift
  if "$@"; then
    echo "PASS  $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL  $name"
    FAIL=$((FAIL + 1))
  fi
}

rm -rf build && mkdir -p build

echo "=== 1. TRM state machine (1..100 sum) ==="
check "compile trm_sim" gcc -O0 -Wall -Wextra trm_sim.c -o build/trm_sim
./build/trm_sim > build/trm.out
check "trm initial state (0, -1, -1)" grep -q 'initial (PC, r1, r2) = (0, -1, -1)' build/trm.out
check "trm stops at self-jump PC=5" grep -q 'self-jump at PC=5, state fixed' build/trm.out
check "trm computes 5050 in 303 instructions" grep -q '1+2+...+100 = r1 = 5050, after 303 instructions' build/trm.out

sed 's/{4, 0, 0, 0, 5}/{4, 0, 0, 0, 0}/' trm_sim.c > build/back.c
check "jmp from 5 to 0 must reach step limit" bash -c 'gcc -O0 build/back.c -o build/back || exit 1; ./build/back > build/back.out; test "$?" = 3 && grep -q "step limit reached" build/back.out'

echo "=== 2. Linux process virtual memory vs simulator flat pmem ==="
check "compile proc_state" gcc -O0 -Wall -Wextra proc_state.c -o build/proc_state
./build/proc_state > build/proc.out
check "proc_state prints text/data/heap/stack addresses" bash -c 'grep -q "^text_addr=0x" build/proc.out && grep -q "^stack_addr=0x" build/proc.out'
check "proc_state observes r-xp, [heap], [stack] in /proc/self/maps" grep -q '^maps_rx=1 maps_heap=1 maps_stack=1$' build/proc.out

check "compile pmem_map" gcc -O0 -Wall -Wextra pmem_map.c -o build/pmem_map
./build/pmem_map 0x80000000 > build/pmem_in.out
./build/pmem_map 0x04c4b400 > build/pmem_oob.out
check "pmem roundtrip ok and first 4 bytes match" bash -c 'grep -q "first 4 bytes at 0x80000000: 13 05 00 00" build/pmem_in.out && grep -q "roundtrip: ok" build/pmem_in.out'
check "pmem accepts 0x80000000" grep -q 'addr 0x80000000 in_pmem: yes' build/pmem_in.out
check "pmem refuses decimal-misread 0x04c4b400" grep -q 'out of range, refuse to access' build/pmem_oob.out

echo "=== 3. Guest halt (ebreak) and unsigned conversion cpu_exec(-1) ==="
check "compile guest_halt for RV64" riscv64-linux-gnu-gcc -O0 -nostdlib -static guest_halt.c -o build/guest_halt
timeout 3 qemu-riscv64 ./build/guest_halt > build/halt.out 2>&1
HALT_RC=$?
check "guest_halt outputs done" grep -q '^done$' build/halt.out
check "guest_halt dies with SIGTRAP exit 133 (128+5)" test "$HALT_RC" -eq 133

check "compile conv_neg" gcc -O0 -Wall -Wextra conv_neg.c -o build/conv_neg
./build/conv_neg > build/conv.out
check "(uint64_t)(-1) wraps to 0xffffffffffffffff" grep -q '0xffffffffffffffff' build/conv.out
check "(uint64_t)(-1) equals UINT64_MAX" grep -q '^equal: yes$' build/conv.out

echo "=== 4. Compile-time macro configuration without #ifdef ==="
cat > build/conf_off.h << 'EOF'
/* all options disabled */
EOF
cat > build/conf_on.h << 'EOF'
#define CONFIG_A 1
#define CONFIG_TRACE 1
EOF
check "compile cfg_mux OFF" gcc -O0 -Wall -Wextra -Ibuild -include build/conf_off.h cfg_mux.c -o build/cfg_off
check "compile cfg_mux ON" gcc -O0 -Wall -Wextra -Ibuild -include build/conf_on.h cfg_mux.c -o build/cfg_on
./build/cfg_off > build/cfg_off.out
./build/cfg_on > build/cfg_on.out
check "cfg_off prints OFF only" bash -c 'grep -q "^trace option: OFF$" build/cfg_off.out && ! grep -q "CONFIG_A is on" build/cfg_off.out'
check "cfg_on keeps CONFIG_A call and prints ON" bash -c 'grep -q "CONFIG_A is on" build/cfg_on.out && grep -q "^trace option: ON$" build/cfg_on.out'

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
