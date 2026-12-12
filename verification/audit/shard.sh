#!/bin/bash
# One simulator process per test, pinned read-only companion source.
set -euo pipefail
tt=$(realpath ../tt-relwire)
test "$(git -C "$tt" rev-parse HEAD)" = b8bb4526eef351071c095b69c10cd730b22d5c89
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
pids=()
for name in $(sed -n 's/^async def \(test_[a-z0-9_]*\)(dut):/\1/p' "$tt/test/test.py"); do
  (
    mkdir "$root/$name"
    cd "$root/$name"
    git -C "$tt" archive HEAD test src | tar xf -
    cd test
    cp "$RELWIRE_NETLIST" gate_level_netlist.v
    export COCOTB_TEST_FILTER="${name}$"
    make GATES=yes FST=-none >log 2>&1 || { tail -30 log; exit 1; }
    python -m cocotb_tools.check_results results.xml
    grep 'TESTS=1 PASS=1 FAIL=0 SKIP=0' log >/dev/null
    echo "$name PASS"
  ) &
  pids+=("$!")
done
test "${#pids[@]}" = 9
for pid in "${pids[@]}"; do wait "$pid"; done
