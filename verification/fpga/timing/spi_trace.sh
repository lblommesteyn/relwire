#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../../.."
out=$1
shift
capture() {
  vvp "$out/sim" +dir=../tt-relwire/test/gl_pins/cases/spi_full_duplex \
    +bytes=210 +cycles=8800 +half="$1" +trace="$out/$1.txt" > "$out/$1.log"
}
capture 20000
for h in "$@"; do
  capture "$h" &
done
wait
for h in "$@"; do
  echo "Period $((2*h)) ps"
  grep -E '^(PASS|FAIL)' "$out/$h.log"
  python3 verification/fpga/timing/diff.py "$out/registers.txt" "$out/20000.txt" "$out/$h.txt" 20
done
