#!/bin/bash
set -euo pipefail
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
lib=$PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog
cases=../tt-relwire/test/gl_pins
iverilog -g2012 -o "$out/rtl" hw/gl/tb_pins.v hw/rpm_top.v hw/rpm_core.v
iverilog -g2012 -DFUNCTIONAL -DUNIT_DELAY=#0 -o "$out/gl" hw/gl/tb_pins.v "$RELWIRE_NETLIST" "$lib/sg13cmos5l_stdcell.v" "$lib/sg13cmos5l_udp.v"
check_case() {
  for design in rtl gl; do
    dest="$out/$1.$design"
    cp -r "$cases/cases/$1" "$dest"
    vvp -n "$out/$design" +dir="$dest" +bytes="$2" +cycles="$3" >"$dest/log"
  done
  cmp "$out/$1.rtl/pins.txt" "$out/$1.gl/pins.txt"
  echo "$1 $(wc -l < "$out/$1.gl/pins.txt") identical samples"
}
pids=()
while read -r name bytes cycles; do
  check_case "$name" "$bytes" "$cycles" &
  pids+=("$!")
done < "$cases/cases.txt"
for pid in "${pids[@]}"; do wait "$pid"; done
