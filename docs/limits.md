# What RelWire can and cannot express

One program runs every role, and the cores share nothing but the wires. So the
question is what a single program can say when every core has to follow it by
watching.

## The rule

**A bounded conversation fits in one program exactly when the wire's past decides
who acts next.**

Both directions are proved in Lean, in
[`Limits.lean`](../verification/limits/Limits.lean):

* **Enough.** Take any conversation of at most *n* bits in which the bits already
  sent settle whose turn it is, or that it is over. Some program does exactly that.
* **Needed.** If whose turn it is depends on something only one side knows and has
  not yet put on the wire, no program does it.

This is why the compiler only allows a branch on a bit that has been sampled. The
rule is not caution: without it the cores could disagree about what happens next.

The proof is about values and turns. It leaves out time, lost bits and memory, so
a program can exist and still be too long or too slow for this chip.

## The rule in practice

A sender that holds the wire for a long or a short pulse, depending on a secret
bit, breaks the rule as written, and the compiler refuses it
([example](../verification/limits/private_pulse_width.rw)).

It can still be sent. Look at the wire halfway: if the pulse is over by then it was
short. That look is a sample, so the decision is now public and the program may
branch on it. Of the 103 invented protocols that send bits as a short or a long
space, 102 work this way.

| fits | does not fit |
|---|---|
| a read bit decides who sends next | a length field that sets how many bytes follow, without a branch for each length |
| arbitration: the wire decides who carries on | messages with no upper limit |
| an ACK or NACK changes what follows | choosing what to do from data the wire has not shown |
| pulse widths, by looking halfway | two independent conversations at once in one program, such as full-duplex UART |

## Where this chip stops

94 of the [1,000 invented protocols](../verification/invented/README.md) did not
work. None of them failed because of the rule: all 94 ran out of room or speed.

| what ran out | protocols |
|---|---:|
| speed: works five times slower | 64 |
| data memory: more than 64 bits per core | 23 |
| program memory: more than 128 instructions | 7 |

That says little about how often real protocols break the rule. The generator only
draws conversations that keep it, apart from the pulse widths above.

Most of the speed failures are clocked protocols (49 of 64), and 43 of those 49 were
drawn above 500 kbit/s. In 36 of the 49 the chip failed as side B against the
independent device.

The speed limit is not a sharp line. Given ten more messages each, 8 of the 906 that
worked fail on some of them, all clocked and above 500 kbit/s.

A larger memory or a faster tick would move these limits. The rule would stay.
