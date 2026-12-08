#!/usr/bin/env python3
"""Build math-once as a standalone single file (default) or a split Typst Universe package.

Usage:
  python3 tools/build.py                     # Build standalone root math-once.typ
  python3 tools/build.py --rebuild-wasm      # Recompile engine.wasm + boot.wasm first
  python3 tools/build.py --split dist/pkg    # Emit multi-file package for Typst Universe
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
LOADER_START = "// @MATH-ONCE-LOADER-START"
LOADER_END = "// @MATH-ONCE-LOADER-END"

FALLBACK_EXPORTS = (
    "_internal-builder",
    "calculation-builder",
    "calculate",
    "evaluate-code",
    "reset",
    "reset-variables",
    "reset-functions",
    "restore-units",
    "reset-unit-aliases",
    "unload",
    "rename-unit",
    "equation",
    "equation-outline",
    "number-labelled-equations",
    "text-unit",
    "matrix",
)

B85_ALPH = [chr(35 + d if d < 57 else 36 + d) for d in range(85)]


def b85_encode(data: bytes) -> str:
    out: list[str] = []
    n = len(data)
    i = 0
    while i + 4 <= n:
        v = (data[i] << 24) | (data[i + 1] << 16) | (data[i + 2] << 8) | data[i + 3]
        c4 = v % 85
        v //= 85
        c3 = v % 85
        v //= 85
        c2 = v % 85
        v //= 85
        c1 = v % 85
        v //= 85
        out.append(B85_ALPH[v] + B85_ALPH[c1] + B85_ALPH[c2] + B85_ALPH[c3] + B85_ALPH[c4])
        i += 4
    rem = n - i
    if rem:
        v = 0
        for k in range(rem):
            v = (v << 8) | data[i + k]
        v <<= (4 - rem) * 8
        cs = []
        for _ in range(5):
            cs.append(B85_ALPH[v % 85])
            v //= 85
        cs.reverse()
        out.append("".join(cs[: rem + 1]))
    return "".join(out)


def b85_decode(text: str) -> bytes:
    raw = text.encode("ascii")
    out = bytearray()
    n = len(raw)
    i = 0

    def val(c: int) -> int:
        return (c - 36) if c >= 93 else (c - 35)

    while i + 5 <= n:
        v = val(raw[i])
        v = v * 85 + val(raw[i + 1])
        v = v * 85 + val(raw[i + 2])
        v = v * 85 + val(raw[i + 3])
        v = v * 85 + val(raw[i + 4])
        out.extend(((v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF))
        i += 5
    rem = n - i
    if rem >= 2:
        v = 0
        for k in range(rem):
            v = v * 85 + val(raw[i + k])
        for _ in range(5 - rem):
            v = v * 85 + 84
        for shift in (24, 16, 8)[: rem - 1]:
            out.append((v >> shift) & 0xFF)
    return bytes(out)


def lzss_compress(data: bytes) -> bytes:
    out = bytearray(len(data).to_bytes(4, "little"))
    n = len(data)
    pos = 0
    ht: dict[bytes, list[int]] = {}
    while pos < n:
        fpos = len(out)
        out.append(0)
        flags = 0
        for bit in range(8):
            if pos >= n:
                break
            best_len = 0
            best_dist = 0
            best_gain = 0
            if pos + 3 <= n:
                h3 = data[pos : pos + 3]
                prevs = ht.get(h3)
                if prevs:
                    for p in reversed(prevs[-32:]):
                        dist = pos - p
                        if dist > 65536:
                            break
                        max_ml = min(273 if dist <= 4096 else 261, n - pos)
                        ml = 0
                        while ml < max_ml and data[p + ml] == data[pos + ml]:
                            ml += 1
                        if dist <= 4096 and ml >= 3:
                            cost = 2 if ml <= 17 else 3
                            gain = ml - cost
                        elif dist <= 65536 and ml >= 6:
                            cost = 5
                            gain = ml - cost
                        else:
                            continue
                        if gain > best_gain:
                            best_gain = gain
                            best_len = ml
                            best_dist = dist
                            if ml >= 256:
                                break
                if prevs is None:
                    ht[h3] = [pos]
                else:
                    prevs.append(pos)
                    if len(prevs) > 64:
                        del prevs[:32]
            if best_gain > 0:
                flags |= 1 << bit
                if best_dist <= 4096:
                    if best_len <= 17:
                        hval = ((best_dist - 1) << 4) | (best_len - 3)
                        out.append(hval & 0xFF)
                        out.append(hval >> 8)
                    elif best_dist == 4096:
                        # Avoid sentinel 0xffff collision when dist==4096 and nib==15.
                        out.extend((0xFF, 0xFF))
                        d1 = best_dist - 1
                        ml2 = min(best_len, 261)
                        out.extend((d1 & 0xFF, d1 >> 8, ml2 - 6))
                        best_len = ml2
                    else:
                        hval = ((best_dist - 1) << 4) | 15
                        out.extend((hval & 0xFF, hval >> 8, best_len - 18))
                else:
                    out.extend((0xFF, 0xFF))
                    d1 = best_dist - 1
                    out.extend((d1 & 0xFF, d1 >> 8, best_len - 6))
                for k in range(1, min(best_len, 8)):
                    if pos + k + 3 <= n:
                        ht.setdefault(data[pos + k : pos + k + 3], []).append(pos + k)
                pos += best_len
            else:
                out.append(data[pos])
                pos += 1
        out[fpos] = flags
    return bytes(out)


def lzss_decompress(comp: bytes) -> bytes:
    out_len = int.from_bytes(comp[:4], "little")
    out = bytearray()
    sp = 4
    ci = len(comp)
    while len(out) < out_len and sp < ci:
        flags = comp[sp]
        sp += 1
        for bit in range(8):
            if len(out) >= out_len or sp >= ci:
                break
            if (flags & (1 << bit)) == 0:
                out.append(comp[sp])
                sp += 1
            else:
                h = comp[sp] | (comp[sp + 1] << 8)
                sp += 2
                if h == 0xFFFF:
                    dist = (comp[sp] | (comp[sp + 1] << 8)) + 1
                    mlen = comp[sp + 2] + 6
                    sp += 3
                else:
                    nib = h & 0x0F
                    dist = (h >> 4) + 1
                    if nib < 15:
                        mlen = nib + 3
                    else:
                        mlen = comp[sp] + 18
                        sp += 1
                start = len(out) - dist
                for k in range(mlen):
                    out.append(out[start + k])
    return bytes(out)


def pack_payload(raw: bytes) -> str:
    comp = lzss_compress(raw)
    encoded = b85_encode(comp)
    if lzss_decompress(b85_decode(encoded)) != raw:
        raise RuntimeError("round-trip verification failed for packed payload")
    return encoded


def fallback_to_eval_code(source: str) -> str:
    target = 'let _wasm-eng = plugin("engine.wasm")'
    if target not in source:
        raise RuntimeError("src/fallback.typ is missing `let _wasm-eng = plugin(\"engine.wasm\")`")
    body = source.replace(target, "let _wasm-eng = _mo_wasm_eng", 1)
    # Convert top-level markup `#let ` bindings into code-mode `let ` bindings.
    body = re.sub(r"^#let ", "let ", body, flags=re.MULTILINE)
    if re.search(r"^#", body, flags=re.MULTILINE):
        raise RuntimeError("src/fallback.typ contains unexpected top-level `#` directive")
    exports = ",\n".join(f"  {name}: {name}" for name in FALLBACK_EXPORTS)
    return "{\n" + body + "\n(\n" + exports + ",\n)\n}"


def extract_wasm_from_bundle(bundle_path: Path, out_dir: Path) -> bool:
    if not bundle_path.is_file():
        return False
    text = bundle_path.read_text(encoding="utf-8")
    m_boot = re.search(r'#let _boot = plugin\(bytes\(json\(bytes\("(\[[^"]+\])"\)\)\)\)', text)
    m_eng = re.search(r'#let _eng = plugin\(_boot\.unpack\(bytes\("([^"]+)"\)\)\)', text)
    if not (m_boot and m_eng):
        return False
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "boot.wasm").write_bytes(bytes(json.loads(m_boot.group(1))))
    (out_dir / "engine.wasm").write_bytes(lzss_decompress(b85_decode(m_eng.group(1))))
    return True


def ensure_wasm(artifacts_dir: Path, rebuild: bool, reuse_only: bool) -> tuple[bytes, bytes]:
    engine_path = artifacts_dir / "engine.wasm"
    boot_path = artifacts_dir / "boot.wasm"
    if rebuild or not (engine_path.is_file() and boot_path.is_file()):
        if reuse_only and extract_wasm_from_bundle(ROOT / "math-once.typ", artifacts_dir):
            pass
        elif reuse_only:
            raise RuntimeError("cannot reuse WASM: build/wasm-artifacts/ missing and root math-once.typ has no embedded WASM")
        else:
            subprocess.run(["bash", str(ROOT / "wasm/build.sh"), str(artifacts_dir)], check=True)
    return engine_path.read_bytes(), boot_path.read_bytes()


def replace_loader(entry_src: str, loader_block: str) -> str:
    start = entry_src.index(LOADER_START)
    end = entry_src.index(LOADER_END, start) + len(LOADER_END)
    return entry_src[:start] + loader_block + entry_src[end:]


def build_single_file(output: Path, artifacts_dir: Path, rebuild: bool, reuse_only: bool) -> None:
    engine_bytes, boot_bytes = ensure_wasm(artifacts_dir, rebuild, reuse_only)
    entry_src = (ROOT / "src/entrypoint.typ").read_text(encoding="utf-8")
    fb_src = (ROOT / "src/fallback.typ").read_text(encoding="utf-8")
    fb_eval_bytes = fallback_to_eval_code(fb_src).encode("utf-8")

    boot_json = "[" + ",".join(str(b) for b in boot_bytes) + "]"
    eng_b85 = pack_payload(engine_bytes)
    fb_b85 = pack_payload(fb_eval_bytes)

    loader = "\n".join([
        "// Single-file bundle generated by `tools/build.py` from `src/` and `wasm/`.",
        "// Easy to copy as one file during development; before submitting to Typst",
        "// Universe, run `python3 tools/build.py --split <dir>` so `engine.wasm` and",
        "// `fallback.typ` are packaged as separate files.",
        f'#let _boot = plugin(bytes(json(bytes("{boot_json}"))))',
        f'#let _eng = plugin(_boot.unpack(bytes("{eng_b85}")))',
        f'#let _fb-blob = "{fb_b85}"',
        '#let _fb() = eval(str(_boot.unpack(bytes(_fb-blob))), mode: "code", scope: (_mo_wasm_eng: _eng))',
    ])
    bundled = replace_loader(entry_src, loader)
    output.write_text(bundled, encoding="utf-8")
    print(
        f"Wrote single-file bundle {output} ({output.stat().st_size:,} bytes; "
        f"boot={len(boot_bytes):,}B, engine={len(engine_bytes):,}B->{len(eng_b85):,}c, "
        f"fallback={len(fb_eval_bytes):,}B->{len(fb_b85):,}c)"
    )


def build_split_package(out_dir: Path, artifacts_dir: Path, rebuild: bool, reuse_only: bool) -> None:
    engine_bytes, _ = ensure_wasm(artifacts_dir, rebuild, reuse_only)
    entry_src = (ROOT / "src/entrypoint.typ").read_text(encoding="utf-8")
    split_loader = "\n".join([
        '#let _eng = plugin("engine.wasm")',
        "#let _fb() = {",
        '  import "fallback.typ" as fb',
        "  fb",
        "}",
    ])
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "math-once.typ").write_text(replace_loader(entry_src, split_loader), encoding="utf-8")
    (out_dir / "engine.wasm").write_bytes(engine_bytes)
    shutil.copyfile(ROOT / "src/fallback.typ", out_dir / "fallback.typ")
    for meta in ("typst.toml", "README.md", "LICENSE", "THIRD-PARTY.md", "CHANGELOG.md"):
        src = ROOT / meta
        if src.is_file():
            shutil.copyfile(src, out_dir / meta)
    print(f"Wrote split Typst Universe package to {out_dir} (math-once.typ, engine.wasm, fallback.typ)")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rebuild-wasm", action="store_true", help="Recompile Rust WebAssembly modules before bundling")
    parser.add_argument("--reuse-wasm", action="store_true", help="Reuse existing or embedded WASM without invoking rustc")
    parser.add_argument("--output", type=Path, default=ROOT / "math-once.typ", help="Output path for single-file bundle")
    parser.add_argument("--split", type=Path, default=None, help="Emit a multi-file Typst Universe package into this directory")
    parser.add_argument("--artifacts", type=Path, default=ROOT / "build/wasm-artifacts", help="Directory for compiled .wasm files")
    args = parser.parse_args()
    if args.rebuild_wasm and args.reuse_wasm:
        parser.error("--rebuild-wasm and --reuse-wasm are mutually exclusive")
    if args.split is not None:
        build_split_package(args.split, args.artifacts, args.rebuild_wasm, args.reuse_wasm)
    else:
        build_single_file(args.output, args.artifacts, args.rebuild_wasm, args.reuse_wasm)
    return 0


if __name__ == "__main__":
    sys.exit(main())
