# RelWire competition status

## Update, December 29, 2026

* The RTL is unchanged from the frozen baseline below. The layout was rebuilt on the shuttle's current toolchain (LibreLane 3.1.0).
* The 308 clock leaf pins over the fanout limit are gone, in every corner: the new toolchain groups at most 8 flops per clock buffer. Worst setup slack is +9.714 ns and worst hold slack +0.096 ns, with no DRC, LVS, antenna, slew or capacitance violations ([build](https://github.com/lblommesteyn/tt-relwire/actions/runs/52440547580)).
* SWD was added as a program only. It passes against independent Python peers on the RTL.
* `tt-relwire` now carries the compiler, examples, tests and write-up in `relwire/`, so the submission stands alone.
* Start with the [write-up](docs/design.md) and the [guide to trying a new protocol](docs/new-protocol.md).

Everything below is the December 12 record. Its revisions and slack figures describe the earlier layout.

# Status on December 12, 2026

**Review package:** [architecture, evaluation and prior art](verification/REPORT.md) · [mechanized verification and counterexamples](verification/PROOFS.md) · [reproduction instructions](verification/REPRODUCE.md) · [annotated arbitration waveform](verification/evidence/poll-wave.svg) · [FPGA wiring and external test](verification/fpga/HARDWARE.md).

## Frozen baseline

| Repository | Frozen revision | Evidence |
|---|---|---|
| relwire | 0d56622002c39fc98340c1bf284b31394532d250 | Source CI entry points reproduced on lukespc under Ubuntu 24.04. Historical verification baseline. The audit branch changes compiler and host software only, with verification models kept separate. |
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

## Adversarial audit from 6be47a7

[Ranked findings](AUDIT_FINDINGS.md) · [clean-checkout procedure](verification/audit/README.md) · [results and versions](verification/audit/results.txt) · [proof boundaries](verification/PROOFS.md)

Experimental branch competition/adversarial-audit. The source and companion RTL files compare byte for byte. No tapeout changes. The previous section describes the earlier package. Audit results below supersede its software limitations where explicitly checked.

- Falsified a physical time subtraction certificate and a two-issue certificate. Fixed interval rounding and rejected unsupported issue widths. The bounded subtraction oracle went from 570 false passes to zero across 3,320 cases. Rejected a negative timer emitted by an ownerless program. Passed 425 resource and validation checks.
- A supplier can match an idle level while an observer waits indefinitely. Model and RTL/gate controls reproduce the difference. Updated the public contract and added a warning. Progress and full compiler refinement remain unproved.
- Repaired biased passive replay and checked 1,089 full-value combinations. Added board bias metadata, initialized spare listeners by default and retained explicit legacy streams. Push-pull valid mismatch now has a documented regression. A separate synchronous monitor retained the overwritten status in simulation. Polling on the frozen chip can still miss it.
- Checked 48 generated arbitration contests with every core read back at both RTL and gates, plus nine UART phase and fault combinations, 24 malformed loader prefixes, push-pull release, status overwrite and edge controls. A generated SPI abort exposed retained MISO on RelWire and the independent assembled PIO peer. A separate enable guard and reload control passed in RTL and gate simulation.
- Added restricted Lean lowering, projection, replay and timer lemmas, and proved the RTL loss and observer induction obligations with two expected negative controls. These assume digital reset semantics and stable role assignment for observer safety. They do not prove arbitrary protocol agreement.
- Clean builds regenerated all 13 archived inputs. Repeated the 353,406-line pin comparison, nine companion tests and 20 peer cases at both RTL and gate level. Verified five historical ZIP digests, the embedded tapeout revision and two PDK blob IDs. Recreated the FPGA bitstream and SDF byte for byte. Mapped tests passed 20/20 plus 11/11 phase cases. No new physical ASIC hardening or connected-device test was performed.

## Remaining work ranked by competition impact

1. Review the skipped enclosure rules and the annotation filter with the physical-design owner. (The 308 over-limit clock leaf buffers are gone in the December 29 layout.)
2. Validate SPI isolation and transient capture on hardware before sharing a bus. Both experimental circuits are outside the bitstream. For external I²C use the [board procedure](verification/fpga/HARDWARE.md), ULX3S 85F, two Picos, pull-ups and an analyzer. The CSV decoder has synthetic tests only.
3. Extend refinement across branch schedules, loops, faults, checked fields, CRC and asynchronous sampling. Require explicit peer progress and timing assumptions. Expand the first-edge warning beyond direct initial statements.
4. Audit the SDK pull interface on a physical board and review the raw-mode compatibility change. Decide whether a future revision needs a persistent hardware event interface.
5. Obtain independent review, approve any publication and check competition registration. The earlier package records January 18, 2027 at 11:59 p.m. AoE. [Competition requirements](https://blog.janestreet.com/protocol-emulator-asic-competition/)

Codex authored and executed the experimental audit over SSH on the PC. Test evidence, formal assumptions, negative controls and historical signoff evidence are identified separately.
