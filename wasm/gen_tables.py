#!/usr/bin/env python3
"""Extract exact unit, prefix, dimension, and symbol tables from fallback.typ/math-once.typ into wasm/src/tables.rs."""

import math
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "src/fallback.typ"
if not SOURCE.exists():
    SOURCE = ROOT / "fallback.typ"
if not SOURCE.exists():
    SOURCE = ROOT / "math-once.typ"
OUT = ROOT / "wasm/src/tables.rs"


def eval_num(expr: str) -> float:
    expr = expr.strip().replace("calc.pi", "math.pi").replace("calc.pow", "pow")
    return float(eval(expr, {"__builtins__": {}, "math": math, "pow": pow}))


def parse_dims(s: str):
    parts = [int(x.strip()) for x in s.strip("() ").split(",")]
    assert len(parts) == 9, f"bad dims: {s}"
    return tuple(parts)


def rust_str(s: str) -> str:
    out = ['"']
    for ch in s:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\t":
            out.append("\\t")
        elif ch == "\r":
            out.append("\\r")
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def main():
    text = SOURCE.read_text(encoding="utf-8")
    lines = text.splitlines()

    units = {}

    # 1. Parse initial `let units = (...)` block
    in_units = False
    for line in lines:
        if line.strip() == "let units = (":
            in_units = True
            continue
        if in_units:
            if line.strip() == ")":
                break
            m = re.match(r'\s*([A-Za-z0-9_]+):\s*\(scale:\s*([^,]+),\s*dims:\s*(\([^)]+\))\)', line)
            if m:
                name, scale_s, dims_s = m.groups()
                units[name] = (eval_num(scale_s), 0.0, parse_dims(dims_s))

    # 2. Aliases immediately after `units`
    for alias, target in [
        ("Ω", "ohm"), ("°", "deg"), ("degree", "deg"), ("degrees", "deg"),
        ("meter", "m"), ("metre", "m"), ("µm", "um"), ("μm", "um"),
        ("l", "L"), ("sec", "s"), ("hr", "h"),
    ]:
        units[alias] = units[target]

    # 3. Parse `let qalc-unit-definitions = (...)`
    in_qalc = False
    for line in lines:
        if line.strip() == "let qalc-unit-definitions = (":
            in_qalc = True
            continue
        if in_qalc:
            if line.strip() == ")":
                break
            m_names = re.search(r'names:\s*\(([^)]+)\)', line)
            m_scale = re.search(r'scale:\s*([^,]+),', line)
            m_dims = re.search(r'dims:\s*(\([^)]+\))', line)
            m_off = re.search(r'offset:\s*([^,)]+)', line)
            if m_names and m_scale and m_dims:
                names = re.findall(r'"([^"]+)"', m_names.group(1))
                scale = eval_num(m_scale.group(1))
                offset = eval_num(m_off.group(1)) if m_off else 0.0
                dims = parse_dims(m_dims.group(1))
                for n in names:
                    units[n] = (scale, offset, dims)

    # 4. Compatibility overrides after qalc loop
    units["t"] = units["tonne"]
    units["kn"] = units["knot"]
    units["Nm"] = (1.0, 0.0, (2, 1, -2, 0, 0, 0, 0, 0, 0))
    units["Ncm"] = (0.01, 0.0, (2, 1, -2, 0, 0, 0, 0, 0, 0))
    units["Nmm"] = (0.001, 0.0, (2, 1, -2, 0, 0, 0, 0, 0, 0))
    units["Wh"] = (3600.0, 0.0, (2, 1, -2, 0, 0, 0, 0, 0, 0))
    for n in ("degree", "degrees", "deg", "°"):
        units[n] = (math.pi / 180.0, 0.0, (0, 0, 0, 0, 0, 0, 0, 0, 0))
    for n in ("arcminute", "arcmin"):
        units[n] = (math.pi / 10800.0, 0.0, (0, 0, 0, 0, 0, 0, 0, 0, 0))
    for n in ("arcsecond", "arcsec"):
        units[n] = (math.pi / 648000.0, 0.0, (0, 0, 0, 0, 0, 0, 0, 0, 0))
    for n in ("gradian", "gra", "gon"):
        units[n] = (math.pi / 200.0, 0.0, (0, 0, 0, 0, 0, 0, 0, 0, 0))
    for n in ("turn", "tr", "pla", "rev", "revolution", "cyc", "cycle"):
        units[n] = (2.0 * math.pi, 0.0, (0, 0, 0, 0, 0, 0, 0, 0, 0))
    units["rpm"] = (2.0 * math.pi / 60.0, 0.0, (0, 0, -1, 0, 0, 0, 0, 0, 0))

    prefixable_names = [
        "m", "g", "s", "A", "K", "mol", "cd", "rad", "sr", "Hz", "N", "Nm",
        "Pa", "J", "W", "C", "V", "F", "ohm", "S", "Wb", "T", "H",
        "lm", "lx", "Bq", "Gy", "Sv", "kat", "L", "l", "Wh", "eV", "Ω",
        "bit", "B", "byte", "bar", "cal", "Da", "barn", "Ci",
    ]
    binary_prefixable_names = ["bit", "B", "byte", "o", "octet"]

    # 5. Parse variable-symbols
    var_syms = []
    in_vs = False
    for line in lines:
        if line.strip() == "let variable-symbols = (":
            in_vs = True
            continue
        if in_vs:
            if line.strip() == ")":
                break
            m = re.match(r'\s*([A-Za-z]+):\s*"([^"]+)",', line)
            if m:
                var_syms.append((m.group(1), m.group(2)))

    # 6. Parse typst symbol catalog from `let data = "..."`
    m_sym = re.search(r'let load-typst-symbols\(\) = \{\s*let data = "((?:[^"\\]|\\.)*)"', text, re.S)
    assert m_sym, "could not find load-typst-symbols data"
    raw_sym = m_sym.group(1)
    # Unescape Typst string escapes (\n, \t, \", \\, \u{...})
    def unescape_typst(s: str) -> str:
        out = []
        i = 0
        n = len(s)
        while i < n:
            if s[i] == "\\" and i + 1 < n:
                c = s[i + 1]
                if c == "n": out.append("\n"); i += 2
                elif c == "t": out.append("\t"); i += 2
                elif c == '"': out.append('"'); i += 2
                elif c == "\\": out.append("\\"); i += 2
                elif c == "u" and i + 2 < n and s[i + 2] == "{":
                    end = s.index("}", i + 3)
                    out.append(chr(int(s[i + 3:end], 16)))
                    i = end + 1
                else:
                    out.append(c); i += 2
            else:
                out.append(s[i]); i += 1
        return "".join(out)

    sym_pairs = []
    for entry in unescape_typst(raw_sym).split("\n"):
        if "\t" in entry:
            k, v = entry.split("\t", 1)
            sym_pairs.append((k, v))

    # Emit Rust tables.rs sorted by UTF-8 byte order (Rust `str::cmp`)
    sorted_units = sorted(units.items(), key=lambda kv: kv[0])
    sorted_prefixable = sorted([(k, units[k]) for k in prefixable_names if units[k][1] == 0.0], key=lambda kv: kv[0])
    sorted_bin_prefixable = sorted([(k, units[k]) for k in binary_prefixable_names], key=lambda kv: kv[0])
    sorted_vs_by_name = sorted(var_syms, key=lambda kv: kv[0])
    sorted_vs_by_val = sorted([(v, k) for k, v in var_syms], key=lambda kv: kv[0])
    sorted_sym_names = sorted(k for k, _ in sym_pairs)

    out = []
    out.append("// Auto-generated from math-once.typ by wasm/gen_tables.py. Do not edit by hand.\n")
    out.append("#[derive(Clone, Copy, Debug, PartialEq)]\n")
    out.append("pub struct UnitDef {\n    pub name: &'static str,\n    pub scale: f64,\n    pub offset: f64,\n    pub dims: [i8; 9],\n}\n\n")

    def emit_unit_array(const_name, items):
        out.append(f"pub const {const_name}: &[UnitDef] = &[\n")
        for name, (scale, offset, dims) in items:
            d_str = ", ".join(str(x) for x in dims)
            out.append(f"    UnitDef {{ name: {rust_str(name)}, scale: {scale!r}_f64, offset: {offset!r}_f64, dims: [{d_str}] }},\n")
        out.append("];\n\n")

    emit_unit_array("BASE_UNITS", sorted_units)
    emit_unit_array("PREFIXABLE_UNITS", sorted_prefixable)
    emit_unit_array("BINARY_PREFIXABLE_UNITS", sorted_bin_prefixable)

    out.append("pub const VAR_SYMBOLS_BY_NAME: &[(&str, &str)] = &[\n")
    for k, v in sorted_vs_by_name:
        out.append(f"    ({rust_str(k)}, {rust_str(v)}),\n")
    out.append("];\n\n")

    out.append("pub const VAR_SYMBOLS_BY_VAL: &[(&str, &str)] = &[\n")
    for v, k in sorted_vs_by_val:
        out.append(f"    ({rust_str(v)}, {rust_str(k)}),\n")
    out.append("];\n\n")

    out.append("pub const TYPST_SYMBOL_NAMES: &[&str] = &[\n")
    for k in sorted_sym_names:
        out.append(f"    {rust_str(k)},\n")
    out.append("];\n")

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text("".join(out), encoding="utf-8")
    print(f"Wrote {OUT}: {len(sorted_units)} base units, {len(sorted_prefixable)} prefixable, {len(sorted_vs_by_name)} var symbols, {len(sorted_sym_names)} typst symbols")


if __name__ == "__main__":
    main()
