#!/usr/bin/env python3
"""
Audit RV32IM instruction coverage across three distinct lists (D3-T6):
  1. Architecture baseline: RV32I (40) + M (8) + Zicsr (6) canonical instructions
  2. Static image inventory: instructions present in all 36 cpu-tests ELFs (no-aliases)
  3. Dynamic execution inventory: instructions actually executed across the 36 runnable
     cpu-tests (35 positive + wrong) via NEMU itrace logs, plus edge_rv32im.elf.
"""

import os
import re
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path

RV32I_COMPUTE = [
    "lui", "auipc",
    "jal", "jalr",
    "beq", "bne", "blt", "bge", "bltu", "bgeu",
    "lb", "lh", "lw", "lbu", "lhu",
    "sb", "sh", "sw",
    "addi", "slti", "sltiu", "xori", "ori", "andi", "slli", "srli", "srai",
    "add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and",
]
RV32I_SYSTEM = ["fence", "ecall", "ebreak"]
RV32M = ["mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"]
ZICSR = ["csrrw", "csrrs", "csrrc", "csrrwi", "csrrsi", "csrrci"]
ALL_SPEC = RV32I_COMPUTE + RV32I_SYSTEM + RV32M + ZICSR

DISASM_LINE = re.compile(r"^\s*([0-9a-fA-F]+):\s+([0-9a-fA-F]{8})\s+([a-z0-9_.]+)")
ITRACE_PC = re.compile(r"^(0x[0-9a-fA-F]{8}):\s+[0-9a-fA-F]{2}\s+[0-9a-fA-F]{2}\s+[0-9a-fA-F]{2}\s+[0-9a-fA-F]{2}")


def disasm_elf_map(elf_path: Path):
    """Return dict[pc_int -> mnemonic] using objdump -d -M no-aliases."""
    out = subprocess.check_output(
        ["riscv64-unknown-elf-objdump", "-d", "-M", "no-aliases", str(elf_path)],
        text=True,
    )
    pc_to_op = {}
    for line in out.splitlines():
        m = DISASM_LINE.match(line)
        if m:
            pc = int(m.group(1), 16)
            op = m.group(3)
            pc_to_op[pc] = op
    return pc_to_op


