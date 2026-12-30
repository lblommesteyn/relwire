#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Rebuilds web/index.html and checks its chip against Icarus.
# Set STAGE=rtl or STAGE=page to run half of it, with the same OUT, when the tools
# are on two machines: rtl needs dune, Icarus and Verilator; page needs Zig and Node.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${OUT:-$(mktemp -d)}
stage=${STAGE:-all}
mkdir -p "$out"
if [ "$stage" != page ]; then
  python3 web/images.py "$out/programs.json" "$out/reference.json"
  verilator --cc --no-timing -O3 --x-assign 0 --x-initial 0 -Wno-fatal -Wno-lint --top-module demo \
    --Mdir "$out/v" web/demo.v hw/rpm_top.v hw/rpm_core.v
  root=${VERILATOR_ROOT:-$(verilator --getenv VERILATOR_ROOT)}
  cp -RL "$root/include" "$out/include"
fi
if [ "$stage" != rtl ]; then
  zig c++ -target wasm32-wasi -mexec-model=reactor -O2 -std=c++17 -fno-exceptions -s \
    -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_PROCESS_CLOCKS -lwasi-emulated-process-clocks \
    -DVL_IGNORE_UNKNOWN_ARCH -DVM_TRACE=0 -Iweb/shim -I"$out/include" -I"$out/include/vltstd" -I"$out/v" \
    web/sim.cc "$out"/v/*.cpp "$out/include/verilated.cpp" "$out/include/verilated_threads.cpp" -o "$out/chip.wasm"
  node web/check.mjs "$out/chip.wasm" "$out/programs.json" "$out/reference.json"
  python3 web/pack.py "$out/chip.wasm" "$out/programs.json" "$out/reference.json" > "$out/index.html"
  mv "$out/index.html" web/index.html
fi
echo "done: $out"
