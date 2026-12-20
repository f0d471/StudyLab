#!/usr/bin/env python3
"""Cross-check externally visible contracts using raw RV32 words and independent seeds."""
import hashlib
import json
import os
import random
import re
import struct
import subprocess
from pathlib import Path

root = Path(os.environ["YSYX_HOME"])
out = Path(os.environ["EVIDENCE_ROOT"]) / "contracts"
out.mkdir(parents=True, exist_ok=True)
nemu = root / "nemu/build/riscv32-nemu-interpreter"
sim = root / "npc/build/riscv32e-npc/bin/npc-sim"
ref = root / "nemu/build-so/riscv32-nemu-interpreter-so"
cap = root / "nemu/tools/capstone/repo/libcapstone.so.5"
profile = "--profile=riscv32e-npc"
diff = ["--ref-mode=nemu", f"--ref-so={ref}"]
verdict = root / "tools/verdict.py"
results = []


def image(name, words):
    path = out / (name + ".bin")
    path.write_bytes(struct.pack("<%dI" % len(words), *words))
    return path


def run(name, cmd, rc, marker, stdin="", img=None):
    p = subprocess.run(cmd, input=stdin, cwd=nemu.parents[1], text=True, timeout=60,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log = out / (name + ".log")
    log.write_text(p.stdout)
    if p.returncode != rc or not re.search(marker, p.stdout):
        raise RuntimeError(f"{name}: expected {rc}/{marker}, got {p.returncode}, see {log}")
    results.append(dict(case=name, exit_code=rc, command=list(map(str, cmd)), stdin=stdin,
                        expected=marker, log=log.name, log_sha256=sha(log),
                        image_sha256=sha(img) if img else None))
    return p.stdout


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def stream(seed):
    # x15 is a stable scratch base, x1..x14 hold arbitrary values.
    r = random.Random(seed)
    words = [0x800107b7]
    for rd in range(1, 15):
        words.append(r.getrandbits(20) << 12 | rd << 7 | 0x37)
    for _ in range(2048):
        rd, a, b = r.randrange(15), r.randrange(15), r.randrange(15)
        op = r.choice([0x33, 0x13, 0x23, 3, 0x37, 0x17, 0x63])
        f = r.randrange(8)
        if op == 0x33:
            high = r.choice([0, 32]) if f in (0, 5) else 0
            word = high << 25 | b << 20 | a << 15 | f << 12 | rd << 7
        elif op == 0x13:
            imm = r.randrange(4096)
            if f in (1, 5):
                imm = (imm & 31) | (r.choice([0, 1024]) if f == 5 else 0)
            word = imm << 20 | a << 15 | f << 12 | rd << 7
        elif op in (3, 0x23):
            f = r.choice((0, 1, 2, 4, 5) if op == 3 else (0, 1, 2))
            off = r.randrange(32) & -(1 << (f & 3))
            word = 15 << 15 | f << 12
            word |= (off << 20 | rd << 7) if op == 3 else (b << 20 | off << 7)
        elif op == 0x63:
            # B+8 can only skip the following harmless ADDI, never the exit.
            f = r.choice((0, 1, 4, 5, 6, 7))
            words.extend([b << 20 | a << 15 | f << 12 | 4 << 7 | op, 0x00108093])
            continue
        else:
            word = r.getrandbits(20) << 12 | rd << 7
        words.append(word | op)
    return words + [0x513, 0x100073]


def main():
    assert os.environ["STUDYLAB_PROJECT"] == "ysyx-ref"
    for i, raw in enumerate((0xffffffff, 0, 0xdeadbeff)):
        bad = image(f"invalid{i}", [raw, 0])
        log = run(f"invalid{i}", [nemu, "-b", "--iringbuf", bad], 1, "ABORT", img=bad)
        assert "<undecodable>" in log
    good = image("good", [0x513, 0x100073])
    for i, expr in enumerate(("0 &&", "0 && (1 + )", "0 && (1", "0 && $bad", "0 && 4294967296",
                              "0 && (1/0)", "0 && *0x0", "0 && (1 && *0x0)")):
        for tag, cmd, rc, error in (("nemu", [nemu, good], 0, "Invalid expression"),
                                    ("npc", [sim, profile, "--sdb", good], 10, "Expression error")):
            log = run(f"{tag}-expr-{i}", cmd, rc, error if i < 5 else "0x00000000",
                      f"p {expr}\nq\n", good)
            assert (error in log) == (i < 5)
    run("profile", [sim, "--profile=minirv-npc", good], 2, "RTL/profile mismatch", img=good)
    for seed in (7, 42, 2607, 0xc0ffee):
        img = image(f"seed-{seed}", stream(seed))
        log = run(f"seed-{seed}", [sim, profile, img, *diff, "--max-cycles=4096"],
                  0, "HIT GOOD TRAP", img=img)
        n, hits, skips, stores = map(int, re.search(
            r"retired=(\d+).*compared=(\d+) skipped_mmio=(\d+) store_checks=(\d+)", log, re.S).groups())
        assert n == hits >= 2048 and skips == 0 and stores > 0
        print(seed, n, stores)
    for img, rc, marker in ((good, 0, "HIT GOOD TRAP"), (bad, 3, "FAULT cause=2")):
        variants = ([], ["--itrace", "--mtrace", f"--capstone={cap}"],
                    ["--fst=" + str(img.with_suffix(".fst"))], ["--sdb"], ["--watchpoint"])
        signatures = set()
        for i, variant in enumerate(variants):
            log = run(f"{img.stem}-observe-{i}", [sim, profile, img, "--print-digest", *variant],
                      rc, marker, "c\n", img)
            sig = re.findall(r"(?:uart_hash|RAM: hash|commit)=(0x[0-9a-f]+)", log)
            assert len(sig) == 3
            signatures.add(tuple(sig))
        assert len(signatures) == 1
    # A false success must be rejected at the same gate used by the audit.
    original = out.parent / "d4/results.jsonl"
    rows = list(map(json.loads, original.read_text().splitlines()))
    inv = out / "required.json"
    inv.write_text(json.dumps([[r[k] for k in ("stage_task", "profile", "case")] for r in rows]))
    trial = out / "trial.jsonl"
    for name, data in (("empty", []), ("partial", rows[:-1]), ("duplicate", rows + rows[:1]),
                       ("missing", [dict(rows[0], log_path=str(out/"absent")), *rows[1:]]),
                       ("fake", [dict(rows[0], status="EXPECTED_FAIL", exit_code=0), *rows[1:]]),
                       ("restored", rows)):
        trial.write_text("".join(json.dumps(r)+"\n" for r in data))
        ok = name == "restored"
        run(name, ["python3", verdict, "summary", trial, "--strict", "--inventory", inv],
            0 if ok else 1, "TOTAL=8" if ok else "ERROR|inventory mismatch")
    (out / "cases.json").write_text(json.dumps(results, indent=2))
    print(f"CONTRACTS PASS {len(results)}")


if __name__ == "__main__":
    main()
