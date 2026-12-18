#!/usr/bin/env python3
"""Independently extract STT_FUNC ranges and confirmed call/ret/tail events from an RV32 ELF."""

import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

SYM_RE = re.compile(
    r"^\s*\d+:\s+([0-9a-fA-F]+)\s+(\d+)\s+FUNC\s+\S+\s+\S+\s+\S+\s+(\S+)$"
)
INSN_RE = re.compile(
    r"^\s*([0-9a-fA-F]+):\s+([0-9a-fA-F]{8})\s+([a-z0-9_.]+)\s*(.*)$"
)
TARGET_HEX_RE = re.compile(r"(?:^|[,\s])([0-9a-fA-F]{6,})\s+<([^>+]+)>")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_funcs(elf: Path, readelf: str):
    out = subprocess.check_output([readelf, "-W", "-s", str(elf)], text=True)
    funcs = []
    for line in out.splitlines():
        m = SYM_RE.match(line)
        if m:
            addr = int(m.group(1), 16)
            size = int(m.group(2))
            name = m.group(3)
            funcs.append({
                "name": name,
                "addr": f"0x{addr:08x}",
                "addr_int": addr,
                "size": size,
                "end": f"0x{addr + size:08x}",
            })
    funcs.sort(key=lambda x: x["addr_int"])
    return funcs


def find_func(funcs, addr: int):
    for fn in funcs:
        s = fn["addr_int"]
        sz = fn["size"]
        if sz > 0 and s <= addr < s + sz:
            return fn["name"]
        if sz == 0 and addr == s:
            return fn["name"]
    return None


def main():
    if len(sys.argv) < 3:
        print("usage: gen-expected-ftrace.py <elf> <out.json> [prefix]", file=sys.stderr)
        return 2
    elf = Path(sys.argv[1])
    out_json = Path(sys.argv[2])
    prefix = sys.argv[3] if len(sys.argv) > 3 else "riscv64-unknown-elf-"
    readelf = f"{prefix}readelf"
    objdump = f"{prefix}objdump"

    funcs = parse_funcs(elf, readelf)
    dis = subprocess.check_output(
        [objdump, "-d", "-M", "no-aliases", str(elf)], text=True
    )

    events = []
    for line in dis.splitlines():
        m = INSN_RE.match(line)
        if not m:
            continue
        pc = int(m.group(1), 16)
        word = m.group(2)
        op = m.group(3)
        ops = m.group(4).strip()
        src_fn = find_func(funcs, pc) or "<unknown>"

        if op == "jal":
            parts = [p.strip() for p in ops.split(",")]
            rd = parts[0] if parts else ""
            tm = TARGET_HEX_RE.search(ops)
            if not tm:
                continue
            tgt = int(tm.group(1), 16)
            tgt_fn = find_func(funcs, tgt) or tm.group(2)
            if rd in ("ra", "x1", "t0", "x5"):
                events.append({
                    "kind": "call_direct",
                    "pc": f"0x{pc:08x}",
                    "word": f"0x{word}",
                    "from": src_fn,
                    "to": tgt_fn,
                    "target": f"0x{tgt:08x}",
                    "op": op,
                    "rd": rd,
                })
            elif rd in ("zero", "x0") and tgt_fn != src_fn:
                events.append({
                    "kind": "tail_jump",
                    "pc": f"0x{pc:08x}",
                    "word": f"0x{word}",
                    "from": src_fn,
                    "to": tgt_fn,
                    "target": f"0x{tgt:08x}",
                    "op": op,
                    "rd": rd,
                })
        elif op == "jalr":
            parts = [p.strip() for p in ops.split(",")]
            rd = parts[0] if len(parts) >= 1 else ""
            rs1_part = parts[1] if len(parts) >= 2 else ""
            if "(" in rs1_part:
                rs1 = rs1_part.split("(")[1].rstrip(")")
            else:
                rs1 = rs1_part
            if rd in ("zero", "x0") and rs1 in ("ra", "x1"):
                events.append({
                    "kind": "ret",
                    "pc": f"0x{pc:08x}",
                    "word": f"0x{word}",
                    "from": src_fn,
                    "op": op,
                    "rd": rd,
                    "rs1": rs1,
                })
            elif rd in ("ra", "x1", "t0", "x5"):
                events.append({
                    "kind": "call_indirect",
                    "pc": f"0x{pc:08x}",
                    "word": f"0x{word}",
                    "from": src_fn,
                    "op": op,
                    "rd": rd,
                    "rs1": rs1,
                })
            elif rd in ("zero", "x0") and rs1 not in ("ra", "x1"):
                events.append({
                    "kind": "tail_indirect",
                    "pc": f"0x{pc:08x}",
                    "word": f"0x{word}",
                    "from": src_fn,
                    "op": op,
                    "rd": rd,
                    "rs1": rs1,
                })

    for fn in funcs:
        fn.pop("addr_int", None)

    summary = {}
    for ev in events:
        summary[ev["kind"]] = summary.get(ev["kind"], 0) + 1

    payload = {
        "elf": elf.name,
        "sha256": sha256_file(elf),
        "functions": funcs,
        "event_counts": summary,
        "events": events,
    }
    out_json.parent.mkdir(parents=True, exist_ok=True)
    with open(out_json, "w", encoding="utf-8", newline="\n") as f:
        json.dump(payload, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print(f"WROTE {out_json}: {len(funcs)} funcs, {summary}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
