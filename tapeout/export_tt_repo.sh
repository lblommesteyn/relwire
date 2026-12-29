#!/usr/bin/env bash
# Assemble the Tiny Tapeout submission repository (tt-relwire) from this
# project: TT expects info.yaml, src/, docs/, test/ and the workflows at the
# repository root. Test vectors come from the reference model.
# Usage: export_tt_repo.sh DEST   (run where `dune` works)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
DEST=$1
mkdir -p "$DEST/src" "$DEST/test" "$DEST/docs" "$DEST/.github/workflows"
cp "$HERE/info.yaml" "$DEST/"
cp "$HERE/docs/info.md" "$DEST/docs/"
cp "$HERE/src/config.json" "$DEST/src/"
cp "$ROOT/hw/rpm_top.v" "$DEST/src/tt_um_relwire.v"
cp "$ROOT/hw/rpm_core.v" "$DEST/src/rpm_core.v"
cp "$HERE/test/tb.v" "$HERE/test/test.py" "$HERE/test/Makefile" "$HERE/test/requirements.txt" "$DEST/test/"
cp "$HERE/workflows/"*.yaml "$DEST/.github/workflows/"
cp "$ROOT/LICENSE" "$DEST/"
(cd "$ROOT" && dune exec ./tools/gen_tt_test.exe "$DEST/test" >/dev/null)
rm -f "$DEST/test/cfg.hex" "$DEST/test/usb_token/cfg.hex"
# RTL vs the routed netlist on every pin, every cycle (gds.yaml, gl_pins)
# RELWIRE_CASES: cases an earlier full test run left, to skip running it again
HWDIR=${RELWIRE_CASES:-}
if [ -z "$HWDIR" ]; then
  HWDIR=$(mktemp -d)
  (cd "$ROOT" && RELWIRE_HW_DIR=$HWDIR dune test --force >/dev/null)
fi
"$HERE/collect_gl_cases.sh" "$DEST/test/gl_pins" "$HWDIR" >/dev/null
cp "$ROOT/hw/gl/tb_pins.v" "$ROOT/hw/gl/run_gl.sh" "$DEST/test/gl_pins/"
cat > "$DEST/.gitignore" <<'GI'
runs/
tt_submission/
test/sim_build/
test/results.xml
test/*.fst
test/__pycache__/
test/gate_level_netlist.v
GI
# The whole source project at this commit, so the submission stands alone
if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
  echo "commit first: SOURCE_REV must describe what is exported" >&2
  exit 1
fi
REV=$(git -C "$ROOT" rev-parse HEAD)
rm -rf "$DEST/relwire"
mkdir -p "$DEST/relwire"
git -C "$ROOT" archive HEAD | tar x -C "$DEST/relwire"
rm -rf "$DEST/relwire/.github"
echo "$REV" > "$DEST/SOURCE_REV"
cat > "$DEST/README.md" <<MD
# RelWire: one program plays every side of a protocol

RelWire is a protocol-emulator chip for Tiny Tapeout (IHP CMOS5L, 8x4 tiles),
entered in the Jane Street protocol-emulator ASIC competition. You describe a
protocol once and say who owns each bit and clock edge. The same program then
runs as the controller, the target or a passive sniffer. A 4-bit register per
core picks which.

| read | |
|---|---|
| [How it works and how it was checked](relwire/docs/design.md) | architecture, instruction set, verification, limits, use of AI |
| [Put a new protocol on the chip](relwire/docs/new-protocol.md) | edit, build and load, with no RTL change |
| [Datasheet](docs/info.md) | pins, loader commands, first test on a board |
| [Rerun the tests](relwire/verification/REPRODUCE.md) | every suite, proof and netlist check |

## Try it without a board

Needs OCaml, dune, Icarus Verilog and Python 3
(\`apt install ocaml ocaml-dune iverilog python3\`).

\`\`\`
cd relwire
python3 host/try.py examples/tutorial.rw \\
  --core controller ask=1010 --core device answer=0110 --core none
\`\`\`

This compiles a protocol, loads it into the chip's RTL through the pins, and
prints the bus and what each core saw.

## Where things are

| path | |
|---|---|
| \`src/\` | the chip: \`tt_um_relwire.v\` (top, loader, memory) and \`rpm_core.v\` (one core) |
| \`test/\` | cocotb tests, and \`gl_pins/\`, the netlist-against-RTL comparison |
| \`relwire/\` | compiler, reference model, example protocols, host library, proofs, all tests |

\`relwire/\` is a copy of [lblommesteyn/relwire](https://github.com/lblommesteyn/relwire)
at \`${REV:0:12}\` (\`SOURCE_REV\`), and \`src/\` is generated from it. CI checks that
the two match. Licensed under [Apache 2.0](LICENSE), documentation included.
MD
echo "exported to $DEST"
