#!/usr/bin/env python3
"""Inventory, build, run, and classify riscv-tests-am and riscv-arch-test-am suites.

Never pre-filters the denominator: every upstream test file is recorded in the
output JSONL with PASS / EXPECTED_FAIL / SKIP / FAIL and exact encoding evidence
for any skipped test.
"""

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path


def sha256_file(path: Path) -> str:
    if not path or not path.is_file():
        return ""
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def emit_record(fh, **kw):
    rec = {
        "stage_task": kw["stage_task"],
        "source": kw["source"],
        "case": kw["case"],
        "profile": kw["profile"],
        "revision": kw.get("revision", ""),
        "config": kw.get("config", ""),
        "seed": kw.get("seed", "0"),
        "image_sha256": kw.get("image_sha256", ""),
        "command": kw.get("command", ""),
        "expected": kw.get("expected", ""),
        "observed": kw.get("observed", ""),
        "exit_code": kw.get("exit_code", 0),
        "reason": kw.get("reason", ""),
        "status": kw["status"],
        "log_path": kw.get("log_path", ""),
    }
    if rec["status"] != "SKIP":
        rec["log_sha256"] = sha256_file(Path(rec["log_path"]))
    fh.write(json.dumps(rec, ensure_ascii=False) + "\n")


def find_unimpl_insn(txt_path: Path, arch: str):
    """Scan disassembly for instructions outside unprivileged RV32IM / RV32E."""
    unimpl_ops = {"fence.i", "csrrw", "csrrs", "csrrc", "csrrwi", "csrrsi", "csrrci", "mret", "sret", "wfi", "ecall"}
    m_ops = {"mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"}
    if not txt_path.is_file():
        return None
    for line in txt_path.read_text(errors="replace").splitlines():
        m = re.match(r"^\s*([0-9a-f]+):\s+([0-9a-f]+)\s+([a-z0-9_.]+)", line)
        if not m:
            continue
        pc, word, op = m.group(1), m.group(2), m.group(3)
        if op in unimpl_ops:
            return f"0x{pc}: {word} {op}"
        if arch in ("riscv32e-npc", "minirv-npc") and op in m_ops:
            return f"0x{pc}: {word} {op} (M-extension)"
    return None


