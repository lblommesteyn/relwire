# RelWire: one program plays every side of a protocol

RelWire is a protocol-emulator chip and the small language that programs it. You
describe a protocol once, saying who owns each bit and each clock edge. The chip
runs that one program as the controller, the target, or a passive sniffer. A
4-bit register per core picks which.

[Try a protocol in one command](new-protocol.md) ·
[Submission repository](https://github.com/lblommesteyn/tt-relwire) ·
[Instruction set](#instruction-set) · [Verification](#verification) ·
[Limits](#limits)

## The idea

A normal protocol engine needs a program for the controller and another for the
target, and usually a separate decoder. In RelWire they are the same program:

```
field addr[8] from controller        # the controller supplies these bits
field ack[1]  from target            # the target supplies this one

put    SDA addr[i]                   # the owner drives; everyone else lets go
edge   SCL -> 1 @rise in [t_low, inf]
sample SDA addr[i]                   # the owner checks; everyone else records
```

Each instruction carries its owner's role number. A core that plays the role
drives. A core that does not, watches. A core with no roles is a sniffer.

**Ownership can move while the program runs.** If a core sends a 1 and reads
back a 0, someone else owns the wire. The core gives up its role, lets go, and
keeps decoding the winner's message. I2C and CAN arbitration need no code of
their own. If a peer holds the clock low, only that one edge changes hands,
which is clock stretching.

![Two initiators contend, the loser lets go and follows, a target replies](../verification/evidence/poll-wave.svg)

*Four cores run one 22-word program. Cores 0 and 1 both start a poll. They differ
on the first ID bit, core 0 loses and stops driving. The target replies, the
winner sends a CRC, and all four cores end with the same fields.*

### SWD shows why this is useful

ARM's debug protocol has one data wire that changes direction inside every
packet, at a different point for reads and writes. In
[`swd.rw`](../examples/swd.rw), the 32 data bits belong to a role called
`source`. Give `source` to the host's core and the packet is a write. Give it to
the target's core and it is a read. The turnaround cycle belongs to a role called
`nobody`, which no core plays, so every core lets go. It took 77 instructions and
no RTL change.

## Protocols

| protocol | what runs | words |
|---|---|---:|
| I2C | write, read, read-or-write; arbitration; stretching | 25 to 36 |
| SPI | full duplex, modes 0 to 3 | 10 |
| UART | 8N1, 7E1 | 13 |
| CAN | bit stuffing, arbitration, CRC-15 on the chip | 94 |
| Manchester | data edges, collision detection | 8 |
| JTAG | IR scan then DR scan on four wires | 79 |
| SWD | read, write, WAIT, FAULT, no target; wake-up sequence | 77, 21 |
| MDIO | Clause 22 read and write | 63 |
| 1-Wire | reset, presence, write and read slots | 21 |
| PS/2 | device to host, host to device | 19, 27 |
| Modbus RTU | a request with CRC-16 | 77 |
| USB token fields | PID, address, endpoint, CRC-5; not the USB line code | 22 |

JTAG, 1-Wire, PS/2, SWD and MDIO were written as programs only, with no change to
the chip. MDIO was a test of that claim: an AI agent that had only this
repository wrote it, and it worked on the first run. Modbus and USB came with one hardware addition, a checksum start value and
inverted send.

**On the chip:** all wire timing, sampling, arbitration, branching, bit stuffing
and checksums. **On the host:** loading the program and fields, starting a run,
and reading fields back. One run handles one message.

## Architecture

```
 ui_in, strobe ──► byte loader ──► program memory   128 x 26 bits, shared
                               ├─► timing table     8 x 16 bits, shared
                               └─► role mask, 64-bit data ─► each core
                                          │
          ┌──────────┬──────────┬─────────┴┐
        core 0     core 1     core 2     core 3     pc, loop, checksum,
          └──────────┴────┬─────┴──────────┘        demoted-role bits
                          │ drive requests
                    wire resolver   push-pull, dominant-low, dominant-high
                          │
                     uio[3:0] ──► 2-flop synchronizer ──► back to every core
```

* **One tick is 11 clock cycles**, 220 ns at 50 MHz. Pins update, pass the
  synchronizer, are sampled once, then each core executes one instruction.
* **Cores only talk through the pins.** A core cannot tell whether its peer is
  another core or a real device.
* **Timing is data.** Programs refer to table entries, so a new bit rate is a
  new constant.
* **Conflicts are visible.** Two cores driving a push-pull wire opposite ways
  release the pin and every core is told.

### Instruction set

Words are 26 bits: `[25:24]` role, `[23:20]` opcode, `[19]` owned, `[18:17]` wire,
`[16]` level, `[15:0]` operands. `k` is an index into the timing table.

| op | name | operands | meaning |
|---:|---|---|---|
| 0 | HALT | | stop and release |
| 1 | EDGE | min k, max k | owner drives the level after min; others wait for it inside the window |
| 2 | PUT | address, indexed, checksum | owner drives a data bit; others release the wire |
| 3 | SAMPLE | address, indexed, literal, fold, checksum | owner checks the wire; others store it |
| 4 | AFTER | k | wait k ticks from the last anchor |
| 5 | TOGGLE | address, k (3 entries) | a data-carrying edge, as in Manchester |
| 6 | BRANCH_RUN | n, skip | branch if the last n samples were equal (bit stuffing) |
| 7 | BRANCH_BIT | address, skip | branch on a bit already sampled |
| 8 | JUMP | skip | |
| 9 | LOOP | count, length | zero-overhead loop with an index |
| 10 | SETCRC | value | checksum start value |

The exact bit layout is at the top of [`rpm_core.v`](../hw/rpm_core.v), and the
loader's byte commands are in the
[datasheet](https://github.com/lblommesteyn/tt-relwire/blob/main/docs/info.md).
An image is these words, the timing table, and a starting data memory and role
mask per core.

**Branches are safe by rule.** The compiler only lets a program branch on a bit
that has already been sampled on the wire. That is how separate cores stay in
step without talking to each other.

## Verification

An OCaml model defines what a program means. Everything else is checked against
it or against something written independently.

| question | how it is checked |
|---|---|
| Do all roles agree on what happened? | Random programs run as every role at once; every sampled bit must match. |
| Does the RTL match the model? | Bus, events and data compared tick by tick on 23 protocol runs, regressions and random programs. |
| Does the chip match real protocol rules? | 32 pin-level tests against UART, SPI, I2C, SWD and MDIO peers written in Python that share nothing with the compiler. |
| Does it work with hardware we did not build? | The RTL, in a simulator that pauses each tick, writes to and reads from an Arduino Uno's I2C peripheral over real wires. This is logic only, not speed. [Try it](../host/uno/README.md) |
| Is the timing met? | A certificate computes the worst case of every constraint on every path. It is itself tested against measured gaps from random programs. |
| Does the netlist match the RTL? | Every output pin, every cycle, compared in CI on the hardened netlist. |
| Does it run protocols nobody planned for? | 1,000 invented at random after the freeze, each as both sides against an independent device: 906 work, 64 fail only at full speed, 30 do not fit, none fail otherwise ([details](../verification/invented/README.md)). |
| Does arbitration really pick one message? | Lean 4 proof, for messages of any length under stated assumptions. |
| Can a sniffer ever drive? | Yosys induction proof on the core: with no roles, output enables stay off. |
| Would the tests notice a bug? | Bugs planted in the RTL, compiler and certificates are caught. |

Two techniques were especially useful:

* **Relabelling tests.** Swap the cores, the wires or the role numbers and the
  result must be the same with the labels swapped. This needs no expected output.
* **An adversarial audit.** A separate pass tried to break the public claims. It
  found timing certificates that passed when they should not, and those are
  fixed. [What it found](../AUDIT_FINDINGS.md)

Rerun instructions: [REPRODUCE.md](../verification/REPRODUCE.md). Proof scope and
assumptions: [PROOFS.md](../verification/PROOFS.md).

## Lessons from the layout

* **Shared read ports created die-wide paths.** Letting the active core steer one
  table port tied every core to every other. Each core now has its own ports.
* **A predecode stage closed 50 MHz.** Everything execute tests is stable for a
  whole tick, so it is computed one cycle early.
* **The gate-level test found a reset bug RTL simulation hides.** Synthesis
  folded a clear into `X | ~X`. Reset now goes to the flops' reset pins.
* **SRAM did not fit this power grid.** We could not connect the macro's power
  pins, so program memory is flip-flops and takes most of the area.

## Limits

* **Nothing has run on silicon or on a physical FPGA board.** An FPGA image is
  built and simulated after routing. The closest we have is the Arduino test
  above, which runs the logic slowly over real wires.
* **It is not fast.** One instruction per 220 ns puts most programs in the tens to
  hundreds of kHz. USB signalling and 10 Mbit Ethernet are out of reach.
* **It answers outside edges slowly**, about 450 to 700 ns after they arrive. As an
  MDIO PHY that misses the standard's 300 ns limit.
* **One message per run.** There is no FIFO.
* **Watchers can wait forever** if an expected edge never comes and the program
  gives no deadline.
* **An aborted SPI transfer can leave the target driving MISO** until it is
  reloaded. A shared bus needs an external gate.
* **Status shows only the latest event**, so a slow host can miss an earlier fault.
* The proofs cover the listed properties, not the whole compiler or chip.

## How it relates to other work

Describing every participant in one program is known as choreographic programming.
RelWire's additions are a shared wire instead of message channels, ownership that
moves when the wire says so, and a single binary where the role is a register.
Raspberry Pi's PIO is the closest hardware, and uses fewer bits for several
single-role programs. RelWire wins when you want more than one side.
[Measured comparison](../verification/REPORT.md#program-size-and-timing)

## How AI was used

AI coding tools helped write and check this project. OpenAI Codex wrote and ran
the December verification package and audit: the Lean proofs, independent pin
tests, FPGA wrapper and fault injection. Anthropic's Claude added the SWD
and MDIO programs and tests, the Arduino test, `try.py`, and drafts of this page and the tutorial.

Generated code was not trusted on its own. The checks above are the reason to
believe it: independent peers, a separate model, proofs a machine checks, planted
bugs that must be caught, and a netlist compared with the RTL pin by pin. The
audit also shows the limit of this approach, since it found errors that earlier
tests, including passing ones, had missed.
