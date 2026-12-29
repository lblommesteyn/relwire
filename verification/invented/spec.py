# SPDX-License-Identifier: Apache-2.0
"""Invent wire protocols. This file knows nothing about RelWire.

draw(seed, i) returns protocol i as a plain dict. message(spec, rng) picks the
bits both parties send, and cells(spec, values) lists what must appear on the
wire, bit by bit, with the party that owns each bit. Party A speaks first.
"""
import random

FAMILIES = [("clocked", 50), ("async", 20), ("biphase", 10), ("slots", 10), ("interval", 10)]


def pick(rng, pairs):
    return rng.choices([p[0] for p in pairs], [p[1] for p in pairs])[0]


def log_ns(rng, lo, hi):
    return int(round(lo * (hi / lo) ** rng.random(), -1))


def draw_check(rng, owner):
    if rng.random() < 0.4:
        return dict(kind="check", width=1, poly=1, init=0, invert=rng.random() < 0.5, owner=owner)
    w = rng.randint(3, 16)
    return dict(kind="check", width=w, poly=rng.getrandbits(w) | 1,
                init=rng.choice([0, (1 << w) - 1]), invert=rng.random() < 0.5, owner=owner)


def draw_items(rng, both):
    """fields, constants, ACKs, an optional either/or, and optional checks"""
    who = lambda: "A" if not both or rng.random() < 0.6 else "B"
    items, last = [], None
    n = rng.randint(1, 5)
    fork = rng.randrange(n) if rng.random() < 0.3 else None
    early = rng.randrange(n) if n > 1 and rng.random() < 0.08 else None
    width = lambda: rng.choice([1, 2, 3, 4, 5, 6, 7, 8, 8, 8, 10, 12, 16, 24])
    for i in range(n):
        if i == fork:      # one bit on the wire decides what comes next, and from whom
            arms = []
            for _ in range(2):
                o = who()
                arms.append([dict(kind="field", width=width(), owner=o)])
                if both and rng.random() < 0.4:
                    arms[-1].append(dict(kind="ack", level=rng.getrandbits(1), owner="B" if o == "A" else "A"))
            items.append(dict(kind="fork", owner=who(), arms=arms))
            last = None
        elif rng.random() < 0.25:
            last = who()
            items.append(dict(kind="const", bits=[rng.getrandbits(1) for _ in range(rng.randint(1, 8))], owner=last))
        else:
            last = who()
            items.append(dict(kind="field", width=width(), owner=last))
        if both and last and rng.random() < 0.25:
            items.append(dict(kind="ack", level=rng.getrandbits(1), owner="B" if last == "A" else "A"))
        if i == early:
            items.append(draw_check(rng, who()))
    if rng.random() < 0.6:
        items.append(draw_check(rng, who()))
    return items


