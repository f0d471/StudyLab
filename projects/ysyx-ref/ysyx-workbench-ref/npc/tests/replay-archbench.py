#!/usr/bin/env python3
"""Replay the exact RV32E ArchBench samples against NEMU. Keep raw lockstep logs."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

root = Path(os.environ["YSYX_HOME"])
ev = Path(os.environ["EVIDENCE_ROOT"]) / "d8"
out = ev / "replay"
out.mkdir(exist_ok=True)
ref = root / "nemu/build-so/riscv32-nemu-interpreter-so"
os.environ["BENCH_HOME"] = str(root / "archbench")
count = 0
for report in sorted((ev / "bench").glob("archbench-*.json")):
    data = json.loads(report.read_text())
    for row in data["results"]:
        name = row["bench"]
        dataset = data["dataset"]
        log = out / f"{name}-{dataset}.log"
        cmd = row["command"]
        img = Path(next(arg[6:] for arg in cmd if arg.startswith("--img=")))
        assert img.is_relative_to(root / "archbench/bench" / name)
        assert cmd[0] == str(root / "npc/build/riscv32e-npc/bin/npc-sim")
        with log.open("w") as fp:
            def run(args):
                subprocess.run(args, stdout=fp, stderr=subprocess.STDOUT, check=True, timeout=240)

            run(["make", "-s", "-C", str(img.parents[1]), "ARCH=riscv32e-npc",
                 "mainargs=" + dataset, "insert-arg"])
            assert hashlib.sha256(img.read_bytes()).hexdigest() == row["image_sha256"], log
            run(["python3", "npc/tools/audit-rv32e-elf.py", img.with_suffix(".elf")])
            run(cmd + ["--ref-mode=nemu", "--ref-so=" + str(ref)])
        text = log.read_text()
        assert "HIT GOOD TRAP" in text
        compared, skipped, stores = map(int, re.search(
            r"DIFFTEST: mode=nemu compared=(\d+) skipped_mmio=(\d+) store_checks=(\d+)", text).groups())
        assert compared + skipped == row["stats"]["retired"] and compared and stores, log
        print(name, dataset, compared, skipped, stores, flush=True)
        count += 1
assert count == 9
