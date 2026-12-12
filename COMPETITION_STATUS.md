# RelWire competition status · December 12, 2026

**Review package:** [architecture, evaluation and prior art](verification/REPORT.md) · [mechanized verification and counterexamples](verification/PROOFS.md) · [reproduction instructions](verification/REPRODUCE.md) · [annotated arbitration waveform](verification/evidence/poll-wave.svg) · [FPGA wiring and external test](verification/fpga/HARDWARE.md).

## Frozen baseline

| Repository | Frozen revision | Evidence |
|---|---|---|
| relwire | 0d56622002c39fc98340c1bf284b31394532d250 | Source CI entry points reproduced on lukespc under Ubuntu 24.04. Frozen compiler and hardware used for all new programs. |
| tt-relwire | b8bb4526eef351071c095b69c10cd730b22d5c89 | 8×4 CMOS5L. Nine RTL cocotb tests passed. All 13 local gate-level traces matched. Historical GDS, gl_test, gl_pins and precheck succeeded. [Run 43632048010](https://github.com/lblommesteyn/tt-relwire/actions/runs/43632048010) |

Both repositories have local competition/baseline-dec11 tags and separate competition/verification-dec11 development branches. The tapeout's SOURCE_REV points to source 935aee98541b23b53cc3e6140998188297d5d7f9. The current top and core match the exported tapeout files byte for byte, and the current source tapeout config matches the tapeout repo. SOURCE_REV alone does not pin the subsequent physical-config edits. The GitHub repository description mentions 6×4 while the manifest specifies 8×4.

The preserved physical archive is under ~/relwire-competition/evidence/signoff. All five artifact SHA-256 digests matched GitHub. Worst reported setup and hold slack were +8.175 ns and +0.108 ns. See the physical metrics for 18 lint warnings and per-corner max-fanout warnings.

## Verified on the PC

- Lean 4 safety proofs and 1,665 generated comparisons against OCaml. See the proof report for their scope and timing assumptions.
- Nine baseline tapeout tests and 20 new package-pin cases passed at both RTL and gate level. The separate pin comparison matched 353,406 lines across 13 scenarios. Independent UART, SPI and I²C peers cover external transmit/receive, four SPI modes, 100/400 kHz I²C target, clock stretching and arbitration. The suite reproduces the raw loader’s false status report and checks the high-level host fix on the same frame.
- 72 UART frames, six full-duplex SPI exchanges and 3,700 nonideal timing intervals checked against the executable model. Original source suite results are in verification/evidence/baseline.log.
- One unbounded RTL safety invariant, eight local RTL transition properties and three detected RTL mutations.
- New 22-word poll/reply image combines ownership transfer, bit-dependent branching, bidirectional data, shared CRC and passive observation. A second clockless request/acknowledge protocol passes both branches against an external responder. Frozen-language SPI and UART variants also run. The private-bit pulse-duration attempt is a recorded compile-time rejection.
- Compiled PIO baseline and raw counts for nine PIO programs in the three protocol families. Added shared roles cost zero extra RelWire instruction words. PIO uses fewer bits for several endpoint programs. The mode-0 three-role comparison uses 320 PIO instruction bits versus 260 for RelWire, with host and data storage excluded.
- ULX3S 85F bitstream built and routed. The [25 MHz mapped simulation](verification/evidence/fpga-simulation.txt) passed 20/20 peer cases and 11/11 I²C START positions at 400 kHz. Post-route estimate 36.49 MHz against 25 MHz. Bitstream and full logs on the PC under ~/relwire-competition/evidence.
- [Post-route delay simulation](verification/fpga/timing/README.md) passed 13/13 pin vectors at 25 MHz. SPI register divergence appeared at 53.781 MHz and the lowest sampled pin failure was CAN at 74.019 MHz. Keep the 25 MHz target. The custom model omits setup and hold checks.

## Open issues and next work, ranked by impact

1. Capture and independently decode a physical external-device run. The Windows device inventory did not identify a connected ULX3S, Pico or Tiny Tapeout board. Required parts and reproducible test wiring are in the FPGA guide.
2. Review the high-level host fix for unused-core initialization and decide how to preserve transient fault reports. The clean-frame reproducer, post-fix control and parity/stop controls are committed. Keep the tapeout baseline pinned during any fix.
3. Specify legal external drives and trace encoding for replay. The one-tick opposite-bias counterexample affects an admitted simulator configuration. Distinguish malformed and floating wire histories if faithful replay of those cases is required.
4. Extend the mechanized proof from event-level wire semantics to instruction scheduling, compiler lowering and checked/CRC field semantics. Arbitrary programs with unbounded peer waits have no progress guarantee.
5. Extend the comparison with on-device PIO results, broader feature matching and physical timing sweeps. Engineering time, analog behavior and PIO die area remain unmeasured.
6. Review the package for external publication and registration. Competition deadline January 18, 2027 at 11:59 p.m. AoE. [Competition requirements](https://blog.janestreet.com/protocol-emulator-asic-competition/)

Codex authored and executed the new verification, board and evaluation work. The report identifies source, simulation, formal, post-route and historical physical-flow evidence separately.
