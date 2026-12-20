#!/usr/bin/env python3
"""Pure-stdlib ArchBench runner & PPA metric aggregator (no parallel/numpy required).

Runs built ArchBench workloads on NPC (or native), records retired instructions I,
non-reset cycles C, CPI=C/I, host seconds H, throughput I/H, model seconds C/F,
and geometric mean across the selected dataset.
"""

import argparse
import json
import math
import os
import re
import subprocess
import sys
import time
from pathlib import Path


def parse_stats(out: str):
    m = re.search(
        r"STATS:\s+profile=(\S+)\s+retired=(\d+)\s+cycles=(\d+)\s+host_s=([0-9.]+)\s+"
        r"freq_hz=(\d+)\s+cpi=([0-9.]+)\s+inst_per_s=([0-9.]+)\s+model_s=([0-9.]+)",
        out,
    )
    if not m:
        return None
    return {
        "profile": m.group(1),
        "retired": int(m.group(2)),
        "cycles": int(m.group(3)),
        "host_s": float(m.group(4)),
        "freq_hz": int(m.group(5)),
        "cpi": float(m.group(6)),
        "inst_per_s": float(m.group(7)),
        "model_s": float(m.group(8)),
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arch", required=True, help="minirv-npc or riscv32e-npc")
    ap.add_argument("--dataset", default="test", choices=["test", "train"])
    ap.add_argument("--clock-mode", default="cycle", choices=["host", "cycle"])
    ap.add_argument("--freq-hz", type=int, default=100_000_000)
    ap.add_argument("--max-cycles", type=int, default=50_000_000)
    ap.add_argument("--timeout", type=int, default=120)
    ap.add_argument("--ref-so", default=None)
    ap.add_argument("--audit-script", default=None)
    ap.add_argument("--skip-build", action="store_true")
    ap.add_argument("--only", default="", help="comma-separated benchmark filter")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    wb = Path(os.environ["YSYX_HOME"])
    ab_dir = wb / "archbench"
    npc_bin = wb / "npc" / "build" / args.arch / "bin" / "npc-sim"
    if not ab_dir.is_dir():
        print(f"Missing {ab_dir}", file=sys.stderr)
        sys.exit(2)
    if not npc_bin.is_file():
        print(f"Missing {npc_bin}", file=sys.stderr)
        sys.exit(2)

    bench_root = ab_dir / "bench"
    if not bench_root.is_dir():
        # Check alternate layout
        bench_root = ab_dir
    benches = sorted(
        p for p in bench_root.iterdir()
        if p.is_dir() and (p / "Makefile").is_file() and re.match(r"^\d+\.", p.name)
    )
    if not benches:
        benches = sorted(p for p in ab_dir.rglob("Makefile") if re.match(r"^\d+\.", p.parent.name))
        benches = [p.parent for p in benches]
    if args.only:
        allow = set(args.only.split(","))
        benches = [b for b in benches if b.name in allow]

        if {b.name for b in benches} != allow:
            ap.error("requested benchmark missing")
    if not benches:
        ap.error("empty benchmark selection")
    results = []
    ratios = []
    import hashlib
    for b in benches:
        env = os.environ.copy()
        env["AM_HOME"] = str(wb / "abstract-machine")
        env["NEMU_HOME"] = str(wb / "nemu")
        env["NPC_HOME"] = str(wb / "npc")
        env["BENCH_HOME"] = str(ab_dir)
        t0 = time.monotonic()
        if not args.skip_build:
            br = subprocess.run(
                ["make", "-s", f"ARCH={args.arch}", f"mainargs={args.dataset}", "insert-arg"],
                cwd=str(b), env=env, capture_output=True, text=True, timeout=180,
            )
            if br.returncode != 0:
                results.append({
                    "bench": b.name, "status": "BUILD_FAIL", "rc": br.returncode,
                    "detail": (br.stderr or br.stdout).strip()[-300:],
                })
                print(f"  [BUILD_FAIL] {b.name}")
                continue
        bins = sorted((b / "build").glob(f"*-{args.arch}.bin"))
        elfs = sorted((b / "build").glob(f"*-{args.arch}.elf"))
        if not bins:
            results.append({"bench": b.name, "status": "NO_BIN"})
            print(f"  [NO_BIN] {b.name}")
            continue
        if len(bins) != 1 or len(elfs) != 1:
            raise RuntimeError(f"{b.name}: ambiguous or missing ELF/image")
        if args.audit_script and elfs and not args.skip_build:
            ar = subprocess.run(["python3", args.audit_script, str(elfs[0])], capture_output=True, text=True, timeout=60)
            if ar.returncode != 0:
                results.append({"bench": b.name, "status": "AUDIT_FAIL", "detail": (ar.stdout + ar.stderr).strip()[:300]})
                print(f"  [AUDIT_FAIL] {b.name}")
                continue
        bin_path = bins[0]
        cmd = [
            str(npc_bin), f"--profile={args.arch}", f"--img={bin_path}",
            f"--clock-mode={args.clock_mode}", f"--freq-hz={args.freq_hz}",
            f"--max-cycles={args.max_cycles}", "--uart-always-ready",
        ]
        if args.ref_so:
            cmd += ["--ref-mode=nemu", f"--ref-so={args.ref_so}"]
        try:
            rr = subprocess.run(cmd, capture_output=True, text=True, timeout=args.timeout)
            out = rr.stdout + rr.stderr
            stats = parse_stats(out)
            status = "PASS" if (rr.returncode == 0 and stats and "HIT GOOD TRAP" in out) else "FAIL"
            entry = {
                "bench": b.name,
                "dataset": args.dataset,
                "clock_mode": args.clock_mode,
                "freq_hz": args.freq_hz,
                "status": status,
                "rc": rr.returncode,
                "wall_s": round(time.monotonic() - t0, 3),
                "stats": stats,
                "image_sha256": hashlib.sha256(bin_path.read_bytes()).hexdigest(),
                "command": cmd,
                "tail": "\n".join(out.strip().splitlines()[-8:]),
            }
            if status == "PASS" and stats and stats["model_s"] > 0:
                # Score normalized as 1 / model_s (higher is faster) for geometric mean comparison
                entry["perf_index"] = 1.0 / stats["model_s"]
                ratios.append(entry["perf_index"])
            results.append(entry)
            msg = f"I={stats['retired']} C={stats['cycles']} H={stats['host_s']:.3f}s model={stats['model_s']:.6f}s" if stats else f"rc={rr.returncode}"
            print(f"  [{status}] {b.name} ({args.dataset}): {msg}")
        except subprocess.TimeoutExpired:
            results.append({
                "bench": b.name, "dataset": args.dataset,
                "status": "TIMEOUT", "timeout_s": args.timeout,
            })
            print(f"  [TIMEOUT] {b.name} ({args.dataset}) after {args.timeout}s")

    geomean = math.exp(sum(math.log(x) for x in ratios) / len(ratios)) if args.dataset == "train" and len(ratios) == len(benches) else None
    payload = {
        "arch": args.arch,
        "dataset": args.dataset,
        "clock_mode": args.clock_mode,
        "freq_hz": args.freq_hz,
        "count": len(results),
        "passed": sum(1 for r in results if r["status"] == "PASS"),
        "geomean_inv_model_s": geomean,
        "results": results,
    }
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(json.dumps(payload, indent=2))
    print(f"ARCHBENCH_DONE arch={args.arch} dataset={args.dataset} passed={payload['passed']}/{payload['count']} geomean={geomean}")
    if payload["passed"] != len(benches):
        sys.exit(1)


if __name__ == "__main__":
    main()
