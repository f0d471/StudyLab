#!/usr/bin/env python3
"""Audit an ELF executable for strict D8 RV32E (ILP32E) compliance.

Verifies:
  1. e_flags contains EF_RISCV_RVE (0x8)
  2. All executable instructions are 32-bit (zero C extension)
  3. Zero M-extension instructions (mul/div/rem)
  4. All actually used register operands are in x0..x15
  5. Reports presence of software mul/div helper symbols
"""

import re
import subprocess
import sys

ALLOWED_RV32E_OPS = {
    "lui", "auipc", "jal", "jalr",
    "beq", "bne", "blt", "bge", "bltu", "bgeu",
    "lb", "lh", "lw", "lbu", "lhu", "sb", "sh", "sw",
    "addi", "slti", "sltiu", "xori", "ori", "andi", "slli", "srli", "srai",
    "add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and",
    "fence", "ebreak", "ecall",
}
M_OPS = {"mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"}


def decode_used_regs(word: int, op: str):
    rd = (word >> 7) & 0x1f
    rs1 = (word >> 15) & 0x1f
    rs2 = (word >> 20) & 0x1f
    if op in ("add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and"):
        return [("rd", rd), ("rs1", rs1), ("rs2", rs2)]
    if op in ("addi", "slti", "sltiu", "xori", "ori", "andi", "slli", "srli", "srai",
              "lb", "lh", "lw", "lbu", "lhu", "jalr"):
        return [("rd", rd), ("rs1", rs1)]
    if op in ("lui", "auipc", "jal"):
        return [("rd", rd)]
    if op in ("sb", "sh", "sw", "beq", "bne", "blt", "bge", "bltu", "bgeu"):
        return [("rs1", rs1), ("rs2", rs2)]
    return []


def main():
    if len(sys.argv) < 2:
        print("usage: audit-rv32e-elf.py [--allow-dead-unimp] <elf>", file=sys.stderr)
        sys.exit(2)
    allow_dead_unimp = False
    args = sys.argv[1:]
    if args[0] == "--allow-dead-unimp":
        allow_dead_unimp = True
        args = args[1:]
    elf = args[0]
    hdr = subprocess.check_output(["riscv64-unknown-elf-readelf", "-h", elf], text=True)
    m_flags = re.search(r"Flags:\s+0x([0-9a-f]+)", hdr)
    eflags = int(m_flags.group(1), 16) if m_flags else 0
    has_rve = bool(eflags & 0x8)

    dis = subprocess.check_output(
        ["riscv64-unknown-elf-objdump", "-d", "-M", "no-aliases", elf],
        text=True,
    )
    nm_out = subprocess.check_output(["riscv64-unknown-elf-nm", elf], text=True)
    helpers = sorted({
        m.group(1)
        for m in re.finditer(r"\b(__mulsi3|__muldi3|__divsi3|__udivsi3|__modsi3|__umodsi3|__divdi3|__udivdi3|__moddi3|__umoddi3)\b", nm_out)
    })

    total = 0
    dead_unimp = 0
    dead_pad = 0
    violations = []
    if not has_rve:
        violations.append(f"ELF header Flags=0x{eflags:x} missing EF_RISCV_RVE (0x8)")

    for line in dis.splitlines():
        m = re.match(r"^\s*([0-9a-f]+):\s+([0-9a-f]+)\s+([a-z0-9_.]+)", line)
        if not m:
            continue
        pc, word_hex, op = m.group(1), m.group(2), m.group(3)
        if len(word_hex) != 8:
            if allow_dead_unimp and word_hex == "0000" and op == ".insn":
                dead_pad += 1
                continue
            violations.append(f"0x{pc}: non-32bit (RVC?) encoding {word_hex} {op}")
            continue
        word = int(word_hex, 16)
        total += 1
        if op in M_OPS:
            violations.append(f"0x{pc}: forbidden M-extension op '{op}' (0x{word_hex})")
            continue
        if op not in ALLOWED_RV32E_OPS:
            if allow_dead_unimp and op == "unimp" and word_hex == "c0001073":
                dead_unimp += 1
                continue
            violations.append(f"0x{pc}: op outside RV32E base '{op}' (0x{word_hex})")
            continue
        for role, reg in decode_used_regs(word, op):
            if reg >= 16:
                violations.append(f"0x{pc}: high reg {role}=x{reg} in '{op}' (0x{word_hex})")

    if violations:
        print(f"RV32E_AUDIT FAIL ({len(violations)} violations in {total} insns): {elf}")
        for v in violations[:20]:
            print("  " + v)
        sys.exit(1)
    extra = ""
    if dead_unimp:
        extra += f" dead_unimp={dead_unimp}"
    if dead_pad:
        extra += f" dead_pad={dead_pad}"
    print(f"RV32E_AUDIT PASS total={total}{extra} eflags=0x{eflags:x} helpers={helpers}")


if __name__ == "__main__":
    main()
