#!/usr/bin/env python3
"""Dynamic coverage auditor for D8 RV32E (37 regular ops + FENCE + EBREAK + 12 branch outcomes).

Reads raw 32-bit machine words directly from NPC --itrace output (never relying on
disassembler alias strings) and classifies exact RV32E encodings plus branch taken/not-taken.
"""

import json
import re
import sys
from pathlib import Path

REGULAR_37 = {
    "lui", "auipc", "jal", "jalr",
    "beq", "bne", "blt", "bge", "bltu", "bgeu",
    "lb", "lh", "lw", "lbu", "lhu", "sb", "sh", "sw",
    "addi", "slti", "sltiu", "xori", "ori", "andi", "slli", "srli", "srai",
    "add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and",
}
BRANCH_6 = ("beq", "bne", "blt", "bge", "bltu", "bgeu")


def decode_rv32e(word: int):
    op = word & 0x7f
    f3 = (word >> 12) & 0x7
    f7 = (word >> 25) & 0x7f
    if op == 0x37: return "lui"
    if op == 0x17: return "auipc"
    if op == 0x6f: return "jal"
    if op == 0x67 and f3 == 0: return "jalr"
    if op == 0x63:
        return {0: "beq", 1: "bne", 4: "blt", 5: "bge", 6: "bltu", 7: "bgeu"}.get(f3, "unknown_b")
    if op == 0x03:
        return {0: "lb", 1: "lh", 2: "lw", 4: "lbu", 5: "lhu"}.get(f3, "unknown_l")
    if op == 0x23:
        return {0: "sb", 1: "sh", 2: "sw"}.get(f3, "unknown_s")
    if op == 0x13:
        if f3 == 0: return "addi"
        if f3 == 2: return "slti"
        if f3 == 3: return "sltiu"
        if f3 == 4: return "xori"
        if f3 == 6: return "ori"
        if f3 == 7: return "andi"
        if f3 == 1 and f7 == 0x00: return "slli"
        if f3 == 5 and f7 == 0x00: return "srli"
        if f3 == 5 and f7 == 0x20: return "srai"
        return "unknown_i"
    if op == 0x33:
        if f7 == 0x01: return "M_EXT_FORBIDDEN"
        if f3 == 0 and f7 == 0x00: return "add"
        if f3 == 0 and f7 == 0x20: return "sub"
        if f3 == 1 and f7 == 0x00: return "sll"
        if f3 == 2 and f7 == 0x00: return "slt"
        if f3 == 3 and f7 == 0x00: return "sltu"
        if f3 == 4 and f7 == 0x00: return "xor"
        if f3 == 5 and f7 == 0x00: return "srl"
        if f3 == 5 and f7 == 0x20: return "sra"
        if f3 == 6 and f7 == 0x00: return "or"
        if f3 == 7 and f7 == 0x00: return "and"
        return "unknown_r"
    if op == 0x0f and f3 == 0 and ((word >> 28) & 0xf) == 0:
        return "fence"
    if word == 0x00100073:
        return "ebreak"
    if word == 0x00000073:
        return "ecall"
    return f"other_0x{word:08x}"


def main():
    if len(sys.argv) < 2:
        print("usage: coverage-rv32e.py <itrace.log> [--out summary.json] [--require-full]", file=sys.stderr)
        sys.exit(2)
    log_path = Path(sys.argv[1])
    out_path = None
    require_full = "--require-full" in sys.argv
    if "--out" in sys.argv:
        out_path = Path(sys.argv[sys.argv.index("--out") + 1])

    hist = {}
    branches = {b: {"taken": 0, "not_taken": 0} for b in BRANCH_6}
    total = 0
    m_ext = 0
    for line in log_path.read_text(errors="replace").splitlines():
        m = re.search(r"\[itrace\]\s+#\d+\s+0x([0-9a-f]+):\s+([0-9a-f]{8}).*->\s*next=0x([0-9a-f]+)", line)
        if not m:
            continue
        pc = int(m.group(1), 16)
        word = int(m.group(2), 16)
        nxt = int(m.group(3), 16)
        op = decode_rv32e(word)
        hist[op] = hist.get(op, 0) + 1
        total += 1
        if op == "M_EXT_FORBIDDEN":
            m_ext += 1
        if op in branches:
            if nxt != (pc + 4) & 0xffffffff:
                branches[op]["taken"] += 1
            else:
                branches[op]["not_taken"] += 1

    hit_37 = sorted(op for op in REGULAR_37 if hist.get(op, 0) > 0)
    miss_37 = sorted(REGULAR_37 - set(hit_37))
    branch_ok = {b: (branches[b]["taken"] > 0 and branches[b]["not_taken"] > 0) for b in BRANCH_6}
    summary = {
        "total_traced": total,
        "regular_hit": len(hit_37),
        "regular_total": 37,
        "missing_regular": miss_37,
        "fence_hits": hist.get("fence", 0),
        "ebreak_hits": hist.get("ebreak", 0),
        "m_ext_hits": m_ext,
        "branches": branches,
        "branches_both_dirs": sum(1 for v in branch_ok.values() if v),
        "histogram": dict(sorted(hist.items())),
    }
    if out_path:
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(summary, indent=2))

    print(f"RV32E_COV total={total} regular={len(hit_37)}/37 fence={summary['fence_hits']} "
          f"ebreak={summary['ebreak_hits']} branches_both={summary['branches_both_dirs']}/6 m_ext={m_ext}")
    if miss_37:
        print("  MISSING:", miss_37)
    if m_ext != 0:
        print("  ERROR: M-extension instructions executed!")
        sys.exit(1)
    if require_full and (miss_37 or summary["branches_both_dirs"] < 6 or summary["fence_hits"] == 0):
        print("  FAIL: incomplete RV32E coverage")
        sys.exit(1)


if __name__ == "__main__":
    main()
