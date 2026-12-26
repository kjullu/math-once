#!/usr/bin/env python3
"""Build the Rust WebAssembly engine and assemble the single-file math-once.typ."""

import argparse
import base64
from pathlib import Path
import shutil
import subprocess
import sys


WASM_OPT_FLAGS = [
    "-O2",
    "--enable-bulk-memory",
    "--enable-nontrapping-float-to-int",
    "--enable-sign-ext",
    "--enable-mutable-globals",
]


def require_tool(name, hint):
    if shutil.which(name) is None:
        print(f"error: `{name}` was not found on PATH. {hint}", file=sys.stderr)
        sys.exit(1)


def run(cmd, cwd=None):
    result = subprocess.run(cmd, cwd=cwd, text=True)
    if result.returncode != 0:
        sys.exit(result.returncode)


def build_artifacts(root, allow_unoptimized=False):
    hint = "Install rustc/cargo (with wasm32-unknown-unknown) and binaryen (wasm-opt), or run inside `nix-shell engine/shell.nix` for the pinned toolchain that `--check` expects."
    require_tool("rustc", hint)
    require_tool("cargo", hint)
    if not allow_unoptimized:
        require_tool("wasm-opt", hint)

    build_dir = root / "build" / "wasm-build"
    target_dir = root / "build" / "rust-target"
    build_dir.mkdir(parents=True, exist_ok=True)

    boot_raw = build_dir / "boot_b64.raw.wasm"
    boot_opt = build_dir / "boot_b64.wasm"
    engine_raw = target_dir / "wasm32-unknown-unknown" / "release" / "math_once_engine.wasm"
    engine_opt = build_dir / "math_once_engine.wasm"

    run([
        "rustc",
        "--edition", "2024",
        "--target", "wasm32-unknown-unknown",
        "--crate-type", "cdylib",
        "-C", "opt-level=3",
        "-C", "lto=yes",
        "-C", "panic=abort",
        "-C", "strip=symbols",
        "-o", str(boot_raw),
        str(root / "engine" / "boot_b64.rs"),
    ])

    run([
        "cargo", "build",
        "--manifest-path", str(root / "engine" / "Cargo.toml"),
        "--target-dir", str(target_dir),
        "--release",
        "--target", "wasm32-unknown-unknown",
    ])

    if shutil.which("wasm-opt"):
        run(["wasm-opt", "-O3", str(boot_raw), "-o", str(boot_opt)])
        run(["wasm-opt", *WASM_OPT_FLAGS, str(engine_raw), "-o", str(engine_opt)])
    else:
        shutil.copyfile(boot_raw, boot_opt)
        shutil.copyfile(engine_raw, engine_opt)

    return boot_opt.read_bytes(), engine_opt.read_bytes()


def assemble(wrapper_text, boot_bytes, engine_bytes):
    boot_tuple = "(" + ",".join(str(b) for b in boot_bytes) + ")"
    engine_b64 = base64.b64encode(engine_bytes).decode("ascii")
    assert "__BOOT_WASM_BYTES__" in wrapper_text
    assert "__ENGINE_WASM_B64__" in wrapper_text
    return (
        wrapper_text
        .replace("__BOOT_WASM_BYTES__", boot_tuple, 1)
        .replace("__ENGINE_WASM_B64__", engine_b64, 1)
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true",
                        help="Verify math-once.typ matches freshly built output without writing it")
    parser.add_argument("--allow-unoptimized", action="store_true",
                        help="Allow falling back to unoptimized .wasm when wasm-opt is unavailable (disallowed with --check)")
    args = parser.parse_args()
    if args.check and args.allow_unoptimized:
        parser.error("--allow-unoptimized cannot be used with --check")
    root = Path(__file__).resolve().parent.parent
    boot_bytes, engine_bytes = build_artifacts(root, allow_unoptimized=args.allow_unoptimized)
    wrapper_text = (root / "engine" / "wrapper.typ").read_text()
    generated = assemble(wrapper_text, boot_bytes, engine_bytes)
    target = root / "math-once.typ"
    if args.check:
        if not target.exists() or target.read_text() != generated:
            print("math-once.typ is out of date with engine/. Run tools/build-wasm.py.", file=sys.stderr)
            return 1
        print("math-once.typ is up to date.")
        return 0
    target.write_text(generated)
    print(
        f"Built {target.name}: {len(generated) / 1024:.1f} KB "
        f"(boot={len(boot_bytes)} B, engine={len(engine_bytes) / 1024:.1f} KB)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
