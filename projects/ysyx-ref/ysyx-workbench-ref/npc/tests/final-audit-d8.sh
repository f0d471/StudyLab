#!/usr/bin/env bash
# Run one bounded group per sandbox invocation. Any failed command is fatal.
set -euo pipefail
unset PYTHONOPTIMIZE
test "${STUDYLAB_PROJECT:-}" = ysyx-ref
cd /workspace/ysyx-workbench-ref
test "$(pwd -P)" = /workspace/ysyx-workbench-ref
dst=${1:?pass /workspace/cache/t17-NAME and group}
group=${2:?group required}
[[ "$dst" =~ ^/workspace/cache/t17-[A-Za-z0-9_-]+$ && $(realpath "$dst") == "$dst" ]]
test -s "$dst/source.tar" && test -s "$dst/revision"
if [[ $group == bootstrap ]]; then
  for f in npc nemu deps progress evidence; do test ! -e "$dst/$f"; done
  for d in am-kernels archbench fceux-am riscv-arch-test riscv-tests nvboard; do
    mkdir -p "$dst/$d"
    echo "$d $(git -C "$d" rev-parse HEAD)" >> "$dst/deps"
    git -C "$d" archive HEAD | tar xf - -C "$dst/$d"
  done
  # Third-party libraries are build prerequisites. Pin their contents, relink both wrappers.
  for d in nemu/tools/capstone/repo nemu/tools/spike-diff/repo; do
    mkdir -p "$dst/$(dirname "$d")"
    ln -s "$PWD/$d" "$dst/$d"
  done
  cd "$dst"
  tar xf source.tar
  chmod +x abstract-machine/tools/minirv/minirv-*
  # The two selected ramdisks package the test dataset only.
  sed -i '/^input\/\(train\|ref\|huge\)\./s/^/#/' archbench/bench/{104.malloc,202.llama2}/am.filelist
  sha256sum nemu/tools/capstone/repo/libcapstone.so.5 nemu/tools/spike-diff/repo/build/lib{spike_main,riscv,disasm,softfloat,fesvr,fdt}.a > libs.sha256
  sha256sum source.tar > source.sha256
fi
export YSYX_HOME="$dst"
cd "$YSYX_HOME"
export NEMU_HOME=$PWD/nemu AM_HOME=$PWD/abstract-machine NPC_HOME=$PWD/npc NVBOARD_HOME=$PWD/nvboard EVIDENCE_ROOT=$PWD/evidence PATH=/workspace/cache/tools/bin:$PATH
export RISCV_TESTS_REV=$(awk '/^riscv-tests /{print $2}' deps) ARCH_TEST_REV=$(awk '/^riscv-arch-test /{print $2}' deps)
export REF_REVISION=$(tr -d "\r\n" < revision)
mkdir -p "$EVIDENCE_ROOT"

sha256sum --quiet -c source.sha256
sha256sum --quiet -c libs.sha256
step() {
  local name=$1
  shift
  echo "$name start" >> progress
  "$@" >"$name.log" 2>&1 || {
    tail -12 "$name.log"
    echo "$name FAIL" >> progress
    return 1
  }
  echo "$name PASS" >> progress
}
case "$group" in
bootstrap)
cat >nemu/configs/review_defconfig <<'EOF'
CONFIG_ISA_riscv=y
CONFIG_CC_O2=y
CONFIG_TRACE=y
CONFIG_ITRACE=y
CONFIG_WATCHPOINT=y
CONFIG_MEM_RANDOM=y
CONFIG_RT_CHECK=y
EOF
exec >bootstrap.log 2>&1
set -x
make -C nemu review_defconfig

make -C nemu -j2
make -C nemu/tools/spike-diff -o repo/build/spike GUEST_ISA=riscv32


for p in e5-minirv minirv-npc riscv32e-npc;do make -C npc PROFILE=$p npc-build npc-lint;done
echo BOOTSTRAP_OK
;;
software)
step d4 bash tests/d4-abi/check-d4.sh
step d5 bash tests/klib-tests/check-d5.sh
step pa2 make -C nemu pa2-check
step cov python3 nemu/tests/pa2/coverage-audit.py
step d7 bash nemu/tests/pa2/check-d7.sh
step d5mut bash tests/klib-tests/mutate-d5.sh
step d7mut bash nemu/tests/pa2/mutate-d7.sh
step d3mut bash nemu/tests/pa2/mutate-pa2.sh
step restored make -C nemu pa2-check
;;
isa)
step isa python3 nemu/tests/pa2/check-isa-suites.py --arch riscv32-nemu --stage D5/T2 --out "$EVIDENCE_ROOT/d5/isa-suites.jsonl" --ev-dir "$EVIDENCE_ROOT/d5/isa-logs"
;;
hardware)
step e5 bash npc/tests/check-e5.sh
step e5mut bash npc/tests/mutate-e5.sh
step e4 make -C npc e4-check
;;
circuit)
step d6 bash npc/synth/check-d6.sh
step d8sta bash npc/synth/run-synth.sh riscv32e-npc
;;
e6)
step e6 bash npc/tests/check-e6.sh
;;
bench)
step bench bash npc/tests/check-e6-bench.sh
;;
d8)
step phaseA bash npc/tests/check-d8-phase-a.sh
step phaseB bash npc/tests/check-d8.sh
;;
mutations)
export CCACHE_BASEDIR=/tmp CCACHE_NOHASHDIR=true
step mutations bash npc/tests/mutate-npc.sh
;;
finish)
step lanes bash npc/tests/check-lanes.sh
step returns bash npc/tests/check-return.sh
step grid python3 npc/synth/site-grid.py
step replay python3 npc/tests/replay-archbench.py
step contracts python3 npc/tests/check-contracts.py
step timing python3 npc/tools/check-fst.py
step switch bash npc/tests/check-rebuild.sh
python3 tools/close-audit.py
;;
*) echo "unknown group: $group" >&2; exit 2 ;;
esac
