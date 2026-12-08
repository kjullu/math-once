#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WASM_DIR="$ROOT/wasm"
OUT_DIR="${1:-$ROOT/build/wasm-artifacts}"
mkdir -p "$OUT_DIR"

RUSTC="${RUSTC:-$(command -v rustc || echo /nix/store/7ccr4alkm6zx34kq9l2sdw0mzqg69scw-rustc-1.95.0/bin/rustc)}"
WASM_LD="${WASM_LD:-$(command -v wasm-ld || echo /nix/store/f6w1m5xpz4xci9q3mm2ngbfqmqkkpkb6-lld-21.1.8/bin/wasm-ld)}"

if [ ! -x "$RUSTC" ]; then
  echo "error: rustc not found at $RUSTC" >&2
  exit 1
fi
if [ ! -x "$WASM_LD" ]; then
  echo "error: wasm-ld not found at $WASM_LD" >&2
  exit 1
fi

"$RUSTC" \
  --edition=2024 \
  --target wasm32-unknown-unknown \
  --crate-type cdylib \
  --crate-name math_once_engine \
  -C opt-level=3 \
  -C lto=fat \
  -C codegen-units=1 \
  -C panic=abort \
  -C strip=symbols \
  -C linker="$WASM_LD" \
  "$WASM_DIR/src/lib.rs" \
  -o "$OUT_DIR/engine.wasm"

"$RUSTC" \
  --edition=2024 \
  --target wasm32-unknown-unknown \
  --crate-type cdylib \
  --crate-name math_once_boot \
  -C opt-level=z \
  -C lto=fat \
  -C codegen-units=1 \
  -C panic=abort \
  -C strip=symbols \
  -C linker="$WASM_LD" \
  "$WASM_DIR/boot/lib.rs" \
  -o "$OUT_DIR/boot.wasm"

ls -lh "$OUT_DIR/engine.wasm" "$OUT_DIR/boot.wasm"
