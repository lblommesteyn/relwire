#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
root=$PWD
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
for name in uart spi i2c; do
  dune exec relwirec -- "examples/$name.rw" --emit-image "$out/image_$name.py"
done
dune exec relwirec -- verification/programs/poll_reply.rw --emit-image "$out/image_poll.py"
for mode in 1 2 3; do dune exec relwirec -- "verification/programs/spi$mode.rw" --emit-image "$out/image_spi$mode.py"; done
export PYTHONDONTWRITEBYTECODE=1
dune exec relwirec -- verification/programs/uart7e1.rw --emit-image "$out/image_7e1.py"
export PYTHONPATH="$out:$root/host:$root/verification/pins"
cd "$out"
make -f "$(cocotb-config --makefiles)/Makefile.sim" SIM=icarus TOPLEVEL_LANG=verilog TOPLEVEL=tb COCOTB_TEST_MODULES=peers VERILOG_SOURCES="$root/verification/pins/tb.v $root/hw/rpm_top.v ${RELWIRE_CORE:-$root/hw/rpm_core.v}"
python -m cocotb_tools.check_results results.xml
