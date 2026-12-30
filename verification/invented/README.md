# A thousand protocols nobody has seen

The chip should run protocols it was not designed for. Picking examples ourselves
proves little, so a program invents them, and the draw is made in public after
everything else is fixed.

```
python3 verification/invented/run.py --seed SEED --count 1000   # needs dune, iverilog, Python 3.9
python3 verification/invented/run.py --seed SEED --show 17      # one protocol and its program
```

## Result

Frozen at commit `9b18c57`; drand round 6770087, published after it; 1,000 protocols,
one run, nothing dropped. The RTL is the one in the submission.

| family | works | too fast | does not fit | wrong |
|---|---|---|---|---|
| clocked | 447 | 49 | 15 | 0 |
| async | 163 | 11 | 10 | 0 |
| biphase | 99 | 3 | 0 | 0 |
| slots | 95 | 0 | 5 | 0 |
| interval | 102 | 1 | 0 | 0 |
| **all** | **906** | **64** | **30** | **0** |

* 733 of the 906 run with no help. For the other 173 the host works out a check
  field, inverts the data, or both (69, 51 and 53).
* 43 of the 49 clocked protocols that were too fast were drawn above 500 kbit/s.
  At or below it, 400 of the 406 that fit work.
* A device that sent one wrong bit under a checksum was caught in 250 of 250 tries.
* The median program is 31 instructions, the longest 119.
* The draw sent each protocol one message. Afterwards we sent each of the 906 ten
  more ([`more_messages.py`](more_messages.py)): 898 pass every one. The other 8 are
  clocked protocols above 500 kbit/s that fail for some messages, and every failure
  works five times slower. They sit right at the speed limit.

Every result, the beacon's answer and the printed summary are in
[`../evidence/invented`](../evidence/invented). Repeat it with the `randomness` in
`beacon.json` as the seed. Practice found one compiler bug: a `toggle` of a
checksum bit compiled and sent the wrong bits. It is now refused.

## What gets invented

[`spec.py`](spec.py) draws each protocol from five families. It knows nothing
about RelWire, and draws speeds and sizes the chip cannot reach.

| family | share | what varies |
|---|---|---|
| clocked | 50% | clock polarity and sampling edge, who owns the clock, one or two data wires, push-pull or open drain, select / start / no framing, 25 kbit/s to 1 Mbit/s |
| async | 20% | idle level, 5 to 9 data bits, parity, stop bits, a reply after a gap, 10 to 500 kbit/s |
| biphase | 10% | Manchester in both polarities, a reply, 10 to 333 kbit/s |
| slots | 10% | 1-Wire style, all timings drawn, optional reset and presence |
| interval | 10% | a mark, then a short or long space, as in infrared remotes |

Messages mix fields from both sides, constants, ACKs, a bit that decides what
comes next and from whom, and checksums of 1 to 16 bits with any polynomial.

## How one is judged

[`to_rw.py`](to_rw.py) turns a description into one RelWire program, mechanically.
That program runs on the chip's RTL, through its pins:

1. **both**: cores play A and B, a third core listens.
2. **as A**, then **as B**: the chip plays one side against an independent device.
3. **liar**: where the chip checks a checksum the device sends, the device flips
   one data bit, and the chip must report it.

The device and a passive witness are built from the description by
[`device.py`](device.py), which shares no code with the compiler, the model or the
translator. They act in nanoseconds; outside the clocked family the device's clock
is off by up to 0.5%. A protocol **works** only if the witness, the device and
every core hold exactly the intended bits, no core reports a fault, every core
finishes, and nothing fights over a wire. Otherwise it is one of:

* **does not fit**: the compiler refused it (64 data bits, 128 instructions, 8 constants).
* **too fast**: it fails, but works five times slower.
* **wrong**: it fails at both speeds. That is a bug somewhere.

## What it does not show

* The families are ours. A protocol outside them is not covered.
* The translator and the device have the same author, so a shared misreading of a
  description is possible.
* The chip as clock owner may run slower than the drawn rate; as the other side it
  has to keep up with the device at the full rate.
* The chip has one checksum register. Where a protocol needs a second check, or
  sends its data inverted, the host works that out. The summary counts these.
* This is RTL simulation, not silicon.

## The draw

Practice runs used the seeds `dev`, `dev2` and `dev3`. The generator, translator,
device, compiler and chip were then frozen in one commit. The seed is the
`randomness` of the first round of the [drand](https://drand.love) default chain
(genesis 1595431050, one round every 30 s) that falls at least two minutes after
that commit's committer time, so it did not exist when the commit was made.
