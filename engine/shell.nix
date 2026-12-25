# Pinned toolchain for tools/build-wasm.py.
# The same rustc and binaryen give byte-identical wasm, so CI can run
# `python3 tools/build-wasm.py --check` against the committed math-once.typ.
let
  pkgs = import (fetchTarball {
    url = "https://github.com/NixOS/nixpkgs/archive/ab5c18fdedfc8f9bbc9d773f10a540790e2787a7.tar.gz";
    sha256 = "0zbbcrl62rigv70w68k8r293zpvpq25izrzdidkz0qdagqvw59c8";
  }) { };
in
pkgs.mkShell {
  packages = [
    pkgs.rustc
    pkgs.cargo
    pkgs.lld
    pkgs.binaryen
    pkgs.python3
  ];
}