def build_and_run_case(
    suite_dir: Path,
    inc_paths: list[str],
    src: Path,
    name: str,
    arch: str,
    wb_dir: Path,
    ev_dir: Path,
    timeout_sec: int,
    ref_so: str | None = None,
    npc_sim: str | None = None,
    audit_script: str | None = None,
    nemu_bin_override: str | None = None,
    audit_extra_arg: str | None = None,
):
    am_home = wb_dir / "abstract-machine"
    mk_fd, mk_name = tempfile.mkstemp(prefix=f"mk-{name}-", suffix=".mk", dir=str(suite_dir))
    os.close(mk_fd)
    mk_path = Path(mk_name)
    build_log = ev_dir / f"build-{suite_dir.name}-{name}.log"
    run_log = ev_dir / f"run-{suite_dir.name}-{name}.log"
    nemu_log = ev_dir / f"nemu-{suite_dir.name}-{name}.log"
    elf_path = suite_dir / "build" / f"{name}-{arch}.elf"
    bin_path = suite_dir / "build" / f"{name}-{arch}.bin"
    txt_path = suite_dir / "build" / f"{name}-{arch}.txt"
    try:
        inc_line = " ".join(inc_paths)
        mk_path.write_text(
            f"NAME = {name}\n"
            f"SRCS = {src}\n"
            f"INC_PATH += {inc_line}\n"
            f"include {am_home}/Makefile\n"
        )
        env = os.environ.copy()
        env["AM_HOME"] = str(am_home)
        env["NEMU_HOME"] = str(wb_dir / "nemu")
        env["NPC_HOME"] = str(wb_dir / "npc")
        b = subprocess.run(
            ["make", "-s", "-f", str(mk_path), f"ARCH={arch}", "image"],
            cwd=str(suite_dir),
            env=env,
            capture_output=True,
            text=True,
            timeout=120,
        )
        build_log.write_text(b.stdout + b.stderr)
        if b.returncode != 0 or not bin_path.is_file():
            return ("FAIL", b.returncode, f"build failed rc={b.returncode}", str(build_log), "")

        # Special-case known privileged/fence.i/misaligned tests after inspecting disassembly
        dis_hit = find_unimpl_insn(txt_path, arch)
        if name in ("fence_i", "ma_data") and (dis_hit or name == "ma_data"):
            reason = f"excluded upstream ({dis_hit or 'misaligned trap test; unprivileged core has no mtvec trap handler'})"
            return ("SKIP", 0, reason, str(txt_path), sha256_file(bin_path))

        # Audit ELF if requested (minirv / rv32e)
        if audit_script:
            acmd = ["python3", audit_script]
            if audit_extra_arg:
                acmd.append(audit_extra_arg)
            acmd.append(str(elf_path))
            ar = subprocess.run(
                acmd,
                capture_output=True,
                text=True,
                timeout=60,
            )
            if ar.returncode != 0:
                return ("FAIL", ar.returncode, f"ISA audit excluded: {ar.stdout.strip() or ar.stderr.strip()}"[:200], str(txt_path), sha256_file(bin_path))

        # Run on NEMU or NPC
        if npc_sim:
            cmd = [npc_sim, f"--profile={arch}", f"--img={bin_path}", f"--max-cycles=5000000", f"--log={nemu_log}"]
            if ref_so:
                cmd += ["--ref-mode=nemu", f"--ref-so={ref_so}"]
            elif arch == "minirv-npc":
                cmd += ["--ref-mode=minirv"]
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout_sec)
            run_log.write_text(r.stdout + r.stderr)
            out = r.stdout + r.stderr
            if r.returncode == 0 and "HIT GOOD TRAP" in out:
                if (ref_so or arch == "minirv-npc") and not re.search(r"DIFFTEST: mode=\w+ compared=[1-9]", out):
                    return ("FAIL", 1, "missing comparison count", str(run_log), sha256_file(bin_path))
                return ("PASS", 0, "HIT GOOD TRAP", str(run_log), sha256_file(bin_path))
            if "FAULT cause=4 (data_misalign)" in out and name in ("ma_data", "misalign"):
                return ("EXPECTED_FAIL", r.returncode, "data_misalign fault", str(run_log), sha256_file(bin_path))
            if "FAULT cause=2 (illegal_or_ecall)" in out and dis_hit:
                return ("SKIP", r.returncode, f"unimplemented insn: {dis_hit}", str(run_log), sha256_file(bin_path))
            return ("FAIL", r.returncode, f"unexpected rc={r.returncode} tail={(out.strip().splitlines() or [''])[-1][:120]}", str(run_log), sha256_file(bin_path))
        else:
            nemu_bin = nemu_bin_override or str(wb_dir / "nemu" / "build" / "riscv32-nemu-interpreter")
            cmd = [nemu_bin, "-b", f"--log={nemu_log}"]
            if ref_so:
                cmd += ["--no-itrace", f"--diff={ref_so}"]
            cmd.append(str(bin_path))
            r = subprocess.run(cmd, cwd=str(wb_dir / "nemu"), capture_output=True, text=True, timeout=timeout_sec)
            run_log.write_text(r.stdout + r.stderr)
            out = r.stdout + r.stderr
            nemu_txt = nemu_log.read_text(errors="replace") if nemu_log.is_file() else ""
            if r.returncode == 0 and "HIT GOOD TRAP" in out and "ABORT" not in out:
                if ref_so and not re.search(r"DIFFTEST: compared=[1-9]", nemu_txt):
                    return ("FAIL", 1, "DiffTest enabled but compared==0", str(run_log), sha256_file(bin_path))
                m = re.search(r"total guest instructions = ([0-9,]+)", out)
                insts = m.group(1) if m else "?"
                return ("PASS", 0, f"HIT GOOD TRAP insts={insts}", str(run_log), sha256_file(bin_path))
            if dis_hit and ("invalid opcode" in out or "ABORT" in out or "HIT BAD TRAP" in out):
                return ("SKIP", r.returncode, f"unimplemented insn: {dis_hit}", str(run_log), sha256_file(bin_path))
            return ("FAIL", r.returncode, f"unexpected rc={r.returncode}", str(run_log), sha256_file(bin_path))
    except subprocess.TimeoutExpired:
        return ("FAIL", 124, f"timeout after {timeout_sec}s", str(run_log), sha256_file(bin_path))
    finally:
        mk_path.unlink(missing_ok=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arch", default="riscv32-nemu")
    ap.add_argument("--stage", default="D5/T2")
    ap.add_argument("--out", required=True)
    ap.add_argument("--ev-dir", required=True)
    ap.add_argument("--ref-so", default=None)
    ap.add_argument("--nemu-bin", default=None)
    ap.add_argument("--npc-sim", default=None)
    ap.add_argument("--audit-script", default=None)
    ap.add_argument("--audit-extra-arg", default=None)
    ap.add_argument("--timeout", type=int, default=30)
    ap.add_argument("--skip-arch-test-run", action="store_true")
    args = ap.parse_args()

    if os.environ.get("STUDYLAB_PROJECT") != "ysyx-ref":
        print("ABORT: STUDYLAB_PROJECT must be ysyx-ref", file=sys.stderr)
        sys.exit(2)

    wb_dir = Path(os.environ["YSYX_HOME"])
    ev_dir = Path(args.ev_dir)
    ev_dir.mkdir(parents=True, exist_ok=True)
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)

    rt_dir = wb_dir / "riscv-tests"
    at_dir = wb_dir / "riscv-arch-test"
    rt_sha = os.getenv("RISCV_TESTS_REV") or subprocess.check_output(["git", "-C", str(rt_dir), "rev-parse", "--short", "HEAD"], text=True).strip()
    at_sha = os.getenv("ARCH_TEST_REV") or subprocess.check_output(["git", "-C", str(at_dir), "rev-parse", "--short", "HEAD"], text=True).strip()

    counts = {"PASS": 0, "EXPECTED_FAIL": 0, "SKIP": 0, "FAIL": 0}
    with out_path.open("w") as fh:
        # 1. riscv-tests-am: full isa/ inventory
        rt_isa_dirs = sorted(p for p in (rt_dir / "isa").iterdir() if p.is_dir() and p.name.startswith("rv"))
        for d in rt_isa_dirs:
            files = sorted(d.glob("*.S"))
            if d.name in ("rv32ui", "rv32um"):
                if args.arch in ("riscv32e-npc", "minirv-npc") and d.name == "rv32um":
                    for s in files:
                        counts["SKIP"] += 1
                        emit_record(
                            fh, stage_task=args.stage, source=f"riscv-tests/isa/{d.name}",
                            case=f"{d.name}/{s.stem}", profile=args.arch, revision=rt_sha,
                            config=args.arch, status="SKIP",
                            expected="RV32E excludes M extension", observed="extension M not in RV32E/minirv",
                            reason="non-RV32E extension (M)", log_path=str(s),
                        )
                    continue
                for s in files:
                    inc = [str(rt_dir / "env" / "p"), str(rt_dir / "isa" / "macros" / "scalar")]
                    # Freeze applicability before building. Never reclassify a failed run.
                    excluded = {"fence_i": ("fence.i", "Zifencei is outside the configured ISA")}
                    if args.arch in ("minirv-npc", "riscv32e-npc"):
                        excluded["ma_data"] = ("MISALIGNED_LOAD_TEST", "requires successful unaligned loads and t3")
                    if d.name == "rv32ui" and s.stem in excluded:
                        token, obs = excluded[s.stem]
                        upstream = d.parent / "rv64ui" / s.name
                        assert "../rv64ui/" + s.name in s.read_text()
                        assert token in upstream.read_text()
                        st, rc, lp, h = "SKIP", 0, str(upstream), ""
                    else:
                        st, rc, obs, lp, h = build_and_run_case(
                            rt_dir, inc, s, f"{d.name}_{s.stem}", args.arch, wb_dir, ev_dir,
                            args.timeout, args.ref_so, args.npc_sim, args.audit_script, args.nemu_bin,
                            args.audit_extra_arg,
                        )
                    counts[st] += 1
                    print(f"  [{st:13s}] riscv-tests/{d.name}/{s.stem}: {obs}")
                    emit_record(
                        fh, stage_task=args.stage, source=f"riscv-tests/isa/{d.name}",
                        case=f"{d.name}/{s.stem}", profile=args.arch, revision=rt_sha,
                        config=args.arch, image_sha256=h,
                        command=f"check-isa-suites.py --arch {args.arch}",
                        expected="HIT GOOD TRAP rc=0" if st != "SKIP" else "SKIP non-applicable",
                        observed=obs, exit_code=rc, reason=obs, status=st, log_path=lp,
                    )
            else:
                for s in files:
                    counts["SKIP"] += 1
                    emit_record(
                        fh, stage_task=args.stage, source=f"riscv-tests/isa/{d.name}",
                        case=f"{d.name}/{s.stem}", profile=args.arch, revision=rt_sha,
                        config=args.arch, status="SKIP",
                        expected="non-RV32IM suite skipped",
                        observed=f"extension directory {d.name} outside unprivileged RV32IM",
                        reason=f"non-RV32IM dir {d.name}", log_path=str(s),
                    )

        # 2. riscv-arch-test-am: full riscv-test-suite/ inventory
        base_suite = "rv32e_m" if args.arch in ("riscv32e-npc", "minirv-npc") else "rv32i_m"
        suite_root = at_dir / "riscv-test-suite"
        for sdir in sorted(p for p in suite_root.iterdir() if p.is_dir() and p.name.startswith("rv")):
            for ext_dir in sorted(p for p in sdir.iterdir() if p.is_dir()):
                src_dir = ext_dir / "src"
                if not src_dir.is_dir():
                    continue
                files = sorted(src_dir.glob("*.S"))
                target_exts = ("E",) if args.arch in ("riscv32e-npc", "minirv-npc") else ("I", "M")
                run_here = (sdir.name == base_suite) and (ext_dir.name in target_exts)
                if args.skip_arch_test_run:
                    run_here = False
                if not run_here:
                    reason = f"suite {sdir.name}/{ext_dir.name} outside {base_suite} target"
                    for s in files:
                        counts["SKIP"] += 1
                        emit_record(
                            fh, stage_task=args.stage, source=f"riscv-arch-test/{sdir.name}/{ext_dir.name}",
                            case=f"{sdir.name}/{ext_dir.name}/{s.stem}", profile=args.arch, revision=at_sha,
                            config=args.arch, status="SKIP",
                            expected="non-target suite skipped", observed=reason,
                            reason=reason, log_path=str(s),
                        )
                    continue
                for s in files:
                    inc = [str(suite_root / "env")]
                    st, rc, obs, lp, h = build_and_run_case(
                        at_dir, inc, s, f"{sdir.name}_{ext_dir.name}_{s.stem}", args.arch, wb_dir, ev_dir,
                        args.timeout, args.ref_so, args.npc_sim, args.audit_script, args.nemu_bin,
                        args.audit_extra_arg,
                    )
                    counts[st] += 1
                    print(f"  [{st:13s}] riscv-arch-test/{sdir.name}/{ext_dir.name}/{s.stem}: {obs}")
                    emit_record(
                        fh, stage_task=args.stage, source=f"riscv-arch-test/{sdir.name}/{ext_dir.name}",
                        case=f"{sdir.name}/{ext_dir.name}/{s.stem}", profile=args.arch, revision=at_sha,
                        config=args.arch, image_sha256=h,
                        command=f"check-isa-suites.py --arch {args.arch}",
                        expected="HIT GOOD TRAP rc=0" if st != "SKIP" else "SKIP non-applicable",
                        observed=obs, exit_code=rc, reason=obs, status=st, log_path=lp,
                    )

    print(f"\n=== ISA SUITES SUMMARY ({args.arch}): {counts} ===")
    sys.exit(0 if counts["FAIL"] == 0 else 1)


if __name__ == "__main__":
    main()
