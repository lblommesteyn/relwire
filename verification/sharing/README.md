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
