#!/usr/bin/env bash
# Change only ra. Both programs exit cleanly, but only one returns to call+4.
set -euo pipefail
cd "$NEMU_HOME"
out="$EVIDENCE_ROOT/return"
mkdir -p "$out"
for delta in 0 4; do
  base="$out/ra-$delta"
  cat >"$base.S" <<EOF
.text
.globl _start
.type _start,@function
_start:
  jal ra,child
  nop
  li a0,0
  ebreak
.size _start,.-_start
.type child,@function
child:
  addi ra,ra,$delta
  ret
.size child,.-child
EOF
  riscv64-unknown-elf-gcc -nostdlib -march=rv32e -mabi=ilp32e -Wl,-Ttext=0x80000000 "$base.S" -o "$base.elf"
  riscv64-unknown-elf-objcopy -O binary -j .text "$base.elf" "$base.bin"
  build/riscv32-nemu-interpreter -b --ftrace --elf="$base.elf" "$base.bin" >"$base.nemu" 2>&1
  "$NPC_HOME/build/riscv32e-npc/bin/npc-sim" --profile=riscv32e-npc --ftrace \
    --elf="$base.elf" --img="$base.bin" --max-cycles=12 >"$base.npc" 2>&1
  for log in "$base.nemu" "$base.npc"; do
    grep 'HIT GOOD TRAP' "$log"
    grep -E "ftrace_calls=1 ftrace_rets=1 .*ftrace_mismatches=$((delta/4))$" "$log"
    if ((delta)); then grep -E 'mismatch: expected child@0x80000004.*0x80000008' "$log"; fi
  done
done
