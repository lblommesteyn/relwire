# Put a new protocol on the chip

You write a text file, compile it, and load it. The RTL never changes. This page
uses a made-up protocol, [`examples/tutorial.rw`](../examples/tutorial.rw), and
runs it on the chip's RTL. You need `dune` and OCaml 4.14, `iverilog`, and
Python 3 (`apt install ocaml ocaml-dune iverilog python3` on Ubuntu 24.04).

## 1. Run it

A controller asks a 4-bit question on two wires. A device answers with 4 bits
and a parity bit covering all eight.

```
$ python3 host/try.py examples/tutorial.rw \
    --core controller ask=1010 --core device answer=0110 --core none

tutorial.rw: 15 instructions, 269 bytes loaded, 220 ns per tick

waveform, 3 tick(s) per column; under each wire, the core driving it
  CLK      ___‾‾‾‾____‾‾‾____‾‾‾‾___‾‾‾‾____‾‾‾____‾‾‾‾___‾‾‾‾____‾‾‾____‾‾‾‾_______
           ---000000000000000000000000000000000000000000000000000000000000000-------
  DATA     ‾‾‾‾‾‾‾‾_______‾‾‾‾‾‾‾_______________‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾______________‾‾‾‾‾‾‾
           000000000000000000000000000000111111111111111111111111111111111111-------
  - nobody drives

core 0  controller
  ask        1010
  answer     0110
  par        0
...
core 2  sniffer
  ask        1010
  answer     0110
  par        0

all cores finished, no faults
```

`try.py` compiled the file, sent 269 bytes through the chip's byte loader, ran
four cores, and read back what each one knows. Core 2 has no role: it drove
nothing and still reconstructed the exchange. Every core ran the same 15
instructions. The digits show DATA changing hands: core 0 asks, core 1 answers.

Add `--vcd out.vcd` for a waveform viewer. For a long message, widen the plot
with `--columns 1000`.

## 2. Read the program

```
field ask[4]    from controller      # who supplies each value
field answer[4] from device
crc   par[1] poly 1 from device      # a checksum nobody types in

macro cell(f, i) {
  put    DATA f[i]                   # the bit's owner drives, everyone else lets go
  edge   CLK -> 1 @rise in [half, inf]
  sample DATA f[i] into par          # everyone reads the wire and updates the parity
  edge   CLK -> 0 @fall in [half, inf]
}
```

There is no "if I am the controller". `from` says who owns a value, and a core
drives it only if it plays that role.

## 3. Break it

Leave the device out:

```
$ python3 host/try.py examples/tutorial.rw --core controller ask=1010 --core none
...
  answer     1111
  par        1
  tick 188: mismatch on par[0]
```

Nobody drove the answer (the row under DATA turns to `-`), so the pull-up read
as ones and the parity check failed.

## 4. Change it

Try these one at a time, then rerun step 1.

* **A longer answer.** Change `answer[4]` to `answer[8]` and its `repeat i 4` to
  `repeat i 8`. Pass eight bits.
* **A real CRC.** Change `par[1] poly 1` to `par[4] poly 3`, and the last line to
  `repeat i 4 { use cell(par, i) }`. That is CRC-4 with polynomial x^4 + x + 1.
* **A different speed.** Change `half`. It is a loaded constant, not hardware.

Check that the timing holds on the real chip, one instruction per 220 ns tick:

```
$ dune exec relwirec -- examples/tutorial.rw --tick-ns 220 --certify controller --issue 1
```

It prints the guaranteed range for each `constraint` line and fails if the
minimum can be missed. Certify the role that drives the clock. For a role that
only watches both edges, the line says `NOT CHECKED`, because its peer sets that
timing. Constraints are minimums (`>=`); to check a maximum, read the upper end
of the range.

## 5. Load it on a board

```
$ dune exec relwirec -- examples/tutorial.rw --tick-ns 1000 --emit-image host/image.py
```

`--tick-ns` is 11 clock cycles, so 1000 means an 11 MHz clock. Copy `image.py`
and [`host/relwire_tt.py`](../host/relwire_tt.py) to the demo board, and follow
[`host/demo_i2c.py`](../host/demo_i2c.py). This step has not been run on silicon.

## What fits

| resource | limit |
|---|---|
| protocol wires | 4 |
| roles in a program | 4 |
| instructions | 128 (`swd.rw` uses 77, `i2c.rw` 25) |
| data per core | 64 bits: fields, checksums and literals together |
| timing constants | 8, or 7 with a checksum |
| checksum | one, up to 16 bits |
| speed | one instruction per 220 ns at 50 MHz |
| answering an outside edge | about 450 to 700 ns, measured on `mdio.rw` |

The compiler refuses a program that exceeds a storage limit, and running
`relwirec` on a file prints how much it uses. The certificate catches one that is
too slow. Two traps:

* Start with an edge that really changes the wire. If the first edge asks for the
  idle level, watchers can wait forever; the compiler warns about it.
* Fields hold one message. For a stream, reload or read back between messages.

## Writing your own

Start from the example closest to your protocol:

| you need | start from |
|---|---|
| a clock and a data line | `tutorial.rw` |
| a data line that changes direction, with a turnaround bit | `mdio.rw`, then `swd.rw` |
| a read and a write from one program, picked by a bit on the wire | `mdio.rw` |
| open-drain wires, ACK bits, stretching | `i2c_rw.rw` |
| no clock, just agreed bit times | `uart.rw` |

For a bit nobody drives, give a literal to a role no core plays: `lit free = 1
from nobody`. The name is not special, but it counts toward the four roles.

Every declaration and statement is listed in the [README](../README.md#language).
The exact meaning is in [semantics.md](semantics.md).

**Does this page work?** We gave an AI agent only this repository and asked for
MDIO, the management bus of Ethernet PHYs. Its program, now
[`mdio.rw`](../examples/mdio.rw), read and wrote correctly on the first run with
no change to the chip, the compiler or the tools. The places where it got stuck
are fixed in this page and in the error messages.
