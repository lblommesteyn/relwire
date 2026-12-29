#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../.."
root=$PWD
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
tick_ns=220
uart_ticks=474
if [[ -n "${RELWIRE_ECP5:-}" ]]; then
  tick_ns=440
  uart_ticks=236
fi
for name in uart spi i2c; do
  dune exec relwirec -- "examples/$name.rw" --emit-image "$out/image_$name.py"
done
dune exec relwirec -- verification/programs/poll_reply.rw --emit-image "$out/image_poll.py"
for mode in 1 2 3; do dune exec relwirec -- "verification/programs/spi$mode.rw" --emit-image "$out/image_spi$mode.py"; done
export PYTHONDONTWRITEBYTECODE=1
dune exec relwirec -- verification/programs/uart7e1.rw --emit-image "$out/image_7e1.py"
dune exec relwirec -- examples/i2c_ns.rw --tick-ns "$tick_ns" --emit-image "$out/image_i2c_ns.py"
sed "s/const bit  = 100/const bit  = $uart_ticks/" examples/uart.rw > "$out/uart9600.rw"
dune exec relwirec -- "$out/uart9600.rw" --emit-image "$out/image_uart9600.py"
dune exec relwirec -- verification/programs/handshake.rw --emit-image "$out/image_handshake.py"
for name in swd mdio; do dune exec relwirec -- "examples/$name.rw" --tick-ns "$tick_ns" --emit-image "$out/image_$name.py"; done
if [[ "${RELWIRE_TESTS:-}" == challenge ]]; then
  for name in transient push; do dune exec relwirec -- "verification/audit/$name.rw" --emit-image "$out/image_$name.py"; done
fi
if [[ "${RELWIRE_TESTS:-}" == edge ]]; then dune exec relwirec -- verification/audit/same.rw --emit-image "$out/image_same.py"; fi
export PYTHONPATH="$out:$root/host:$root/verification/pins:$root/verification/audit"
sources="$root/hw/rpm_top.v ${RELWIRE_CORE:-$root/hw/rpm_core.v}"
flags=""
if [[ -n "${RELWIRE_ECP5:-}" ]]; then
  sources="$RELWIRE_ECP5 $ECP5_LIB/cells_sim.v $ECP5_LIB/../simcells.v $root/verification/fpga/mult_sim.v"
  flags="-DECP5 -DHARDENED -I$ECP5_LIB"
elif [[ -n "${RELWIRE_NETLIST:-}" ]]; then
  lib="${PDK_ROOT:?set PDK_ROOT}/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog"
  sources="$RELWIRE_NETLIST $lib/sg13cmos5l_stdcell.v $lib/sg13cmos5l_udp.v"
  flags="-DHARDENED -DFUNCTIONAL -DUNIT_DELAY=\#0"
fi
cd "$out"
make -f "$(cocotb-config --makefiles)/Makefile.sim" SIM=icarus TOPLEVEL_LANG=verilog TOPLEVEL=tb COCOTB_TEST_MODULES="${RELWIRE_TESTS:-peers}" COMPILE_ARGS="$flags" VERILOG_SOURCES="$root/verification/pins/tb.v $root/verification/audit/status_capture.v $root/verification/audit/spi_guard.v $sources"
python -m cocotb_tools.check_results results.xml
