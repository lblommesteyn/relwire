# RelWire and PIO

Raspberry Pi's PIO is the obvious thing to compare RelWire with: a small programmable
block that drives and reads pins with exact timing. This is where each one is better.

**If you need one side of a protocol, and speed, use PIO.** It is 8 to 22 times faster at
the same clock, and usually smaller. RelWire is for playing several sides, or listening to
all of them, from one program.

## Size

Program memory in bits. PIO words have 16 bits and RelWire words have 26. The PIO programs
are Raspberry Pi's [examples](https://github.com/raspberrypi/pico-examples/tree/0d62f75bafc2c8120d3276c3343d1a9195e909e9/pio),
apart from the SPI target, which is [ours](../verification/evaluation/pio/spi_participant.pio).

| protocol | PIO | what that covers | RelWire, every side and a listener |
|---|---:|---|---:|
| UART | 208 | sender, receiver | 338 |
| Manchester | 192 | sender, receiver | 208 |
| SPI with chip select | 320 | controller, and one program for target or listener | **260** |
| I2C | 288 | controller only, fed by the processor | 650 |
| 1-Wire | 272 | master only | 546 |

PIO is smaller in every row except SPI. The last two rows do not cover the same work, so
they are not a fair fight in either direction: we did not write PIO targets for them.

## Speed

The fastest setting where 200 random messages arrive on every core and the bit timing on
the wire is right, with the cores on one simulated chip at 50 MHz. The PIO column is the
cycles per bit its example program takes, at the same clock.

| protocol | RelWire | PIO | PIO is faster by |
|---|---:|---:|---:|
| UART | 758 kbit/s | 6.25 Mbit/s | 8 times |
| Manchester | 350 kbit/s | 4.17 Mbit/s | 12 times |
| SPI | 568 kbit/s | 12.5 Mbit/s | 22 times |

PIO runs one instruction per clock cycle. RelWire runs one per 11 cycles, because four cores
take turns at one memory and all of them look at the wires at the same instant. An outside
device that needs time to respond lowers RelWire's rates further.

RelWire's Manchester bits come out one clock tick longer than the program asks for. A receiver
that follows the edges does not mind, and the rate above is the real one.

## What each one gives you

| | PIO | RelWire |
|---|---|---|
| another side of the protocol | another program | another role setting, same program |
| a passive listener | another program | a core with no role |
| losing a bus to another sender | written into the program | built in: the core lets go and keeps listening |
| proof that timing meets a spec | up to you | `relwirec --certify` |
| long streams | FIFOs and DMA | one message per run |
| checksums | up to the processor or program | up to 16 bits, in hardware |
| silicon | shipping | not yet |

No PIO hardware was timed. RelWire's numbers come from its RTL.

## Running it

Sizes: [`count.py`](../verification/evaluation/count.py) for UART, SPI, I2C. The PIO Manchester
and 1-Wire programs were counted from their source (6 and 6 instructions, and 17).
Speeds, with the simulator from [`web/`](../web/README.md):

```
python3 verification/evaluation/speed.py images.json
node verification/evaluation/speed.mjs chip.wasm images.json
```

[Output](../verification/evidence/speed.txt).
