#!/usr/bin/env python3
"""Emit and summarize 15-field machine-readable verification verdicts (JSONL)."""

import argparse
import hashlib
import json
import sys
import os
from pathlib import Path

REQUIRED_FIELDS = [
    "stage_task",
    "source",
    "case",
    "profile",
    "revision",
    "config",
    "seed",
    "image_sha256",
    "command",
    "expected",
    "observed",
    "exit_code",
    "reason",
    "status",
    "log_path",
]

VALID_STATUSES = {"PASS", "EXPECTED_FAIL", "FAIL", "SKIP", "BLOCKED", "DEFERRED"}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def cmd_emit(args: argparse.Namespace) -> int:
    if args.status not in VALID_STATUSES:
        print(f"ERROR: invalid status {args.status!r}", file=sys.stderr)
        return 2
    img_sha = args.image_sha256
    if args.image and not img_sha:
        p = Path(args.image)
        img_sha = sha256_file(p) if p.is_file() else "MISSING"
    record = {
        "stage_task": args.stage_task,
        "source": args.source,
        "case": args.case,
        "profile": args.profile,
        "revision": os.getenv("REF_REVISION", args.revision),
        "config": args.config,
        "seed": args.seed,
        "image_sha256": img_sha or "",
        "command": args.command,
        "expected": args.expected,
        "observed": args.observed,
        "exit_code": args.exit_code,
        "reason": args.reason,
        "status": args.status,
        "log_path": args.log_path,
        "log_sha256": sha256_file(args.log_path) if Path(args.log_path).is_file() else None,
    }
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    with open(out, "a", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(record, ensure_ascii=False) + "\n")
    return 0


def cmd_summary(args: argparse.Namespace) -> int:
    counts = {s: 0 for s in sorted(VALID_STATUSES)}
    total = 0
    bad_rows = []
    seen = set()
    for p_str in args.files:
        p = Path(p_str)
        if not p.is_file():
            print(f"ERROR: missing verdict file {p}", file=sys.stderr)
            return 2
        with open(p, "r", encoding="utf-8") as f:
            for lineno, line in enumerate(f, 1):
                line = line.strip()
                if not line:
                    continue
                rec = json.loads(line)
                missing = [k for k in REQUIRED_FIELDS if k not in rec]
                if missing:
                    print(f"ERROR: {p}:{lineno} missing fields {missing}", file=sys.stderr)
                    return 2
                st = rec["status"]
                if st not in VALID_STATUSES:
                    print(f"ERROR: {p}:{lineno} invalid status {st!r}", file=sys.stderr)
                    return 2
                key = (rec["stage_task"], rec["profile"], rec["case"])
                if args.strict:
                    log = Path(rec["log_path"])
                    invalid = (key in seen or rec["image_sha256"] == "MISSING"
                               or not rec["observed"] or not rec["expected"]
                               or not rec["revision"] or st == "DEFERRED")
                    if st != "SKIP":
                        invalid |= (not log.is_file() or not log.stat().st_size
                                    or sha256_file(log) != rec.get("log_sha256"))
                    elif not rec["reason"]:
                        invalid = True
                    if st == "EXPECTED_FAIL" and rec["exit_code"] == 0:
                        invalid = True
                    if invalid:
                        print(f"ERROR: invalid or stale evidence {p}:{lineno} {key}", file=sys.stderr)
                        return 1
                seen.add(key)
                counts[st] += 1
                total += 1
                if st in ("FAIL", "BLOCKED"):
                    bad_rows.append(rec)
    print(f"TOTAL={total} " + " ".join(f"{k}={v}" for k, v in counts.items()))
    if args.inventory:
        wanted = {tuple(x) for x in json.loads(Path(args.inventory).read_text())}
        if seen != wanted:
            print(f"inventory mismatch missing={wanted-seen} extra={seen-wanted}", file=sys.stderr)
            return 1
    if total == 0:
        print("ERROR: empty verdict set", file=sys.stderr)
        return 1
    if bad_rows and args.strict:
        for r in bad_rows[:20]:
            print(f"  [{r['status']}] {r['stage_task']} {r['case']}: {r['reason']}", file=sys.stderr)
        return 1
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="cmd", required=True)

    em = sub.add_parser("emit")
    em.add_argument("--out", required=True)
    em.add_argument("--stage-task", required=True)
    em.add_argument("--source", required=True)
    em.add_argument("--case", required=True)
    em.add_argument("--profile", required=True)
    em.add_argument("--revision", required=True)
    em.add_argument("--config", required=True)
    em.add_argument("--seed", default="0")
    em.add_argument("--image", default="")
    em.add_argument("--image-sha256", default="")
    em.add_argument("--command", required=True)
    em.add_argument("--expected", required=True)
    em.add_argument("--observed", required=True)
    em.add_argument("--exit-code", type=int, required=True)
    em.add_argument("--reason", default="")
    em.add_argument("--status", required=True)
    em.add_argument("--log-path", required=True)
    em.set_defaults(func=cmd_emit)

    sm = sub.add_parser("summary")
    sm.add_argument("files", nargs="+")
    sm.add_argument("--inventory")
    sm.add_argument("--strict", action="store_true")
    sm.set_defaults(func=cmd_summary)

    args = ap.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
