# RelWire adversarial audit

Audit base `6be47a7` on the isolated `competition/adversarial-audit` branch. Hardware baseline `tt-relwire@b8bb452`, 8×4 CMOS5L. The core, top, tapeout configuration and companion repository are unchanged. Codex implemented and ran this audit on the author's PC. Independent human review, a fresh physical hardening run and physical peer measurements remain open.

**Conclusion.** Two inputs produced false timing passes. The closed-bus progress claim also fails with one instruction. The repairs below narrow the public contract and improve tools and diagnostics. No end-to-end correctness theorem follows. Ranking considers the consequence of shipping an incorrect claim or attaching a shared bus. [Rerun guide](verification/audit/README.md) · [Recorded tests](verification/audit/results.txt)

## Ranked findings

### 1. High · physical timing subtraction could pass an impossible requirement · repaired

[round.rw](verification/audit/round.rw) requests 40 ns minus 1 ns between two timer marks. At 20 ns per tick the executable single-issue gap is one tick. The parser rounded both operands up before subtracting, so the certificate passed 20 ns for a 39 ns requirement. The display also used the first literal as the whole specification. This affects source timing, generated constants and the credibility of timing claims. The underlying silicon simply executes the compiled table.

The parser now carries both bounds through expression evaluation, reverses subtrahend bounds, considers all product corners and rounds time division outwards. Unitless division keeps integer semantics. Time-valued divisors are rejected. Compound specifications display their conservative tick requirement. A 40 ns minus 1 ns deadline now rounds down to one tick. [Bounds regression](verification/audit/bounds.ml) checks every positive minuend up to 80 ns and every subtrahend from zero through that minuend, with a fixed one-tick gap. **570 false passes out of 3,320 before, zero after.** Outward rounding can conservatively reject feasible expressions. [Before](verification/audit/before.txt) · [After](verification/audit/after.txt)

### 2. High · a valid closed program can strand observers · claim corrected, runtime limitation remains

[same.rw](verification/audit/same.rw) requests a rising edge on a pulled-high line. One owner, no outside driver, no reaction hazard. The owner checks the final level and reports MATCH. The observer requires an actual transition. Every tick remains high, even after release. Thus the observer's unbounded wait has no exit. The [model](verification/audit/progress.txt) reached PCs 1 and 0. [RTL and gates](verification/audit/edge.py) showed MATCH without aggregate halt after 1,500 clocks. Finite simulation alone cannot establish nontermination. The unchanged wire and the waiting transition rule supply that argument.

The CLI warns about a first direct edge to the idle level. The opposite idle control halts on both designs. Establish a real preamble or opposite idle, and use a deadline plus recovery where a peer may disappear. Nested starts, prior drives and arbitrary peer timing still require review. The corrected [semantics](docs/semantics.md) condition agreement on successful, aligned observations and separate it from progress.

### 3. High · aborted SPI targets retain MISO · external mitigation tested

Select the mode-0 target, allow it to prepare its first bit, deselect before the first clock and stop SCLK. A shared device may now face a second driver. [Generated traces](verification/audit/abort.ml) cut the actual SPI relation before each rising edge. All eight cuts left MISO enabled at tick 500 in the model and in the [assembled PIO control-path interpreter](verification/audit/abort.py). A full frame released both. The independent PIO program blocks at PC 5 waiting for SCLK and ignores CS there. This is a robustness failure outside its original complete-frame contract. No third-party hardware defect is claimed. [All cut points](verification/audit/abort.txt)

The RelWire target likewise waits inside a bit cell before checking final CS. The [external guard](verification/audit/spi_guard.v) gates the enable immediately on deselection and locks out a stale target after a sampled high CS. [RTL and gate tests](verification/audit/guard.py) checked raw OE still high on aborts after 0, 1 and 7 clocks, guarded OE low, reselect blocked, frame reset and reload, then correct eight-bit readback. This tests the enable signal separately from the raw pad. Arm only after idle and restart. CS must be sampled high between transactions. The guard needs external implementation, clock-domain review and board testing. The current bitstream and PIO code still require isolation and restart after abort.

### 4. High · unsupported issue widths produced false certificates · repaired

[issue.rw](verification/audit/issue.rw) executes two zero-delay timers with a one-tick minimum. At issue width two both complete on tick zero. The certifier treated every explicit issue width as one, yielding PASS. The compiler and API now refuse widths other than single issue or the default unlimited mode for certification. Simulation can still explore other positive widths. [Regression](verification/audit/bounds.ml) checks zero actual gap, rejection and the valid single-issue control. The physical core uses single issue.

### 5. High · status can overwrite a real fault · external capture only

[Two SAMPLEs](verification/audit/transient.rw) check an expected low against a high bus then match high on a supplied field. Final status code 1 hides code 7. The aggregate status is a last-event register. No polling interval on a slower host guarantees recovery. [Tests](verification/audit/challenge.py) reproduced the overwrite on RTL and gates. A [separate synchronous monitor](verification/audit/status_capture.v) retained bit 7. It accumulates observed codes 3 through 7, including ownership loss. It cannot recover simultaneous hidden events, distinguish code 6 causes, count repeats or infer their order. Reset both devices before each monitored run and avoid readback during RUN. Frame reset alone leaves the chip's previous status intact. This monitor is outside the ASIC and board image. A durable on-chip event interface would require a separately hardened revision.

