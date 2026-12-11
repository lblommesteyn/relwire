#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
lean -o "$tmp/Wire.olean" Wire.lean
LEAN_PATH="$tmp" lean --run Conformance.lean > "$tmp/lean"
dune exec --root ../.. ./verification/ocaml/resolution.exe > "$tmp/ocaml"
diff -u "$tmp/lean" "$tmp/ocaml"
wc -l < "$tmp/lean"
