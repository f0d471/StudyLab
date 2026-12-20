#!/usr/bin/env python3
"""Translate mapped cell area to a site grid, without implying that routing is feasible."""
import csv
import math
import os
from pathlib import Path
import re
import shutil

ev = Path(os.environ["EVIDENCE_ROOT"]) / "d6"
pdk = Path("/workspace/cache/d6-deps/yosys-sta/pdk/nangate45")
tech = (pdk / "lef/Nangate45_tech.lef").read_text()
site, w, h = re.search(r"(?m)^SITE (\S+)\s+SYMMETRY y ;\s+CLASS core ;\s+SIZE ([\d.]+) BY ([\d.]+)", tech).groups()
w, h = float(w), float(h)
print("SITE", site, w, h, "um", "openroad", shutil.which("openroad"))
for profile in ("minirv-npc", "riscv32e-npc"):
    folder = ev / ("sta-" + profile)
    rows = csv.DictReader((folder / "sta_sweep.csv").read_text().splitlines())
    row = next(r for r in rows if r["variant"] == "dbgGpr" and r["freq_mhz"] == "500")
    area = float(row["area_um2"])
    report = (folder / "dbgGpr-500MHz/NpcCore-500MHz/NpcCore.rpt").read_text()
    path = report.split("| Point")[1].split("clock (port)")[0]
    ports = re.findall(r"\| (\S+) \(port\)", path)
    cells = set(re.findall(r"\| (\S+):\w+ \(\w+\)", path))
    print(profile, ports[0], "->", ports[-1], len(cells), "distinct instances")
    for util in (0.6, 0.7, 0.8):
        nrows = math.ceil(math.sqrt(area / util) / h)
        nsites = math.ceil(area / (util * nrows * h * w))
        actual = area / (nsites * nrows * h * w)
        assert actual <= util and nsites > 0
        print(f"{util:.0%} {nsites} sites x {nrows} rows = {nsites*w:.2f} x {nrows*h:.2f} um, {actual:.2%}")
