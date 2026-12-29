# RelWire on real wires, with an Arduino Uno

The chip's RTL, still running in a simulator, reads and writes a real I2C target.
The target is the ATmega328P's own I2C peripheral, driven by the stock Arduino
`Wire` library.

```
computer                         Arduino Uno
RTL in Icarus  --USB, each tick-->  D2, D3   pull the wires low or let go
   ^                                  |  |   two jumpers
   |                                 A5  A4   I2C peripheral + Wire library
   +--------levels read back--------  D2, D3
```

1. Connect **D2 to A5** (SCL) and **D3 to A4** (SDA).
2. Upload the sketch:
   `arduino-cli compile -u -b arduino:avr:uno -p PORT host/uno/relwire_uno`
3. Run `python3 host/uno/run.py PORT` (needs `iverilog`, no OCaml).

It checks the jumpers, then writes a byte, reads a byte, and calls an address
where nobody is. All four cores and the Wire library must agree on each one.
`--write 3C --reply 81` tries other bytes.

**What this shows:** the chip's logic, running a compiled RelWire program,
completes I2C transactions with hardware and software we did not write.

**What it does not show:** silicon, an FPGA, or speed. The simulator stops every
tick while the Uno moves the wires, so a transaction takes about 8 seconds
instead of 0.4 ms.

`i2c_rw_image.py` is the compiled `examples/i2c_rw.rw`. To rebuild it:
`dune exec relwirec -- examples/i2c_rw.rw --emit-image host/uno/i2c_rw_image.py`.
[Recorded runs](../../verification/evidence/uno-i2c.txt).
