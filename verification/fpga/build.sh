#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
out=$(realpath -m "${1:-build/fpga}")
mkdir -p "$out"
sed "s|relwire-ecp5.json|$out/relwire-ecp5.json|" verification/fpga/build.ys > "$out/synthesis.ys"
yosys -s "$out/synthesis.ys" > "$out/synthesis.log"
nextpnr-ecp5 --85k --package CABGA381 --speed 6 --freq 25 --seed 1 \
  --json "$out/relwire-ecp5.json" --lpf verification/fpga/ulx3s.lpf \
  --sdf "$out/route.sdf" --write "$out/route.json" \
  --textcfg "$out/ulx3s.config" --report "$out/ulx3s.json" > "$out/route.log" 2>&1
ecppack "$out/ulx3s.config" "$out/ulx3s.bit"
