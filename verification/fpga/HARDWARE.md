# External-device bring-up

The generated board image targets a **ULX3S LFE5U-85F, CABGA381, speed grade 6** with the 25 MHz oscillator and v2 GPIO mapping. One logical tick is 440 ns. The board result is post-route static timing. A physical transfer remains to be measured. Source pin names follow the [ULX3S project constraints](https://github.com/emard/ulx3s/blob/master/doc/constraints/ulx3s_v20.lpf).

Use one ULX3S, two 3.3 V Raspberry Pi Picos with headers, USB data cables, jumper leads and two 4.7 kΩ resistors for a short low-capacitance I²C bus. Power each board by its own USB cable and connect grounds. Connect Pico A GP0–7 to ULX3S gp[0–7], GP8–15 to gn[0–7], GP16 to gp[8] (strobe), GP17 to gp[9] (frame), GP18 to gn[8] (reset). Connect Pico B GP5 to gn[9] (SCL) and GP4 to gp[10] (SDA). Pull both protocol wires to **one** 3.3 V rail. Verify connector orientation against the board schematic before applying power. Leave the remaining protocol pins disconnected for this case.

From the source root, run verification/fpga/build.sh with Yosys, nextpnr-ecp5 and ecppack installed. Configure FPGA SRAM with the generated ulx3s.bit using the board's normal programmer. Generate i2c_image.py with `dune exec relwirec -- examples/i2c_ns.rw --tick-ns 440 --emit-image i2c_image.py`. Copy this image, host/relwire_tt.py and pico_loader.py to Pico A. Start with `import pico_loader; pico_loader.run()`. This uses on-FPGA roles and verifies loader/readback wiring.

For the external test run `pico_loader.run(external=True)` on A, then promptly run the following on Pico B. Power-up and loader time must elapse before the first START. Use a logic analyzer on SCL and SDA to record the transaction. The FPGA target program ACKs its configured transaction without filtering addresses, so skip address scans. Readback must match the address byte A6, payload 5D and both low ACKs.

```python
from machine import Pin, I2C
bus = I2C(0, scl=Pin(5), sda=Pin(4), freq=100_000)
assert bus.writeto(0x53, bytes([0x5d])) == 1
```

## Digital FPGA simulation

A physical board is optional for the mapped functional tests. Use the environment in [REPRODUCE.md](../REPRODUCE.md) and the ECP5 cell library distributed with Yosys 0.33. Run from the source root.

```sh
verification/fpga/simulate.sh
```

The script synthesizes the actual board wrapper, reimports its ECP5 JSON, emits a Verilog netlist and runs the independent cocotb peers in Icarus. To reuse the precise synthesis input to nextpnr, pass the JSON produced by build.sh. To check 400 kHz START alignment, run the second command.

```sh
verification/fpga/simulate.sh build/fpga/relwire-ecp5.json
RELWIRE_PHASE_SWEEP=1 COCOTB_TEST_FILTER=board_i2c_phase verification/fpga/simulate.sh build/fpga/relwire-ecp5.json
```

The DUT receives a 40 ns clock. The fixed-tick programs and their peers run at half the corresponding 50 MHz protocol rates. The physical-time I²C image uses 440 ns ticks and the UART 9,600-baud receiver uses 236 ticks per bit. The external peers for those cases keep their absolute rates. The phase sweep moves START by 40 ns per case, covering one full logical tick at a fixed subcycle phase. The 400 kHz input uses 1.5 µs low and 1.0 µs high. No analog edge or metastability model is applied.

The simulator uses Yosys ECP5 LUT, carry, RAM, mux and register models, generic tri-state buffers, and a local functional model of the one unregistered unsigned MULT18X18D. The model rejects unsupported signed or cascaded input modes. The board wrapper's bidirectional pins connect to weak biases and independent external drivers. Output-release assertions also inspect the mapped enable net. The separate nextpnr static timing result covers routed delays. This simulation evaluates the synthesized logic before placement and routing.

## Independent capture check

Run the external 100 kHz write above after each cold start and reload. Export one transaction per CSV with header `time_ns,scl,sda`, integer nanoseconds and binary levels. Include idle before START, every transition and the final STOP. Resolve simultaneous edges at a higher capture rate before decoding. Save the raw waveform, board revision, bitstream hash, pull values, requested rate and all four core readbacks. The loader helper prints configured cores. Read spare listeners with chip.fields before the next load. Repeat at 400 kHz and record any stretching and errors separately.

Run `python3 verification/fpga/decode_i2c.py capture.csv`. The decoder checks address byte A6, payload 5D, ACKs and STOP and reports shortest observed clock period. It does not certify setup/hold or analog margins. Its `--self-test` uses synthetic data exclusively. No physical transfer is included here.

A separate SPI abort experiment needs an external enable gate between target MISO and a shared bus. The audit guard is simulation-only. Confirm release on an isolated target before connecting other drivers. The current board bitstream contains neither the guard nor the status capture monitor.