### 6. Medium · biased replay and invalid wire values · repaired for passive simulation

One strong high on dominant-low with a pull-down used to record 1 and replay as release, giving 0. Both floating and contended samples disappeared from the binary trace. The [executable tests](verification/ocaml/peers.ml) now preserve the level, and the full-value API replays all 1,089 ordered driver combinations through four drives over three modes and three biases. Use simulate_values and replay_values with identical specifications. The legacy binary API still omits invalid samples. No reconstruction of driver identities or analog floating levels is claimed.

Previously generated images also dropped bias and TTBoardPort selected pull-ups even for SPI's low-idle clock. Generated images now carry BIASES, and the loader calls a supported port's bias setter. [Mock SPI test](verification/audit/host_test.py) checked high, low and two floating entries. Older images retain the pull-up fallback. External FPGA pulls and SDK electrical behavior still need bench verification.

### 7. Medium · spare listeners and malformed host input · repaired by default

A lone 7E1 listener leaves three zero-mask cores checking uninitialized stop literals. The earlier high-level fix left direct stream users exposed. Both entry points now initialize four memories. Explicit raw=True reproduces the old failure and preserves exact historical byte streams. The pin suite checks the clean control and real parity/stop failures. A one-bit input of "2" also silently loaded as zero. [Preflight checks](verification/audit/host_test.py) reject malformed bits and oversized tables before port writes. The 294-byte legacy vector still matches. These checks assume trusted compiled images. Raw commands can alias indices or modify active state. Use frame reset and a complete reload after uncertain framing.

### 8. Medium · ownerless images bypassed validation · repaired

[negative.rw](verification/audit/negative.rw) emitted a constant of −1 because hardware compilation only specialized declared roles. With no roles the checks never ran. Validation and observer specialization now run regardless of owner count. The CLI constructs the image before opening the destination. A structural size check precedes loop expansion. [425 checks](verification/audit/bounds.ml) exercise negative and valid timers, direct and nested word budgets, data memory, constants, repeat counts and billion-iteration inner repeats with empty and nonempty bodies. No general bound on arbitrary source parsing or certification cost was proved.

### 9. Medium · push-pull sample disagreed with prose · contract corrected

[push.rw](verification/audit/push.rw) samples supplied 0 on an idle pull-up without a PUT. The machine binds 1, reports lost ownership and suppresses the following low drive. The model, RTL and gate tests agree. The prior description restricted this rule to dominant wires. The corrected contract covers any valid contradiction. Opposing push-pull requests instead produce contention. No physical arbitration guarantee for push-pull buses is implied.

## Physical risks requiring disposition

[Archive inspection](verification/audit/physical.txt) verified all five ZIP digests, the embedded commit and the netlist. The same **308 clock-buffer leaf pins** exceed fanout 8 at every corner, with 10–18 loads and seven at 18. Count each pin once across corners. This is an unresolved constraint violation. Request a documented clock-tree exception or try tighter sink clustering in a separate flow and rerun extraction, skew, setup/hold, power, DRC, LVS and precheck. Zero final slew and capacitance violations and positive slack do not waive the limit. Worst archived hold margin is only 0.108 ns.

| Archived warning | Disposition |
|---|---|
| Core lines 346 and 349, three width messages | Five-bit skip expands safely. JUMP uses ten-bit arithmetic narrowed to eight bits. Valid compiled destinations fit the 128-word store. Malformed words may wrap. |
| Top lines 226–229 and 277, five width messages | Modulo four fits two bits. Comparison against the generate index widens the core selector. Benign for NC=4. |
| Top lines 40, 50, 76, 87 and 237, five unused items | Spare pins, testbench phase marker and scratch byte are inert. Address bit 7 is dropped, so raw address 128 aliases 0. Event address is unavailable externally. Constrain loader input and retain the diagnostic caveat. |
| Core lines 119–120, five unused aliases | Dead timing-table names. No hardware change needed. |
| GRT-0281 and RSZ-0065 | Clock net reported 4,601 terminals during routing. Review clock-tree fanout above. The 4,688 µm wire-length advisory alone establishes no failing path. Recheck after any resizing. |
| DRT-0349 | Seven unsupported enclosure rule messages. Review the skipped LEF rules against the authoritative PDK deck. Zero archived final routing and Magic DRC counts do not prove identical rule coverage. |
| ORD-0039 and ODB-0220 | Python startup ignores .openroad and the LEF parser ignores an obsolete wire-extension statement. Low impact for this archived automated run. |
| Annotation and route iterations | 222 raw unannotated nets per corner, zero after flow filtering. Check the filtering policy before independent signoff. Interim DRC counts 111, 11 and 7 resolved to zero. |

## What the formal checks leave open

The [proof audit](verification/PROOFS.md) distinguishes local agreement, progress and actual compiler refinement. A timer-only theorem and a two-instruction decoder cannot establish arbitrary instruction correctness. The full existing suite also found no out-of-bound measured distance among 7,666 sampled timing pairs. Only 1,896 of 4,278 certificate lines had measured pairs. Unexercised constraints supply no empirical evidence.