def main():
    if os.environ.get("STUDYLAB_PROJECT") != "ysyx-ref":
        sys.exit("ABORT: must run inside ysyx-ref sandbox")

    nemu_dir = Path(__file__).resolve().parents[2]
    wb_dir = nemu_dir.parent
    build_dir = wb_dir / "am-kernels" / "tests" / "cpu-tests" / "build"
    nemu_bin = nemu_dir / "build" / "riscv32-nemu-interpreter"

    elfs = sorted(build_dir.glob("*-riscv32-nemu.elf"))
    if len(elfs) != 36:
        sys.exit(f"Expected 36 ELFs in {build_dir}, found {len(elfs)}")

    static_counts = Counter()
    static_files = {}
    elf_maps = {}
    for elf in elfs:
        name = elf.name.replace("-riscv32-nemu.elf", "")
        pc_map = disasm_elf_map(elf)
        elf_maps[name] = pc_map
        for op in pc_map.values():
            static_counts[op] += 1
            static_files.setdefault(op, set()).add(name)

    # Dynamic execution counts across the 36 runnable cpu-tests (35 good + wrong)
    dyn_counts = Counter()
    dyn_files = {}
    with tempfile.TemporaryDirectory(prefix="pa2-cov-") as td:
        for elf in elfs:
            name = elf.name.replace("-riscv32-nemu.elf", "")
            bin_path = build_dir / f"{name}-riscv32-nemu.bin"
            log_path = Path(td) / f"{name}.log"
            result = subprocess.run(
                [str(nemu_bin), "-b", f"--log={log_path}", str(bin_path)],
                cwd=str(nemu_dir),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=30,
            )
            assert result.returncode == int(name == "wrong"), name
            pc_map = elf_maps[name]
            seen_ops = set()
            with open(log_path, "r", errors="replace") as f:
                for line in f:
                    m = ITRACE_PC.match(line)
                    if m:
                        pc = int(m.group(1), 16)
                        op = pc_map.get(pc)
                        if op:
                            dyn_counts[op] += 1
                            seen_ops.add(op)
            for op in seen_ops:
                dyn_files.setdefault(op, set()).add(name)

        # Also compile and dynamically trace edge_rv32im.S
        edge_s = Path(__file__).resolve().parent / "edge_rv32im.S"
        edge_elf = Path(td) / "edge_rv32im.elf"
        edge_bin = Path(td) / "edge_rv32im.bin"
        edge_log = Path(td) / "edge_rv32im.log"
        subprocess.check_call([
            "riscv64-unknown-elf-gcc", "-march=rv32im", "-mabi=ilp32",
            "-nostdlib", "-nostartfiles", "-Wl,-Ttext=0x80000000", "-Wl,--entry=_start",
            str(edge_s), "-o", str(edge_elf),
        ])
        subprocess.check_call(["riscv64-unknown-elf-objcopy", "-O", "binary", str(edge_elf), str(edge_bin)])
        edge_map = disasm_elf_map(edge_elf)
        edge_dyn = Counter()
        subprocess.run(
            [str(nemu_bin), "-b", f"--log={edge_log}", str(edge_bin)],
            cwd=str(nemu_dir),
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=30, check=True,
        )
        with open(edge_log, "r", errors="replace") as f:
            for line in f:
                m = ITRACE_PC.match(line)
                if m:
                    op = edge_map.get(int(m.group(1), 16))
                    if op:
                        edge_dyn[op] += 1

    # Check implemented ops in inst.c
    inst_c = (nemu_dir / "src" / "isa" / "riscv32" / "inst.c").read_text()
    impl_ops = set(re.findall(r'INSTPAT\("[^"]+",\s*([a-z0-9_]+)\s*,', inst_c))

    impl_ops.update(re.findall(r'INSTPAT\(.*?,\s*([a-z0-9_]+)\s*,', inst_c))
    extra_static = sorted(set(static_counts.keys()) - set(ALL_SPEC))

    print("=== RV32IM + Zicsr Three-List Coverage Matrix ===")
    print(f"{'Instruction':<10} {'Group':<10} {'Impl':<5} {'Static(36)':>11} {'StaticImgs':>10} {'Dyn(36)':>12} {'EdgeDyn':>8}")
    print("-" * 74)
    for op in ALL_SPEC:
        if op in RV32I_COMPUTE:
            grp = "RV32I"
        elif op in RV32I_SYSTEM:
            grp = "RV32I-SYS"
        elif op in RV32M:
            grp = "RV32M"
        else:
            grp = "Zicsr"
        impl = "YES" if op in impl_ops else "NO"
        sc = static_counts.get(op, 0)
        sf = len(static_files.get(op, ()))
        dc = dyn_counts.get(op, 0)
        ec = edge_dyn.get(op, 0)
        print(f"{op:<10} {grp:<10} {impl:<5} {sc:>11d} {sf:>10d} {dc:>12d} {ec:>8d}")

    print("-" * 74)
    rv32im_exec_ops = RV32I_COMPUTE + ["ebreak"] + RV32M
    assert len(rv32im_exec_ops) == 46 and all(dyn_counts[op] + edge_dyn[op] for op in rv32im_exec_ops)
    print(f"Implemented in inst.c (target 46 RV32IM+ebreak): {sum(1 for op in rv32im_exec_ops if op in impl_ops)}/46")
    print(f"Static in 36 cpu-tests (of 46):                  {sum(1 for op in rv32im_exec_ops if static_counts[op] > 0)}/46")
    print(f"Dynamic in 36 cpu-tests (of 46):                 {sum(1 for op in rv32im_exec_ops if dyn_counts[op] > 0)}/46")
    print(f"Dynamic in cpu-tests U edge_rv32im (of 46):      {sum(1 for op in rv32im_exec_ops if dyn_counts[op] > 0 or edge_dyn[op] > 0)}/46")
    print(f"Unimplemented RV32I-SYS / Zicsr (deferred):      {[op for op in RV32I_SYSTEM + ZICSR if op not in impl_ops]}")
    print(f"Static not executed in 36 cpu-tests:             {[op for op in rv32im_exec_ops if static_counts[op] > 0 and dyn_counts[op] == 0]}")
    print(f"Never emitted in 36 cpu-tests (covered by edge): {[op for op in rv32im_exec_ops if static_counts[op] == 0]}")
    if extra_static:
        print(f"Non-RV32IM/Zicsr opcodes seen in 36 ELFs:        {extra_static}")


if __name__ == "__main__":
    main()
