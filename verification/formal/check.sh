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
LEAN_PATH="$tmp" lean --run Sampling.lean > "$tmp/lean-sample"
dune exec --root ../.. ./verification/ocaml/sampling.exe > "$tmp/ocaml-sample"
diff -u "$tmp/lean-sample" "$tmp/ocaml-sample"
wc -l < "$tmp/lean-sample"
LEAN_PATH="$tmp" lean -o "$tmp/Arbitration.olean" Arbitration.lean
LEAN_PATH="$tmp" lean --run Contest.lean > "$tmp/lean-contest"
dune exec --root ../.. ./verification/ocaml/contest.exe > "$tmp/ocaml-contest"
diff -u "$tmp/lean-contest" "$tmp/ocaml-contest"
wc -l < "$tmp/lean-contest"
LEAN_PATH="$tmp" lean Audit.lean > "$tmp/axioms"
cat "$tmp/axioms"
python3 - "$tmp/axioms" <<'PY'
import re,sys
from pathlib import Path
text=Path(sys.argv[1]).read_text()
used={a.strip() for group in re.findall(r'\[([^\]]+)\]',text) for a in group.split(',')}
unexpected=used-{'propext','Classical.choice','Quot.sound'}
if unexpected: raise SystemExit(f"unexpected axiom dependencies: {sorted(unexpected)}")
PY
LEAN_PATH="$tmp" lean --run Edges.lean > "$tmp/lean-edges"
dune exec --root ../.. ./verification/ocaml/edges.exe > "$tmp/ocaml-edges"
diff -u "$tmp/lean-edges" "$tmp/ocaml-edges"
wc -l < "$tmp/lean-edges"
