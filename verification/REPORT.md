# RelWire programs the interaction

**Audit update.** See [ranked findings](../AUDIT_FINDINGS.md) for corrected timing and projection claims, SPI aborts, transient fault capture and physical warning dispositions. The original results below describe the baseline experiments.

A RelWire program describes who supplies each field, when each wire may change, and which received bits govern the next step. A controller, target and passive observer can execute the same instruction image. Each of the four cores has its own program counter, data memory, checksum state and role mask. The hardware resolves the cores' drive requests and samples the resulting wire. A contender that loses ownership binds its data to the winning level and releases its outputs. A peer that holds a released clock delays the edge without taking the sender's data role.

## A 22-word experiment

Two initiators start the same poll with different four-bit IDs and opposite request bits. At their first disagreement, the resolved data line selects the lower ID. The losing initiator subsequently follows the winner's request. The target replies with four bits, and the winner transmits a CRC-4 covering the ID, request and reply. The fourth core observes. The cocotb peer computes the CRC independently, checks the bits at rising clock edges and reads the fields through the package interface. Adding the fourth participant costs one core's state and zero additional instruction words. This is a custom experimental protocol.

![Resolved lines, drive enables and role surrender](evidence/poll-wave.svg)

The diagram comes from RTL capture. The separate external-controller I²C test checks release after loss directly at the package output enables. Another I²C target holds SCL for 22.003 µs and checks that the controller has actually released its SCL pin before the target lets go. These are distinct ownership and timing experiments. The I²C peer uses START, STOP, eight data clocks, ninth-clock ACK and wired-AND resolution. [NXP UM10204, sections 3.1.3–3.1.9](https://www.nxp.com/docs/en/user-guide/UM10204.pdf)

## Verification results

| Experiment | Result and scope |
|---|---|
| Original source and tapeout regressions | Build, Dune tests, 294-byte host stream comparison and all nine tapeout cocotb tests passed on the PC. The original source suite includes 46 randomized RTL cases and 800 projection runs. |
| Lean 4 | For two equal-length synchronized contenders, the entire transmitted message is the lexicographically lower input. The proofs also cover ordinary data sampling, branch agreement over sampled bits and history, persistent loss of drive permission over data/tick events, observer field reconstruction, replay composition and suppressed transition classification. See the proof report for the exact antecedents. |
| Executable conformance | All 1,089 resolver cases, 96 sample/PUT cases, 224 edge and toggle cases and 256 two-controller I²C contests agree between Lean and OCaml within the enumerated domains. |
| Independent I/O | The same pin suite passed 20 cases on RTL and the hardened netlist including 8N1 at 9,600 baud, 7E1 parity and framing faults, four SPI modes, an external I²C controller at 100 and 400 kHz, clock stretching and arbitration. The raw loader reproduces a false status report from omitted cores. The high-level board loader initializes those cores and passes the same clean frame. |
| Timing | 100 seeded I²C trials yielded 3,700 high/low intervals within the computed bounds, varying payload, receive and output delays, receiver phase uncertainty and clock stretching. A separate UART model test varies input baud and edge jitter. |
| RTL formal verification | Yosys SAT temporal induction proves a reset core with a permanently empty role mask never enables a driver. Eight one-step checks exercise frame reset at both synchronizer values, internal contention, stop, HALT, fully demoted core state and event generation for suppressed toggles and contended samples. |
| Mutation testing | Independent pin tests detect inverted output data, discarded observed data and a controller ignoring a held clock. Three targeted mutations establish sensitivity to these defects. |
| FPGA | The complete four-core design uses 11,932 ECP5 combinational elements, 1,144 flip-flops and one multiplier. Post-route clock estimate 36.49 MHz against a 25 MHz oscillator. The [mapped FPGA simulation](evidence/fpga-simulation.txt) passed all 20 peer tests and the 11-position 400 kHz I²C alignment sweep at 25 MHz. Fresh synthesis reproduced the original netlist hash. The simulation uses functional ECP5 cell models and a behavioral unsigned multiplier. [Method and rerun instructions](fpga/HARDWARE.md) Physical observations still require the board. |
| Routed FPGA delay simulation | All 13 vectors matched at 25 MHz. SPI internal state diverged at 53.781 MHz and CAN pins diverged at 74.019 MHz in selected sweeps. The custom model omits setup and hold checks. [Results, scope and reproduction](fpga/timing/README.md) |
| ASIC | The frozen 8×4 CMOS5L revision has successful historical GDS, both gate-level jobs and precheck. On the PC the archived hardened netlist matched RTL in 13 scenarios across 353,406 pin-trace and readback lines. [Physical CI run](https://github.com/lblommesteyn/tt-relwire/actions/runs/43632048010) |

The [original nine tests](evidence/gate-cocotb.txt) and [20 new tests](evidence/new-gl.txt) passed on the archived gate-level design with functional cell models. Gate simulation checks logic under the modeled delays. The [13 pin-trace comparisons](evidence/local-gl.txt) independently checked output values and readback.

All ten checks in the [archived precheck report](evidence/precheck.md) passed. The archived physical report shows worst setup slack of +8.175 ns and worst hold slack of +0.108 ns across its three nominal-wire PVT corners. It also reports 18 lint warnings and 308 max-fanout violations at each of those corners. The [post-route timing summary](evidence/post-route.rpt) records zero setup, hold, capacitance and slew violations. The physical metrics also show zero final routing DRC errors, zero LVS errors and zero antenna violations. The PC archive includes the GDS, logs, precheck reports and checksums. [Original metrics](evidence/physical-metrics.csv)

A second new program uses four-phase REQ/ACK handshakes and a bidirectional data wire. The responder varied its service delay independently of the initiating core. Both the command-only and command-plus-reply paths passed, including observer readback. Its description, the poll/reply image, the additional SPI modes and the 7E1 program all compile against the frozen toolchain. [Clockless protocol](programs/handshake.rw)

## Program size and timing

The comparison includes every PIO program in the upstream UART TX, UART RX, SPI and I²C examples. Source lines exclude blank lines and comments. Host C glue and host Python are excluded. RelWire words have 26 bits, PIO words have 16. The CSV lists each program separately, including both SPI phases, hardware CS variants, and the I²C helper table. [Pinned Raspberry Pi examples](https://github.com/raspberrypi/pico-examples/tree/0d62f75bafc2c8120d3276c3343d1a9195e909e9/pio)

| Workload | RelWire image | PIO examples | Difference in coverage |
|---|---:|---:|---|
| UART 8N1 | 13 words, 338 bits, 22 source lines | TX 4 words, minimal RX 4, framing-aware RX 9 | TX plus checked RX uses 208 instruction bits. The RelWire image accepts different role masks. PIO uses FIFOs and supports repeated frames. |
| Full-duplex SPI | 10 words, 260 bits, 20 source lines for mode 0 | CPHA 0/1 use 2/3 words, or 9/9 with CS | The PIO examples drive the controller. The RelWire images also support target and observer. Each tested clock mode uses one image. |
| I²C | 25 words, 650 bits, 38 source lines | 18 resident words, four host-supplied helper instructions | PIO uses a host-fed transaction stream, handles NACK and waits for stretch. RelWire's fixed one-byte write includes two peer roles and passive capture. |

PIO uses fewer instruction bits for the measured UART pair and SPI controllers. RelWire's measured advantage is reuse across roles. On this hardware, controller, target and observer share a single instruction memory. The examples supply insufficient evidence for a general development-time saving, a die-area ratio, or a throughput advantage. No PIO silicon was benchmarked. [Raw size results](evidence/program-sizes.csv)

For a closer three-role comparison we also assembled an 11-word PIO program that captures both directions as a target or observer. A GPIO output-enable override makes the observer passive. Coupled with the upstream 9-word controller that drives chip select, the selected mode-0 implementations occupy 20 PIO words (320 bits) versus 10 RelWire words (260 bits). Both designs share the listener program across target and observer. The 60-bit difference applies to these implementations. It excludes FIFO, host, role-configuration and timing-table storage. The PIO participant passed 512 one-frame simulations in a restricted instruction interpreter. The PIO controller was assembled separately. End-to-end PIO silicon operation and protocol error handling remain unmeasured. [PIO participant](evaluation/pio/spi_participant.pio)

At a 50 MHz input clock the ASIC has a 220 ns logical tick. In the original fixed-tick RTL traces, SPI rising edges were 52 ticks apart (87.4 kHz), I²C controller rising edges were 97 ticks apart (46.9 kHz), and UART's nominal 100-tick cell was 45.45 kbaud. The faster external 100/400 kHz I²C tests use the physical-time program and exercise the target. The comments in some fixed-tick examples use a 20 ns tick. A protocol-rate claim must name the clock, image, role and direction. PIO cycle rates depend on the chosen clock divider and program. Its reference SPI loop uses four state-machine clocks per bit with unstalled FIFOs.

## Prior work and expressive limits

PIO gives deterministic pin-level state machines shared instruction storage. PRU programs implement timed I/O on programmable real-time cores, including delay-compensated SPI. RelWire adds field ownership and wire-driven role transfer to this design space. [RP2040 documentation](https://www.raspberrypi.com/documentation/microcontrollers/rp2040.html) · [TI SPI on PRU-ICSS](https://www.ti.com/lit/ug/tidua38a/tidua38a.pdf)

Choreographic programming already describes multiple participants in one source program. Choral generates endpoint libraries for each role. RelWire specializes a common binary at execution via role masks, with physical arbitration capable of withdrawing a role during transmission. The contribution claimed here is this particular mechanism and its silicon implementation. [Choral](https://arxiv.org/abs/2005.09520) · [Library-level endpoint projection](https://arxiv.org/abs/2311.11472)

P4 describes parsing and processing packet fields with a target architecture. Sigrok decoders reconstruct protocol events from recorded signals. RelWire connects passive reconstruction to the same timed program that drives a live interaction. [P4 language specification](https://p4.org/wp-content/uploads/sites/53/p4-spec/docs/P4-16-v1.2.2.html) · [Sigrok protocol decoders](https://sigrok.org/wiki/Protocol_decoders)

The frozen compiler rejected an attempted private-bit pulse-width encoder. The sender must choose the pulse duration before any observer has sampled the controlling field. Its diagnostic names the unsampled bit. This shows a limitation of that encoding strategy. Other boundaries include four protocol wires, four cores, 64 data bits per core, 128 instruction slots and an eight-entry timing table. CRC use reserves one table entry. Electrical behavior such as analog voltage contention or signal rise time requires external characterization. The timing tests do not establish recovery from arbitrary malformed traffic.

## AI assistance

Codex operated over SSH on the author's PC. It created the experiment branches, wrote the Lean model, peer tests, fault injections, board wrapper and reports, ran tools and investigated failures. Machine-checked proofs, comparison outputs, test logs and the frozen physical CI revision provide the evidence behind the reported results. Physical testing and independent human review remain outstanding.
