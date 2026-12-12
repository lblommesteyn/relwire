# ULX3S post-route clock sweep

Keep the board at 25 MHz. The seed 1 ECP5-85F grade 6 route has a 27.408 ns register path between run-length counters, giving 12.592 ns of period margin at 25 MHz. The router estimates 36.49 MHz. Above that rate the design misses static timing even when a particular program still produces the expected output.

All 13 pinned workloads matched the RTL at the pins and status outputs at both 40,000 ps and 14,286 ps. The [sweep](../../evidence/fpga-timing.csv) has 112 runs covering 111 distinct program and period combinations. Two SPI requests rounded to the same period. Only selected workloads were swept further. Frequencies are rounded below. Each adjacent pair is one simulator half-period step apart.

| Observation | Last matching period | First mismatch | Symptom |
|---|---:|---:|---|
| SPI register trace vs 25 MHz | 18,596 ps (53.775 MHz) | 18,594 ps (53.781 MHz) | Core 0 run_len FF Q_5 reads 0 instead of 1 at edge 2333. Pins still match throughout. |
| CAN CRC arbitration pins vs RTL | 13,512 ps (74.008 MHz) | 13,510 ps (74.019 MHz) | Pin 0 low instead of high at cycle 23263, status 8a |
| SPI full duplex pins vs RTL | 13,422 ps (74.505 MHz) | 13,420 ps (74.516 MHz) | Pin 3 low instead of high at cycle 1868, status 88 |

[Register diagnostics](../../evidence/fpga-registers.txt) sample 1,144 FF states just before each rising edge, skipping 20 startup edges. They exclude distributed RAM. Edge numbers count from power up, starting at zero. Pin cycles start after loading. Comparing the adjacent CAN traces finds a core 1 dmem FF Q_48 difference at edge 5769, during loading. SPI similarly differs in core 1 dmem FF Q_52 at edge 1233 across its pin boundary. The entire transaction uses the swept clock, including loading. These failures cannot be attributed solely to protocol execution. The SPI run_len difference occurs during execution and can be invisible to this program.

## Scope

The testbench sends the same pin loader stream to the routed model and the RTL wrapper. It compares status and four biased bidirectional pins on rising edges through execution, stop and all 32 readback requests. Unknown samples fail. It checks agreement with RTL for these vectors. Independent peers are covered separately in [mapped simulation](../HARDWARE.md).

This is a custom Icarus propagation-delay experiment for this specific packing. The generator reads nextpnr JSON and the maximum values of the 1 ps SDF INTERCONNECT and IOPATH entries. It combines route and cell delay on each modeled input to an output equation with inertial Verilog delays and models clock-to-Q separately. The multiplier is specialized for this constant operand. Missing arcs contribute zero. The model omits SETUPHOLD checks, clock uncertainty, analog effects and environmental variation. It can suppress glitches or miss violations. This is neither vendor timing signoff nor a hardware measurement. A finite sweep cannot establish monotonicity or a safe overclock.

## Repeat on the pinned toolchain

Use [the specified versions](../../REPRODUCE.md) and sibling tt-relwire at b8bb452. Run from the relwire root. The regenerated configuration matched the original byte for byte.

```sh
verification/fpga/build.sh
t=verification/fpga/timing
out=build/fpga
v=../tt-relwire/test/gl_pins
"$t/compile.sh" "$out"
python3 "$t/sweep.py" "$out/sim" "$v" "$(cut -d' ' -f1 "$v/cases.txt" | paste -sd,)" 25 70
python3 "$t/sweep.py" "$out/sim" "$v" can_crc_arbitration 74 74.008 74.02
"$t/spi_trace.sh" "$out" 9298 9297 6711 6710
for h in 6756 6755; do
  vvp "$out/sim" +dir="$v/cases/can_crc_arbitration" +bytes=740 +cycles=88000 +half="$h" +trace="$out/can$h.txt"
done
python3 "$t/diff.py" "$out/registers.txt" "$out/can6756.txt" "$out/can6755.txt" 20
```

Sweep arguments are MHz. Trace arguments are half-periods in ps. FAIL rows are experimental outcomes and do not cause the sweep to exit early. To replay other points use the requested frequencies in the CSV. The full route inputs have these SHA-256 digests.

```
510910838fd50230a2da0bd189cee60bee5d2561980500269cb07294d18ccc14  route.config
47a10af59a74322b22544b25e51a79981646be9387888ee41de3b8443b08d192  route.json
e32a4b729d535bacbdac8551e1eff90c8d748c270511805c520bedabd62b3677  route.sdf
```
