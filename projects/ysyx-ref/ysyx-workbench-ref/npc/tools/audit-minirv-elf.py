#!/usr/bin/env python3
"""Audit an ELF executable for strict E6 minirv compliance.

Permitted executable instructions:
  add, addi, lui, lw, lbu, sw, sb, jalr, ebreak
All actually used register operands must be in x0..x15.
"""

import re
import subprocess
import sys

ALLOWED_OPS = {"add", "addi", "lui", "lw", "lbu", "sw", "sb", "jalr", "ebreak"}
REG_NAMES = {
    "zero": 0, "ra": 1, "sp": 2, "gp": 3, "tp": 4,
    "t0": 5, "t1": 6, "t2": 7, "s0": 8, "fp": 8, "s1": 9,
    "a0": 10, "a1": 11, "a2": 12, "a3": 13, "a4": 14, "a5": 15,
    "a6": 16, "a7": 17, "s2": 18, "s3": 19, "s4": 20, "s5": 21,
    "s6": 22, "s7": 23, "s8": 24, "s9": 25, "s10": 26, "s11": 27,
    "t3": 28, "t4": 29, "t5": 30, "t6": 31,
}


def decode_used_regs(word: int, op: str):
    rd = (word >> 7) & 0x1f
    rs1 = (word >> 15) & 0x1f
    rs2 = (word >> 20) & 0x1f
    if op == "add":
        return [("rd", rd), ("rs1", rs1), ("rs2", rs2)]
    if op in ("addi", "lw", "lbu", "jalr"):
        return [("rd", rd), ("rs1", rs1)]
    if op == "lui":
        return [("rd", rd)]
    if op in ("sw", "sb"):
        return [("rs1", rs1), ("rs2", rs2)]
    return []


def main():
    if len(sys.argv) < 2:
        print("usage: audit-minirv-elf.py [--allow-dead-unimp] <elf>", file=sys.stderr)
        sys.exit(2)
    allow_dead_unimp = False
    args = sys.argv[1:]
    if args[0] == "--allow-dead-unimp":
        allow_dead_unimp = True
        args = args[1:]
    elf = args[0]
    dis = subprocess.check_output(
        ["riscv64-unknown-elf-objdump", "-d", "-M", "no-aliases", elf],
        text=True,
    )
    total = 0
    dead_unimp = 0
    hist = {}
    violations = []
    for line in dis.splitlines():
        m = re.match(r"^\s*([0-9a-f]+):\s+([0-9a-f]+)\s+([a-z0-9_.]+)", line)
        if not m:
            continue
        pc, word_hex, op = m.group(1), m.group(2), m.group(3)
        if len(word_hex) != 8:
            violations.append(f"0x{pc}: non-32bit encoding {word_hex} {op}")
            continue
        word = int(word_hex, 16)
        total += 1
        hist[op] = hist.get(op, 0) + 1
        if op not in ALLOWED_OPS:
            if allow_dead_unimp and op == "unimp" and word_hex == "c0001073":
                dead_unimp += 1
                continue
            violations.append(f"0x{pc}: forbidden op '{op}' (0x{word_hex})")
            continue
        for role, reg in decode_used_regs(word, op):
            if reg >= 16:
                violations.append(f"0x{pc}: high reg {role}=x{reg} in '{op}' (0x{word_hex})")

    if violations:
        print(f"MINIRV_AUDIT FAIL ({len(violations)} violations in {total} insns): {elf}")
        for v in violations[:20]:
            print("  " + v)
        sys.exit(1)
    extra = f" dead_unimp={dead_unimp}" if dead_unimp else ""
    print(f"MINIRV_AUDIT PASS total={total}{extra} ops={dict(sorted(hist.items()))}")


if __name__ == "__main__":
    main()