def draw(seed, i):
    rng = random.Random("%s:%d" % (seed, i))
    f = pick(rng, FAMILIES)
    s = dict(id=i, family=f, skew=0.0)
    if f == "clocked":
        s["drive"] = pick(rng, [("push_pull", 65), ("open_drain", 35)])
        s["lines"] = pick(rng, [("shared", 65), ("split", 35)])
        s["clock_idle"] = 1 if s["drive"] == "open_drain" else rng.getrandbits(1)
        s["sample_edge"] = rng.randint(1, 2)                # of the two edges in a bit
        s["data_idle"] = 1 if s["drive"] == "open_drain" else rng.getrandbits(1)
        s["framing"] = rng.choice(["select_low", "select_high", "none"] + (["start"] if s["lines"] == "shared" else []))
        # start: A moves the data wire while the clock rests, and holds it for half a period
        s["clock_owner"] = "A" if s["framing"] == "none" or rng.random() < 0.75 else "B"
        s["half"] = log_ns(rng, 500, 20000)                 # 25 kbit/s to 1 Mbit/s
        s["items"] = draw_items(rng, True)
        if s["framing"] == "none" and s["sample_edge"] == 1:  # nothing tells B to start: A must
            s["items"][0]["owner"] = "A"
    elif f == "async":
        s["lines"] = rng.choice(["shared", "split"])
        s["idle"] = pick(rng, [(1, 75), (0, 25)])
        s["bit"] = log_ns(rng, 2000, 100000)                # 10 to 500 kbit/s
        s["data_bits"], s["stop_bits"] = rng.randint(5, 9), rng.randint(1, 2)
        s["parity"] = pick(rng, [(None, 60), ("even", 20), ("odd", 20)])
        s["chars"] = [rng.randint(1, 4), rng.choice([0, 1, 2, 3])]
        s["gap"] = rng.randint(2, 20)                       # bit times before B replies
        s["check"] = None
        if rng.random() < 0.4:                              # one more character: a CRC over the data so far
            w = s["data_bits"]
            s["check"] = dict(kind="check", width=w, poly=rng.getrandbits(w) | 1, init=rng.choice([0, (1 << w) - 1]),
                              invert=rng.random() < 0.5, owner="B" if s["chars"][1] else "A")
    elif f == "biphase":
        s["one_is"] = rng.choice(["rising", "falling"])     # the mid-bit edge of a 1
        s["half"] = log_ns(rng, 1500, 50000)
        s["bits"] = [rng.randint(4, 32), rng.choice([0, 0, 4, 8, 16])]
        s["gap"] = rng.randint(4, 20)                       # half bits before B replies
        s["check"] = draw_check(rng, "B" if s["bits"][1] else "A") if rng.random() < 0.5 else None
    elif f == "slots":                                      # A opens every slot by pulling the wire low
        s["slot"] = log_ns(rng, 15000, 150000)
        s["open"], s["sample"], s["hold"] = rng.uniform(.05, .15), rng.uniform(.22, .4), rng.uniform(.7, .85)
        s["presence"] = rng.random() < 0.5
        s["items"] = draw_items(rng, True)
    else:                                                   # interval: a mark, then a short or a long space
        s["idle"] = rng.getrandbits(1)
        s["mark"] = log_ns(rng, 5000, 100000)
        s["short"] = int(round(s["mark"] * rng.uniform(1, 2), -1))
        s["long"] = int(round(s["short"] * rng.uniform(1.8, 3), -1))
        s["width"] = rng.randint(4, 32)
        s["check"] = draw_check(rng, "A") if rng.random() < 0.5 else None
    if f != "clocked":
        s["skew"] = round(rng.uniform(-0.005, 0.005), 5)    # the other device's clock error
    return s


def crc(c, bits):
    """Textbook bit-serial CRC; the result in the order it is sent."""
    r, w = c["init"], c["width"]
    for b in bits:
        top = (r >> (w - 1)) & 1
        r = (r << 1) & ((1 << w) - 1)
        if top ^ b:
            r ^= c["poly"]
    if c["invert"]:
        r ^= (1 << w) - 1
    return [(r >> (w - 1 - k)) & 1 for k in range(w)]


def layout(s):
    """The message as a list of items, for families that do not draw one directly."""
    if "items" in s:
        return s["items"]
    chk = [s["check"]] if s.get("check") else []
    if s["family"] == "async":
        return [dict(kind="field", width=s["data_bits"], owner=o) for o, n in zip("AB", s["chars"]) for _ in range(n)] + chk
    if s["family"] == "biphase":
        return [dict(kind="field", width=n, owner=o) for o, n in zip("AB", s["bits"]) if n] + chk
    return [dict(kind="field", width=s["width"], owner="A")] + chk


def named(items, prefix="f"):
    """(name, item) for each item, arms included"""
    for k, it in enumerate(items):
        yield prefix + str(k), it
        if it["kind"] == "fork":
            for a, arm in enumerate(it["arms"]):
                yield from named(arm, "%s%d%s" % (prefix, k, "xy"[a]))


def message(s, rng):
    """Random bits for every field and every fork."""
    v = {}
    for name, it in named(layout(s)):
        if it["kind"] == "field":
            v[name] = [rng.getrandbits(1) for _ in range(it["width"])]
        elif it["kind"] == "fork":
            v[name] = [rng.getrandbits(1)]
    return v


def cells(s, v):
    """[(owner, bit, name, index, kind)], in wire order. Checks cover every field,
    constant and fork bit since the previous check; ACKs are not covered."""
    out, seen = [], []

    def walk(items, prefix="f"):
        for k, it in enumerate(items):
            name, o = prefix + str(k), it["owner"]
            if it["kind"] in ("field", "fork", "const"):
                bits = it["bits"] if it["kind"] == "const" else v[name]
                seen.extend(bits)
            elif it["kind"] == "ack":
                bits = [it["level"]]
            else:
                bits = crc(it, seen)
                del seen[:]
            out.extend((o, b, name, j, it["kind"]) for j, b in enumerate(bits))
            if it["kind"] == "fork":
                out.append((None, None, name, 0, "arm"))
                walk(it["arms"][0 if bits[0] else 1], "%s%d%s" % (prefix, k, "x" if bits[0] else "y"))
                out.append((None, None, name, 0, "join"))
    walk(layout(s))
    return out
