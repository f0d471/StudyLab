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

command -v verilator >/dev/null 2>&1 || { echo "verilator missing"; exit 1; }
command -v iverilog  >/dev/null 2>&1 || { echo "iverilog missing"; exit 1; }

rm -rf build && mkdir -p build

echo "=== 0. Tool versions ==="
check "Verilator is 5.052" bash -c 'verilator --version | grep -q "^Verilator 5\.052 "'

echo "=== 1. Compiler pipeline stats & constant folding / dead-code elimination ==="
check "verilate pipe_demo with --stats" \
  bash -c 'verilator --cc --exe --build --stats -j 2 --Mdir build/obj_pipe pipe_demo.v tb_pipe.cpp -o Vpipe_demo > build/pipe_build.log 2>&1'
./build/obj_pipe/Vpipe_demo > build/pipe.out
check "pipe_demo evaluates (0x15^0x05)+30 = 46" grep -q '^pipe_y=46$' build/pipe.out
check "stats file records Verilator optimization metrics" test -s build/obj_pipe/Vpipe_demo__stats.txt
check "generated C++ folds const_fold=30 (0x1e) and drops dead_sig" \
  bash -c 'grep -q "0x1e" build/obj_pipe/Vpipe_demo___024root__0.cpp && ! grep -q "dead_sig" build/obj_pipe/Vpipe_demo___024root__0.cpp'

echo "=== 2. Two-state (--x-initial unique + rand+reset) vs four-state (iverilog) ==="
check "build x_init_demo with --x-initial unique" \
  bash -c 'verilator --cc --exe --build --x-initial unique -j 2 --Mdir build/obj_xu x_init_demo.v tb_xinit.cpp > build/xu_build.log 2>&1'
./build/obj_xu/Vx_init_demo +verilator+rand+reset+0 > build/x0.out
./build/obj_xu/Vx_init_demo +verilator+rand+reset+1 > build/x1.out
./build/obj_xu/Vx_init_demo +verilator+rand+reset+2 +verilator+seed+42 > build/x2.out
check "+verilator+rand+reset+0 initializes q to 0x00" grep -q '^init_q=0x00$' build/x0.out
check "+verilator+rand+reset+1 initializes q to 0xff" grep -q '^init_q=0xff$' build/x1.out
check "+verilator+rand+reset+2 initializes q to seeded non-00/ff value" bash -c 'grep -q "^init_q=0x" build/x2.out && ! grep -q "^init_q=0x00$" build/x2.out && ! grep -q "^init_q=0xff$" build/x2.out'
check "after clock load all reach 0xaa" bash -c 'grep -q "^loaded_q=0xaa$" build/x0.out && grep -q "^loaded_q=0xaa$" build/x1.out'

check "compile 4-state reference with iverilog" iverilog -o build/xinit_iv x_init_demo.v tb_xinit_iv.v
vvp build/xinit_iv > build/iv.out
check "iverilog starts uninitialized q as xx" grep -q '^iv_init_q=xx$' build/iv.out
check "iverilog loads aa on posedge clk" grep -q '^iv_loaded_q=aa$' build/iv.out

echo "=== 3. Scoped .vlt configuration waiver ==="
verilator --lint-only -Wall vlt_target.v > build/vlt_fail.out 2>&1
RC_FAIL=$?
check "without .vlt lint fails with WIDTHTRUNC and UNUSEDSIGNAL" \
  bash -c "test $RC_FAIL -ne 0 && grep -q 'WIDTHTRUNC' build/vlt_fail.out && grep -q 'UNUSEDSIGNAL' build/vlt_fail.out"

cat > build/waiv.vlt << 'EOF'
`verilator_config
lint_off -rule WIDTHTRUNC -file "*vlt_target.v" -lines 5
lint_off -rule UNUSEDSIGNAL -file "*vlt_target.v" -lines 2
EOF
verilator --lint-only -Wall build/waiv.vlt vlt_target.v > build/vlt_ok.out 2>&1
RC_OK=$?
check "with scoped .vlt lint passes cleanly (rc=0)" test "$RC_OK" -eq 0

echo "SUMMARY: $PASS PASS, $FAIL FAIL, 0 SKIP"
test "$FAIL" -eq 0
