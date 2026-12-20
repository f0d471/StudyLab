#!/usr/bin/env bash
set -euo pipefail
test "$STUDYLAB_PROJECT" = ysyx-ref
cd "$NPC_HOME"
for p in minirv-npc riscv32e-npc minirv-npc; do
  make -s npc-build PROFILE="$p"
  bin="build/$p/bin/npc-sim"
  img="$YSYX_HOME/am-kernels/tests/cpu-tests/build/dummy-$p.bin"
  "$bin" --profile="$p" --img="$img" --max-cycles=10000 | grep 'HIT GOOD TRAP'
  sha256sum "$bin" "$img"
done
exe=build/riscv32e-npc/bin/npc-sim
old=$(stat -c %Y "$exe")
sleep 2
touch csrc/npc/sim_state.hpp
make npc-build PROFILE=riscv32e-npc
test "$(stat -c %Y "$exe")" -gt "$old"
"$exe" --profile=riscv32e-npc --img="$EVIDENCE_ROOT/d8/edge_rv32e.bin" \
  --ref-mode=nemu --ref-so="$NEMU_HOME/build-so/riscv32-nemu-interpreter-so" --max-cycles=5000
echo REBUILD_PASS
