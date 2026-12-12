#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ $# -gt 0 ]]; then
  image=$(realpath "$1")
else
  image=$work/relwire-ecp5.json
  sed "s|relwire-ecp5.json|$image|" verification/fpga/build.ys > "$work/build.ys"
  yosys -q -s "$work/build.ys"
fi
sha256sum "$image"
yosys -q -p "read_json $image; hierarchy -top relwire_fpga; write_verilog -noattr $work/mapped.v"
export RELWIRE_ECP5="$work/mapped.v"
export ECP5_LIB="${ECP5_LIB:-/usr/share/yosys/ecp5}"
verification/pins/run.sh
