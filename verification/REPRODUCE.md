# Reproducing the competition experiments

Use a fresh checkout of the experimental branch. The tapeout companion is b8bb4526eef351071c095b69c10cd730b22d5c89. Tested on Ubuntu 24.04 under WSL2, OCaml 4.14.1, Dune 3.14.0, Icarus 13.0, Lean 4.24.0, Yosys 0.33 (2584903a060), cocotb 2.0.1 and pytest 8.4.2. The Lean scripts use the standard library only. Install the tapeout test/requirements.txt in an isolated Python 3.11 environment and activate it. Put the selected lean, iverilog, vvp, dune and yosys binaries on PATH.

From the source repository root run the following. The source and RTL tests may take a few minutes. Use a fresh output directory in a location with ample space. Setting PYTHONDONTWRITEBYTECODE avoids changes to the baseline's tracked Python bytecode.

```sh
export PYTHONDONTWRITEBYTECODE=1
export RELWIRE_HW_DIR="$(mktemp -d)/cases"
dune build
dune test --force
verification/formal/check.sh
dune exec ./verification/ocaml/peers.exe
verification/pins/run.sh
python verification/pins/mutations.py
yosys -s verification/rtl/observer.ys
yosys -s verification/rtl/transitions.ys
```

In the companion tapeout repo run `(cd test && make && python -m cocotb_tools.check_results results.xml)`. To regenerate the byte stream and check the demo image follow .github/workflows/test.yaml in the source repo. Historical ASIC job identities are in evidence/tapeout-ci.json.

To capture the role demonstration in the source repo:

```sh
COCOTB_TEST_FILTER='arbitrate_poll_reply$' COCOTB_PLUSARGS="+capture=$PWD/verification/evidence/poll-trace.txt" verification/pins/run.sh
python3 verification/evaluation/wave.py
```

For program sizes, check out raspberrypi/pico-examples at 0d62f75bafc2c8120d3276c3343d1a9195e909e9 and raspberrypi/pico-sdk at 079c6f39023649b154152db30f1d781e884879bc. Build pioasm using `cmake -S pico-sdk/tools/pioasm -B pioasm-build -DPIOASM_VERSION_STRING=2.2.0` and `cmake --build pioasm-build`. From the RelWire root run `python3 verification/evaluation/count.py /path/to/pico-examples /path/to/pioasm-build/pioasm`. Its CSV includes every assembler program from all four example files. The I²C helper table contains instructions supplied by the host.

For the board image follow fpga/HARDWARE.md. The build used Ubuntu nextpnr-ecp5 0.6-3build5, seed 1, chipdb from the same package revision and Trellis 1.4-2build4. The PC used user-local Ubuntu packages with nextpnr's compiled database directory redirected to their extracted chipdb and an explicit ecppack database path. With normally installed packages, fpga/build.sh uses their standard locations. The observed bitstream SHA-256 is cb13879e3a097d9bd3b49c7754c80a9470b95aaf3a6f54b8de441ff197bb03fc. Host paths and tool builds may affect generated outputs.

For the additional matched-role SPI comparison run `python3 verification/evaluation/pio/test_spi.py /path/to/pioasm-build/pioasm`. It assembles the source each time and tests the emitted words. The limited interpreter models only that program's eight-clock transaction and configured pin/shift behavior.

## Hardened-netlist reproduction

Use the tt_submission artifact from [the frozen physical run](https://github.com/lblommesteyn/tt-relwire/actions/runs/43632048010). Verify the ZIP against evidence/signoff.sha256 and check tt_submission/commit_id.json inside it. The PDK is ihp-sg13cmos5l, IHP-Open-PDK commit 89d42ee6d2fd9b50b86a1aada6fee6673c3e6008. The two Verilog models needed for these simulations are sg13cmos5l_stdcell.v and sg13cmos5l_udp.v in its libs.ref/sg13cmos5l_stdcell/verilog directory. Physical CI used LibreLane 3.1.0.dev4.

Set PDK_ROOT to the directory containing ihp-sg13cmos5l. In a fresh tapeout checkout copy the extracted tt_submission/tt_um_relwire.v to test/gate_level_netlist.v. Run `(cd test && make GATES=yes && python -m cocotb_tools.check_results results.xml)`. For gate-vs-RTL pin comparison follow .github/workflows/gds.yaml in the tapeout checkout, using test/gl_pins/cases.txt. The PC run reused one compiled simulation per design across all 13 cases and performed a byte-for-byte compare of each pins.txt.

To run all 20 new package-pin cases on the archived design, activate the same cocotb environment and set PDK_ROOT as above. Set RELWIRE_NETLIST to the absolute path of the extracted tt_um_relwire.v gate netlist. From the RelWire source root run `verification/pins/run.sh`. Unset RELWIRE_NETLIST for RTL tests, internal waveform capture and mutation testing. The gate harness excludes hierarchical RTL probes and uses only external I/O.

## Splitting the slow suites

Unset, these run everything, as CI does. To spread a run over processes, build the
executables, then from `test/` run `RELWIRE_SHARD=i/n RELWIRE_HW_DIR=/some/dir_i ../_build/default/test/hw_diff.exe`
for each i below n, with a separate directory each. `fuzz.exe LAST FIRST` and
`cert_fuzz.exe LAST FIRST` run that range of seeds. The full range is 1 to 100.

## One-command regression

Run `verification/check.sh` in the prepared environment to build the source, run the original Dune suite, compare conformance and model results against the committed records, check all nine Yosys properties, exercise the deliberate rejection, and run the 28 RTL cases plus the mutations. The tapeout, hardened-netlist, board and comparative PIO procedures above require their separate dependencies.
