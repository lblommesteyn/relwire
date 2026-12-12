#!/usr/bin/env bash
# Run from a clean source checkout with the tools in REPRODUCE.md on PATH.
set -euo pipefail
cd "$(dirname "$0")/.."
export PYTHONDONTWRITEBYTECODE=1
unset RELWIRE_CORE RELWIRE_NETLIST COCOTB_TEST_FILTER COCOTB_TESTCASE COCOTB_PLUSARGS
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export RELWIRE_HW_DIR="$tmp/cases"
dune build
dune test --force
verification/formal/check.sh > "$tmp/formal"
diff -u verification/evidence/formal-conformance.txt "$tmp/formal"
dune exec ./verification/ocaml/peers.exe > "$tmp/model"
diff -u verification/evidence/model-checks.txt "$tmp/model"
for check in observer transitions; do
  yosys -Q -s "verification/rtl/$check.ys" > "$tmp/$check.log"
  grep SUCCESS "$tmp/$check.log"
done
if dune exec relwirec -- verification/limits/private_pulse_width.rw --emit-image "$tmp/negative.py" > "$tmp/negative.log" 2>&1; then
  echo "Unexpected acceptance of a private-bit branch" >&2
  exit 1
fi
grep -F 'before every role has sampled it' "$tmp/negative.log"
verification/pins/run.sh > "$tmp/pins.log" 2>&1 || { cat "$tmp/pins.log"; exit 1; }
grep -F 'TESTS=20 PASS=20 FAIL=0 SKIP=0' "$tmp/pins.log"
python verification/pins/mutations.py > "$tmp/mutations"
diff -u verification/evidence/mutations.txt "$tmp/mutations"
echo 'Source, Lean, model, RTL, SAT and mutation checks passed'
