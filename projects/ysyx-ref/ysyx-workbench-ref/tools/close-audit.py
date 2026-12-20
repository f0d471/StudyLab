#!/usr/bin/env python3
"""Validate one isolated run. Leave an inspectable manifest, never infer PASS from file presence."""
from collections import Counter
import csv
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import tarfile

root = Path.cwd()
ev = root / "evidence"
rev = os.environ["REF_REVISION"]
deps = dict(line.split() for line in Path("deps").read_text().splitlines())
files = set()


def digest(path):
    if not path.is_file() or not path.stat().st_size:
        raise ValueError(f"empty or missing: {path}")
    files.add(path.absolute().relative_to(root))
    return sha256(path.read_bytes()).hexdigest()


def check(ok, detail):
    if not ok:
        raise ValueError(detail)


def validate_build():
    with tarfile.open("source.tar") as archive:
        for member in archive:
            if member.isfile():
                src = Path(member.name)
                check(src.read_bytes() == archive.extractfile(member).read(), src)
    for path in ("nemu/tools/spike-diff/build/riscv32-spike-so", "tools/release-cases.json",
                 "tools/close-audit.py", "npc/tests/check-lanes.sh", "npc/tests/check-return.sh",
                 "npc/tools/check-fst.py", "npc/tests/replay-archbench.py", "npc/tests/check-rebuild.sh",
                 "npc/synth/site-grid.py"):
        digest(Path(path))
    for subdir in ("lanes", "return"):
        for path in (ev / subdir).iterdir():
            digest(path)
    for path in (ev / "d8/replay").glob("*.log"):
        digest(path)
    check(len(list((ev / "d8/replay").glob("*.log"))) == 9, "replay")
    for name in ("source.sha256", "libs.sha256"):
        subprocess.run(["sha256sum", "--quiet", "-c", name], check=True)
    for name in ("source.tar", "revision", "deps", "libs.sha256", "progress", "bootstrap.log"):
        digest(Path(name))
    check("BOOTSTRAP_OK" in Path("bootstrap.log").read_text(), "bootstrap")
    for build in ("build", "build-diff", "build-so"):
        digest(Path("nemu") / build / ("riscv32-nemu-interpreter" + ("-so" if build == "build-so" else "")))
    for profile in ("e5-minirv", "minirv-npc", "riscv32e-npc"):
        folder = Path("npc/build") / profile
        digest(folder / "bin/npc-sim")
        rtl = list((folder / "rtl/sim").glob("*.sv"))
        check(any(f.name == "SimTop.sv" for f in rtl), profile)
        for path in (folder / "rtl").rglob("*.sv"):
            digest(path)
    for folder in ("sta-minirv-npc", "sta-riscv32e-npc"):
        sweep = ev / "d6" / folder / "sta_sweep.csv"
        digest(sweep)
        rows = list(csv.DictReader(sweep.read_text().splitlines()))
        check(len(rows) == 8 and {r["freq_mhz"] for r in rows if r["variant"] == "dbgGpr"
              and float(r["wns_ns"]) < 0} == {"1000", "2000"}, folder)
        for r in rows:
            freq = r["freq_mhz"] + "MHz"
            digest(sweep.parent / (r["variant"] + "-" + freq) / ("NpcCore-" + freq) / "NpcCore.rpt")


