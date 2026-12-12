# Reproducing the adversarial audit

Start with a clean checkout of the audit branch beside tt-relwire at b8bb4526eef351071c095b69c10cd730b22d5c89. Use the tool versions and paths in [REPRODUCE.md](../REPRODUCE.md) and [results.txt](results.txt). The PC uses ~/relwire-competition, with sibling tools, evidence and repository directories. Run these commands from the source root in Bash.

```bash
set -euo pipefail
export TOOLS="$HOME/relwire-competition/tools"
export SIGNOFF="$HOME/relwire-competition/evidence/signoff"
export PDK_ROOT="$TOOLS/pdk"
export PATH="$TOOLS/lean-4.24.0-linux/bin:$TOOLS/cocotb/bin:$PATH"
export PYTHONDONTWRITEBYTECODE=1
verification/check.sh
verification/audit/rebuild.sh
verification/audit/pins.sh
RELWIRE_TESTS=guard verification/pins/run.sh
RELWIRE_TESTS=edge verification/pins/run.sh
python verification/fpga/decode_i2c.py --self-test
out=$(mktemp -d)
export RELWIRE_NETLIST="$out/tt_um_relwire.v"
unzip -p "$SIGNOFF/tt_submission.zip" tt_submission/tt_um_relwire.v > "$RELWIRE_NETLIST"
verification/audit/compare.sh
verification/audit/shard.sh
verification/pins/run.sh
verification/audit/pins.sh
RELWIRE_TESTS=guard verification/pins/run.sh
RELWIRE_TESTS=edge verification/pins/run.sh
unset RELWIRE_NETLIST
```

The independent companion RTL command is in [REPRODUCE.md](../REPRODUCE.md). The sharded gate run copies the pinned test and src files into temporary directories. It uses nine local simulator processes. The 13-case comparator also runs cases concurrently. On smaller machines use the sequential gate procedure in that guide. Run with Python assertions enabled. Both expected SAT countermodels in [proofs.txt](proofs.txt) must occur. A green test for a known limitation confirms the counterexample and control, even where behavior is intentionally preserved.

The rebuild checks the five archived ZIPs against pinned SHA-256 values, the embedded revision and hardened netlist, and both PDK Verilog models against Git blob IDs in tools/pdk-tree.json. That file is the recursive Git tree response for IHP-GmbH/IHP-Open-PDK revision 89d42ee6d2fd9b50b86a1aada6fee6673c3e6008. The frozen source files also compare directly. Checksums establish identity with the recorded artifacts. They do not authenticate the original build environment. The Icarus installation reports a dirty version suffix. The original GDS, LibreLane run and precheck are historical evidence. No fresh ASIC layout was produced.

## Scope and controls

- [bounds.ml](bounds.ml) compares program completion ticks to a physical integer oracle. To reproduce [before.txt](before.txt), copy bounds.ml, issue.rw and round.rw into verification/audit in a disposable checkout of 6be47a7. Add a dune file containing `(executable (name bounds) (libraries relwire_lib))`. Run `dune exec verification/audit/bounds.exe` from its root. The assertion after printing the two false passes and bounded total must fail. The audit revision must match after.txt.
- [generate.ml](generate.ml) synthesizes and parses programs with a loop, PUT, timer, SAMPLE, branch and halt. Seed 4711 supplements all 16 ordered two-bit pairs per polarity with eight random byte pairs per polarity. The independent min/max oracle assumes conventional bias and synchronous arbitration. [challenge.py](challenge.py) checks the encoded instruction subset separately and compares four memories and the captured arbitration bit. Neither a branch's exact completion tick nor every internal register is observed by this check. [progress.ml](progress.ml) checks the two-instruction prefix for every role number and both inputs and assignments.
- The SPI abort generator runs the real source, removes the target's MISO from the stimulus and stops the clock before each generated rising edge. The PIO interpreter executes assembled control flow and output enables with an unstalled FIFO abstraction. It does not model electrical effects. The guard runs separately at package pins.
- [results.txt](results.txt) identifies the clean source snapshots. The companion nine cases ran sequentially at both levels and again sharded at gate level. The clean 20-case gate and FPGA suites used e534169. The SPI guard and edge controls were added and tested separately. [equivalence.py](equivalence.py) takes source roots e534169 and cd7421c in that order. The 15 image variants matched excluding added board-only bias metadata. The final generated arbitration vector file also matched the original input. The guard, monitor and synthetic decoder are verification aids outside the bitstream.
- Use the [FPGA guide](../fpga/HARDWARE.md) and [timing instructions](../fpga/timing/README.md) to rebuild the board. On this PC run the redirected nextpnr-local from tools/router-local so its relative db link resolves, and supply ecppack with the extracted Trellis database. JSON from fresh synthesis, routing configuration, SDF and bitstream matched. The routed JSON differed only at modules.top.settings.input/lpf, a path. The 112-run timing sweep is historical baseline evidence. This audit repeated the mapped suite and 11 phase cases.
