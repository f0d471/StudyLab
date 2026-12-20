#!/usr/bin/env python3
"""Sample real FST values immediately before each rising edge of T0."""
import csv
import os
from pathlib import Path
import subprocess

ev = Path(os.environ["EVIDENCE_ROOT"]) / "d8-phase-a"
trace = subprocess.check_output(["fst2vcd", ev/"t0_commit.fst"], text=True)
names = "clock reset commit_pc commit_inst commit_valid commit_trap commit_rdWrite dmem_valid dmem_write".split()
ids, state, samples = {}, {}, []
for line in trace.splitlines():
    if line.startswith("$var "):
        _, _, _, key, name, *_ = line.split()
        if name in names:
            assert ids.setdefault(name, key) == key
    elif line.startswith("#"):
        time = int(line[1:])
        before = state.copy()
    elif line and line[0] in "01b":
        value, key = line[1:].split() if line[0] == "b" else (line[0], line[1:])
        if key == ids.get("clock") and value == "1" and before.get(key) == 0:
            samples.append([time] + [before.get(ids[n]) for n in names[1:]])
        state[key] = int(value, 2) if set(value) <= {"0", "1"} else None

assert len(samples) == 7 and all(x[1] == 1 and not any(x[4:]) for x in samples[:2])
words = [0x800012b7, 0x00700313, 0x513, 0x0062a023, 0x100073]
with (ev/"t0-edges.csv").open("w") as fp:
    writer = csv.writer(fp)
    writer.writerow(["tick", *names[1:]])
    for index, row in enumerate(samples[2:]):
        t, reset, pc, inst, valid, trap, rd, mem, write = row
        assert reset == 0 and pc == 0x80000000 + index*4 and inst == words[index], row
        assert (valid, trap, rd, mem, write) == (index < 4, index == 4, index < 3, index == 3, index == 3)
        writer.writerow([t, reset, hex(pc), hex(inst), valid, trap, rd, mem, write])
print((ev/"t0-edges.csv").read_text())