def validate_steps():
    statuses = dict(line.split() for line in Path("progress").read_text().splitlines())
    groups = ("d4 d5 pa2 cov d7 d5mut d7mut d3mut restored e5 e5mut e4 d6 d8sta e6 "
              "phaseA phaseB bench isa mutations contracts timing switch returns grid replay lanes")
    for step in groups.split():
        check(statuses.get(step) == "PASS", step)
        digest(Path(step + ".log"))
    for step, marker in {
        "pa2": "42 PASS / 0 FAIL / 0 DEFERRED", "restored": "29 PASS / 0 FAIL",
        "cov": "46/46", "d3mut": "8 OK / 0 BAD", "d5mut": "6 OK / 0 BAD",
        "d7mut": "5 OK / 0 BAD", "e5mut": "9 OK / 0 BAD", "switch": "REBUILD_PASS",
        "mutations": "21 OK, 0 BAD", "e4": "T5–T9 checks passed",
    }.items():
        check(marker in Path(step + ".log").read_text(), (step, marker))
    for name in ("d8-phase-a/t0_commit.fst", "d8-phase-a/t0-edges.csv", "d8/edge_rv32e.bin",
                 "d8/edge_rv32e.elf", "d8/edge_rv32e_cov.json", "contracts/cases.json"):
        digest(ev / name)
    cases = json.loads((ev / "contracts/cases.json").read_text())
    check(len({x["case"] for x in cases}) == len(cases) == 40, "contracts")
    for case in cases:
        check(digest(ev / "contracts" / case["log"]) == case["log_sha256"], case)
    cov = json.loads((ev / "d8/edge_rv32e_cov.json").read_text())
    check(cov["regular_hit"] == 37 and cov["fence_hits"] and cov["ebreak_hits"]
          and not cov["m_ext_hits"] and len(cov["branches"]) == 6 and
          all(min(b.values()) > 0 for b in cov["branches"].values()), cov)

def validate_records():
    expected = json.loads(Path("tools/release-cases.json").read_text())
    check(len(expected) == 13, "incomplete release inventory")
    result = {}
    for name, baseline in expected.items():
        path = ev / name
        digest(path)
        subprocess.run(["python3", "tools/verdict.py", "summary", path, "--strict"], check=True)
        rows = [json.loads(line) for line in path.read_text().splitlines()]
        ids = sorted([r[k] for k in ("stage_task", "profile", "case", "status")] for r in rows)
        counts = Counter(r["status"] for r in rows)
        check(counts == baseline["counts"] and
              sha256(json.dumps(ids).encode()).hexdigest() == baseline["keys_sha256"], name)
        isa = "isa-suites" in name or "riscv-tests" in name
        for r in rows:
            version = deps[r["source"].split("/")[0]] if isa else rev
            check(r["revision"] == version, (name, r["case"], r["revision"]))
            log = Path(r["log_path"])
            check(log.resolve().is_relative_to(root) and log.is_file(), log)
            if r["status"] != "SKIP":
                digest(log)
            else:
                check(isa and r["reason"].strip(), r)
        result[name] = counts
    return result


def validate_workloads():
    train = {"000.hello", "102.queen", "106.qsort"}
    test = train | {"104.malloc", "105.bf", "202.llama2"}
    for stage, n in (("e6", 4), ("d8", 2)):
        paths = list((ev / stage / "bench").glob("archbench-*.json"))
        check(len(paths) == n, paths)
        for path in paths:
            digest(path)
            data = json.loads(path.read_text())
            names = test if data["dataset"] == "test" else train
            check({r["bench"] for r in data["results"]} == names and
                  data["count"] == data["passed"] == len(names), path)
            for row in data["results"]:
                check(row["rc"] == 0 and row["status"] == "PASS" and
                      len(row["image_sha256"]) == 64 and row["stats"]["cycles"] > 0, row)


if __name__ == "__main__":
    check(__debug__, "run without python -O")
    validate_build()
    validate_steps()
    validate_workloads()
    counts = validate_records()
    summary = dict(revision=rev, dependencies=deps, counts=counts)
    (ev / "audit.json").write_text(json.dumps(summary, indent=2) + "\n")
    digest(ev / "audit.json")
    lines = [f"{digest(path)}  {path}\n" for path in sorted(files)]
    Path("audit.sha256").write_text("".join(lines))
    subprocess.run(["sha256sum", "--quiet", "-c", "audit.sha256"], check=True)
    print(f"D8_T17_FINAL_AUDIT PASS revision={rev} files={len(lines)}")
