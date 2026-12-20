#!/usr/bin/env bash
# Write one lane per image. Check the entire word and its two neighbours in the guest.
set -euo pipefail
out="$EVIDENCE_ROOT/lanes"
mkdir -p "$out"
cd "$out"
for spec in 'sb 0 807f22ab' 'sb 1 807fab11' 'sb 2 80ab2211' 'sb 3 ab7f2211' 'sh 0 807fcdab' 'sh 2 cdab2211'; do
  read -r op off expected <<<"$spec"
  name="$op-$off"
  cat >"$name.S" <<EOF
.text
.globl _start
_start:
  li s0,0x80001000
  li a0,1
  li t0,0x12345678
  sw t0,0(s0)
  sw t0,8(s0)
  li t1,0x807f2211
  sw t1,4(s0)
  li t1,0xcdab
  $op t1,$((4+off))(s0)
  lw t2,4(s0)
  li t1,0x$expected
  bne t2,t1,stop
  lw t2,0(s0)
  bne t2,t0,stop
  lw t2,8(s0)
  bne t2,t0,stop
  li a0,0
stop:
  ebreak
EOF
  riscv64-unknown-elf-gcc -nostdlib -march=rv32e -mabi=ilp32e -Wl,-Ttext=0x80000000 "$name.S" -o "$name.elf"
  riscv64-unknown-elf-objcopy -O binary -j .text "$name.elf" "$name.bin"
  "$NPC_HOME/build/riscv32e-npc/bin/npc-sim" --profile=riscv32e-npc --img="$name.bin" \
    --max-cycles=64 --ref-mode=nemu --ref-so="$NEMU_HOME/build-so/riscv32-nemu-interpreter-so" > "$name.log"
  grep -q 'HIT GOOD TRAP' "$name.log"
  grep -q 'skipped_mmio=0 store_checks=4$' "$name.log"
  echo "$name $expected PASS"
done
