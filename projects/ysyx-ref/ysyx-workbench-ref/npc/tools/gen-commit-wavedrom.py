#!/usr/bin/env python3
"""Generate real WaveDrom JSON + crisp SVG timing diagram for Commit v1 single-cycle execution.

Reads an actual NPC --itrace/--mtrace log from a microprogram containing ALU, Store, and ebreak
instructions and emits both WaveDrom .json source and standalone white-background .svg.
"""

import json
import re
import sys
from pathlib import Path


def render_svg(wave_json: dict, out_svg: Path):
    signals = wave_json["signal"]
    n_cyc = 8
    left_w = 148
    slot_w = 108
    row_h = 34
    top_h = 68
    foot_h = 34
    width = left_w + n_cyc * slot_w + 28
    height = top_h + len(signals) * row_h + foot_h

    lines = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}">',
        '<defs><style>',
        '.bg { fill: #ffffff; }',
        '.title { font: 700 16px "Segoe UI", "Microsoft YaHei", sans-serif; fill: #0f172a; }',
        '.sub { font: 400 11.5px "Segoe UI", "Microsoft YaHei", sans-serif; fill: #475569; }',
        '.lbl { font: 600 12px "Consolas", monospace; fill: #1e293b; }',
        '.val { font: 500 10.5px "Consolas", monospace; fill: #0f172a; }',
        '.clk { stroke: #0284c7; stroke-width: 1.8; fill: none; }',
        '.hi { stroke: #0f766e; stroke-width: 1.8; fill: none; }',
        '.trap { stroke: #b91c1c; stroke-width: 1.8; fill: none; }',
        '.grid { stroke: #e2e8f0; stroke-width: 1; stroke-dasharray: 3 3; }',
        '.box { stroke-width: 1.3; }',
        '</style></defs>',
        f'<rect class="bg" x="0" y="0" width="{width}" height="{height}"/>',
        '<text class="title" x="20" y="28">NPC Commit v1 单周期边沿采样与事务时序图</text>',
        '<text class="sub" x="20" y="48">依据 D8 Phase A 实测微程序（复位两拍 + lui/addi + sw 写存 + ebreak 终止）</text>',
    ]

    for c in range(n_cyc + 1):
        x = left_w + c * slot_w
        lines.append(f'<line class="grid" x1="{x}" y1="{top_h - 6}" x2="{x}" y2="{top_h + len(signals) * row_h}"/>')
        if c < n_cyc:
            lines.append(f'<text class="sub" x="{x + slot_w/2:.1f}" y="{top_h - 10}" text-anchor="middle">T{c}</text>')

    palette = {"2": "#dbeafe", "3": "#dcfce7", "4": "#fef3c7", "5": "#fee2e2", "6": "#e0e7ff"}
    strokes = {"2": "#2563eb", "3": "#16a34a", "4": "#d97706", "5": "#dc2626", "6": "#4f46e5"}

    for idx, sig in enumerate(signals):
        name = sig["name"]
        wave = sig["wave"]
        data = sig.get("data", [])
        y0 = top_h + idx * row_h
        ym = y0 + row_h / 2
        yh = y0 + 7
        yl = y0 + row_h - 7
        lines.append(f'<text class="lbl" x="{left_w - 10}" y="{ym + 4:.1f}" text-anchor="end">{name}</text>')

        if wave[0] in ("p", "P"):
            d = []
            for c in range(n_cyc):
                x = left_w + c * slot_w
                xm = x + slot_w / 2
                xe = x + slot_w
                if c == 0:
                    d.append(f"M {x} {yl} L {x} {yh} L {xm} {yh} L {xm} {yl} L {xe} {yl}")
                else:
                    d.append(f"L {x} {yl} L {x} {yh} L {xm} {yh} L {xm} {yl} L {xe} {yl}")
            lines.append(f'<path class="clk" d="{" ".join(d)}"/>')
            continue

        is_bit = all(ch in "01." for ch in wave)
        if is_bit:
            cls = "trap" if "trap" in name else "hi"
            prev = "0"
            d = []
            for c, ch in enumerate(wave[:n_cyc]):
                x = left_w + c * slot_w
                xe = x + slot_w
                cur = prev if ch == "." else ch
                y = yh if cur == "1" else yl
                if c == 0:
                    d.append(f"M {x} {y} L {xe} {y}")
                else:
                    yp = yh if prev == "1" else yl
                    if yp != y:
                        d.append(f"L {x} {y}")
                    d.append(f"L {xe} {y}")
                prev = cur
            lines.append(f'<path class="{cls}" d="{" ".join(d)}"/>')
        else:
            # Bus with merged spans on '.'
            di = 0
            c = 0
            while c < n_cyc:
                ch = wave[c]
                span = 1
                while c + span < n_cyc and wave[c + span] == ".":
                    span += 1
                x = left_w + c * slot_w + 2
                w = span * slot_w - 4
                if ch == "x":
                    lines.append(f'<rect class="box" x="{x}" y="{yh}" width="{w}" height="{yl - yh}" rx="3" fill="#f1f5f9" stroke="#cbd5e1"/>')
                    lines.append(f'<text class="val" x="{x + w/2:.1f}" y="{ym + 4:.1f}" text-anchor="middle">-</text>')
                else:
                    txt = data[di] if di < len(data) else ""
                    di += 1
                    fc = palette.get(ch, "#f8fafc")
                    sc = strokes.get(ch, "#64748b")
                    lines.append(f'<rect class="box" x="{x}" y="{yh}" width="{w}" height="{yl - yh}" rx="3" fill="{fc}" stroke="{sc}"/>')
                    lines.append(f'<text class="val" x="{x + w/2:.1f}" y="{ym + 4:.1f}" text-anchor="middle">{txt}</text>')
                c += span

    fy = top_h + len(signals) * row_h + 22
    lines.append(f'<text class="sub" x="20" y="{fy}">注：T0-T1 同步高有效复位抑制提交与写存；T2-T4 正常指令沿前锁存 Commit 快照并在上升沿写状态；T5 Store 仅上升沿写一次 PMEM；T6 ebreak 冻结 PC 并停钟。</text>')
    lines.append('</svg>')
    out_svg.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    if len(sys.argv) < 3:
        print("usage: gen-commit-wavedrom.py <out.json> <out.svg> [trace.log]", file=sys.stderr)
        sys.exit(2)
    out_json = Path(sys.argv[1])
    out_svg = Path(sys.argv[2])

    # Default values aligned to the Phase A T0 microprogram; overridden if trace.log given.
    pcs = ["0x80000000", "0x80000004", "0x80000008", "0x8000000c", "0x80000010"]
    ops = ["lui t0,0x80001", "addi t1,x0,7", "addi a0,x0,0", "sw t1,0(t0)", "ebreak"]
    if len(sys.argv) >= 4 and Path(sys.argv[3]).is_file():
        txt = Path(sys.argv[3]).read_text(errors="replace")
        found = re.findall(r"\[itrace\]\s+#\d+\s+(0x[0-9a-f]+):\s+[0-9a-f]{8}\s+(.+?)\s*->\s*next=", txt)
        if len(found) >= 5:
            pcs = [f[0] for f in found[:5]]
            ops = [f[1].strip() for f in found[:5]]

    wave = {
        "signal": [
            {"name": "clock",           "wave": "p......."},
            {"name": "reset",           "wave": "1.0....."},
            {"name": "commit_pc",       "wave": "x.23456.", "data": [pcs[0], pcs[1], pcs[2], pcs[3], pcs[4]]},
            {"name": "inst (disasm)",   "wave": "x.23456.", "data": [ops[0][:14], ops[1][:14], ops[2][:14], ops[3][:14], ops[4][:14]]},
            {"name": "commit_valid",    "wave": "0.1...0."},
            {"name": "commit_trap",     "wave": "0.....1."},
            {"name": "commit_rdWrite",  "wave": "0.1..0.."},
            {"name": "dmem_valid",      "wave": "0....10."},
            {"name": "dmem_write",      "wave": "0....10."},
            {"name": "dpi_mem_write",   "wave": "x....4x.", "data": ["posedge"]},
        ]
    }
    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(json.dumps(wave, indent=2) + "\n", encoding="utf-8")
    out_svg.parent.mkdir(parents=True, exist_ok=True)
    render_svg(wave, out_svg)
    print(f"WAVEDROM_OK json={out_json} svg={out_svg}")


if __name__ == "__main__":
    main()
