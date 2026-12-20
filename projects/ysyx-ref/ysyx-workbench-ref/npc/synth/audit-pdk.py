#!/usr/bin/env python3
"""D6 T7: Audit ICsprout55 SC9T (HVT/SVT/LVT) CDL/LEF/Verilog and Nangate45 Liberty."""

import json
import os
import re
from pathlib import Path

YSTA = Path("/workspace/cache/d6-deps/yosys-sta")
ICS = YSTA / "pdk" / "icsprout55-meta"
NG45_LIB = YSTA / "pdk" / "nangate45" / "lib" / "Nangate45_typ.lib"
OUT = Path(os.environ.get("EVIDENCE_ROOT", "/workspace/cache/evidence")) / "d6/t7-pdk-audit.json"


def parse_icsprout_cell_list(vt: str):
    p = ICS / "IP" / "STD_cell" / f"ICsprout55_SC9T_BASIC_{vt}" / "cell_list" / f"ICsprout55_9T{vt}_basic.txt"
    if not p.is_file():
        return {"count": 0, "oai22": [], "dff": [], "filler": [], "drive_strengths_inv": []}
    lines = [ln.strip() for ln in p.read_text(errors="replace").splitlines() if ln.strip()]
    return {
        "count": len(lines),
        "oai22": [c for c in lines if "OAI22" in c.upper()],
        "dff": [c for c in lines if "DFF" in c.upper()][:15],
        "filler": [c for c in lines if "FILL" in c.upper()][:10],
        "drive_strengths_inv": [c for c in lines if c.upper().startswith("INV")][:12],
    }


def extract_cdl_subckt(vt: str, pattern: str):
    p = ICS / "IP" / "STD_cell" / f"ICsprout55_SC9T_BASIC_{vt}" / "cdl" / f"ICsprout55_9T{vt}_basic.cdl"
    if not p.is_file():
        return None
    txt = p.read_text(errors="replace")
    m = re.search(rf"(\.SUBCKT\s+\S*{pattern}\S*.*?\.ENDS)", txt, re.S | re.I)
    return m.group(1) if m else None


def extract_lef_macro(vt: str, name_pat: str):
    p = ICS / "IP" / "STD_cell" / f"ICsprout55_SC9T_BASIC_{vt}" / "lef" / f"ICsprout55_9T{vt}_basic.lef"
    if not p.is_file():
        return None
    txt = p.read_text(errors="replace")
    m = re.search(rf"(MACRO\s+(\S*{name_pat}\S*)\s.*?\n\s*END\s+\2\b)", txt, re.S | re.I)
    if not m:
        return None
    body = m.group(1)
    size_m = re.search(r"SIZE\s+([0-9.]+)\s+BY\s+([0-9.]+)\s*;", body)
    site_m = re.search(r"SITE\s+(\S+)\s*;", body)
    pins = re.findall(r"PIN\s+(\S+)", body)
    return {
        "macro": body.splitlines()[0].strip(),
        "size_um": [float(size_m.group(1)), float(size_m.group(2))] if size_m else None,
        "site": site_m.group(1) if site_m else None,
        "pins": pins,
    }


def extract_tech_lef():
    p = ICS / "prtech" / "techLEF" / "N551P6M.lef"
    if not p.is_file():
        return {}
    txt = p.read_text(errors="replace")
    layers = re.findall(r"LAYER\s+(\S+)\s*\n\s*TYPE\s+(\S+)\s*;", txt)
    sites = re.findall(r"SITE\s+(\S+).*?SIZE\s+([0-9.]+)\s+BY\s+([0-9.]+)\s*;", txt, re.S)
    return {
        "metal_layers": [n for n, t in layers if t == "ROUTING"],
        "cut_layers": [n for n, t in layers if t == "CUT"],
        "sites": [{"name": n, "w_um": float(w), "h_um": float(h)} for n, w, h in sites[:5]],
    }


def parse_ng45_lib():
    if not NG45_LIB.is_file():
        return {}
    txt = NG45_LIB.read_text(errors="replace")
    nom_p = re.search(r"nom_process\s*:\s*([0-9.]+)", txt)
    nom_v = re.search(r"nom_voltage\s*:\s*([0-9.]+)", txt)
    nom_t = re.search(r"nom_temperature\s*:\s*([0-9.]+)", txt)
    cells = re.findall(r"^\s*cell\s*\(([^)]+)\)", txt, re.M)
    oai = re.search(r"cell\s*\(OAI22_X1\)\s*\{(.*?)\n  cell\s*\(", txt, re.S)
    oai_area = re.search(r"area\s*:\s*([0-9.]+)", oai.group(1)) if oai else None
    oai_fn = re.search(r'function\s*:\s*"([^"]+)"', oai.group(1)) if oai else None
    return {
        "process": nom_p.group(1) if nom_p else None,
        "voltage_v": nom_v.group(1) if nom_v else None,
        "temp_c": nom_t.group(1) if nom_t else None,
        "cell_count": len(cells),
        "oai22_x1_area_um2": float(oai_area.group(1)) if oai_area else None,
        "oai22_x1_func": oai_fn.group(1) if oai_fn else None,
    }


def main():
    report = {
        "icsprout55": {
            "tech_lef": extract_tech_lef(),
            "vt_libraries": {vt: parse_icsprout_cell_list(vt) for vt in ("HVT", "SVT", "LVT")},
            "oai22_svt_cdl": extract_cdl_subckt("SVT", "OAI22"),
            "oai22_svt_lef": extract_lef_macro("SVT", "OAI22"),
            "dff_svt_cdl_head": (extract_cdl_subckt("SVT", "DFF") or "")[:900],
            "dff_svt_lef": extract_lef_macro("SVT", "DFF"),
        },
        "nangate45_typical": parse_ng45_lib(),
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(report, indent=2))
    print(f"PDK_AUDIT_OK -> {OUT}")
    print("  ICsprout55 metals:", report["icsprout55"]["tech_lef"].get("metal_layers"))
    print("  ICsprout55 sites:", report["icsprout55"]["tech_lef"].get("sites"))
    for vt, info in report["icsprout55"]["vt_libraries"].items():
        print(f"  ICsprout55 {vt}: cells={info['count']} OAI22={info['oai22'][:4]}")
    print("  ICsprout55 OAI22 LEF:", report["icsprout55"]["oai22_svt_lef"])
    print("  Nangate45:", report["nangate45_typical"])


if __name__ == "__main__":
    main()
