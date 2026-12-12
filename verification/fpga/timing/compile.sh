#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../../.."
out=${1:-build/fpga}
python3 verification/fpga/timing/emit.py "$out" > "$out/routed.v"
iverilog -g2012 -s compare -o "$out/sim" verification/fpga/timing/compare.v \
  "$out/routed.v" verification/fpga/top.v hw/rpm_top.v hw/rpm_core.v
