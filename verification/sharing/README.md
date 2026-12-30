# Does sharing one program save memory?

RelWire stores one program that every role runs. The usual alternative is one
program per role. This compares the two on the 1,000 invented protocols from
[`../invented`](../invented/README.md), using the same draw.

*This section was committed before the comparison was run.*

## Method

Both sides use the same instruction set, so the only thing that changes is sharing.

* **Shared:** one program. 26-bit words, which include a 2-bit role number.
* **Separate:** one program per role. 24-bit words: without sharing there is no
  role number to store.

Both go through the same optimizer in [`size.py`](size.py): every loop is unrolled,
dead instructions are dropped, waits are merged, and the smallest set of loops is
found again. A separate program also gets what only it can have. Letting go of a
wire it never drove is dropped, and neighbouring fields can share a loop even when
different parties send them.

| build | what it stores |
|---|---|
| shared | one program: A, B and the listener |
| two full | A and B. The listener reuses B's program with its outputs muted |
| three full | A, B and the listener |
| two lean | A and B, no listener. They do not check their own bits on the wire, so they cannot notice a lost arbitration or a collision there, and they skip waits they do not need |

Only the 906 protocols that work are counted. Every program must also work on the
RTL with two different messages: each role on its own chip together, then A and B
each against the independent device. A lean program that fails is replaced by the
full one, and that is counted.

The timing table is left out. That favours the separate programs, which may need
one table each.

## What would count as a loss

The claim is that sharing saves memory once a chip has to play both sides. It
fails if the median protocol needs no more bits as **two full** programs than
shared. **Two lean** is the hardest comparison and is reported whatever it says.

Predictions: two full about 1.7 times the shared size, three full about 2.5, two
lean about 1.4. For a single role, a separate program should be smaller than the
shared one nearly every time.

A second table hands B's part of a message to one, two or three different parties
on a shared open-drain wire, and compares one shared program with one full program
per party. It is limited to four roles because the chip is.

## Result

**Sharing saves memory.** Two separate programs take 1.65 times the bits of one
shared program at the median, and more than the shared one in all 896 protocols
counted.

| build, against shared | median | middle 80% | larger than shared |
|---|---:|---:|---:|
| two full | 1.65 | 1.54 to 1.75 | 896 of 896 |
| three full | 2.35 | 2.13 to 2.50 | 896 of 896 |
| two lean | 1.58 | 1.14 to 1.68 | 893 of 896 |
| side A only, lean | 0.81 | 0.56 to 0.92 | 0 of 896 |
| side B only, lean | 0.74 | 0.58 to 0.83 | 0 of 896 |

**A chip that only ever plays one side is better off with a separate program.** The
shared one was larger every time. Sharing pays from the second role on.

The gap grows with the number of parties. 378 open-drain protocols, one full
program per party:

| parties | median | middle 80% |
|---:|---:|---:|
| 2 | 1.76 | 1.66 to 1.81 |
| 3 | 2.43 | 2.13 to 2.55 |
| 4 | 3.07 | 2.60 to 3.29 |

The saving is smallest for UART-style protocols, where two lean programs take only
1.14 times the shared size. There the two sides do have little in common: one waits
for a start bit, the other counts out time.

Of the 896, 831 fit in the chip's 128 words as two full programs. All fit shared.

The predictions were 1.7, 2.5 and 1.4. Lean programs did worse than expected.

### Read this before quoting it

* **It compares our instruction set with itself.** It isolates sharing. It is not a
  comparison with Raspberry Pi's PIO, whose 16-bit words are smaller. That one is in
  [the report](../REPORT.md#program-size-and-timing).
* **The shared programs here are smaller than what `relwirec` emits today:** 29
  words at the median against 32. Against today's output, two full programs take
  1.49 times the bits and are larger in 833 of 896.
* **It is program memory only.** Not chip area, timing tables or data memory.
* The programs come from one translator, so habits of that translator are in both
  sides.
* 10 of the 906 are left out, because a rewritten program failed one of its runs. In
  8 of them side B broke against the device, in 2 the shared rewrite did.
* In 81 protocols a lean program failed, so one side stayed full.

## Running it

```
python3 verification/sharing/check_sim.py --seed dev --count 60
python3 verification/sharing/size.py --seed SEED --out results.jsonl
python3 verification/sharing/size.py --seed SEED --parties --count 5000 --out parties.jsonl
```

SEED is the `randomness` in [`beacon.json`](../evidence/invented/beacon.json). It
needs dune, Verilator 5, a C++ compiler and Python 3.9, and takes a few minutes on
16 threads. `check_sim.py` also needs Icarus.

The simulator is the chip's RTL built with Verilator, because Icarus would take
hours. [`check_sim.py`](check_sim.py) runs both on the same programs: 129 runs, 6 of
them ending in a fault, clash or stall, and no difference in anything they report.
Practice used the seed `dev`. It led to two changes before the real draw, both in
favour of the separate programs: the optimizer may keep a needless instruction when
that makes a loop shorter, and a failed lean pair is retried with one side full.
Results are in [`../evidence/sharing`](../evidence/sharing).
