# SPDX-License-Identifier: Apache-2.0
"""The other end of the wire, built from the protocol description alone.

script(spec, values, me) returns the steps for one party (me = "A" or "B") or a
passive witness ("W"), run by the small sequencer in tb_invented.v. It shares no
code with the compiler, the model or the translator.
"""
from spec import cells

END, DRIVE, RELEASE, AT, EDGE, MARK, SAMPLE = range(7)


def wires(s):
    """[(name, resolution, idle)] in pin order"""
    if s["family"] == "clocked":
        r = "dominant_low" if s["drive"] == "open_drain" else "push_pull"
        w = [("CLK", r, s["clock_idle"])]
        w += [("D", r, s["data_idle"])] if s["lines"] == "shared" else [("DA", r, s["data_idle"]), ("DB", r, s["data_idle"])]
        if s["framing"].startswith("select"):
            w.append(("SEL", "push_pull", 1 if s["framing"] == "select_low" else 0))
        return w
    if s["family"] == "async" and s["lines"] == "split":
        return [("DA", "push_pull", s["idle"]), ("DB", "push_pull", s["idle"])]
    if s["family"] == "slots":
        return [("D", "dominant_low", 1)]
    if s["family"] == "biphase":
        return [("D", "push_pull", 1 if s["one_is"] == "rising" else 0)]
    return [("D", "push_pull", s["idle"])]


def on_wire(s, v):
    """cells with a turnaround wherever a push-pull wire changes hands"""
    shared = s["family"] == "clocked" and s["lines"] == "shared" and s["drive"] == "push_pull"
    out, last = [], "A" if s.get("framing") == "start" else None
    for o, b, name, j, kind in cells(s, v):
        if kind == "arm":
            continue
        if kind == "join":
            last = "?"
            continue
        if shared and last is not None and o != last:
            out.append((None, None, "turn", 0, "turn"))
        out.append((o, b, name, j, kind))
        last = o
    return out


def script(s, v, me, wrong=None):
    names = [w[0] for w in wires(s)]
    idle = {w[0]: w[2] for w in wires(s)}
    od = {w[0]: w[1] == "dominant_low" for w in wires(s)}
    ops, k = [], 1.0 + s["skew"]
    held = set()

    def drive(w, b):
        if od[w] and b == 1:
            ops.append((RELEASE, names.index(w), 0))
        else:
            ops.append((DRIVE, names.index(w), b))
        held.add(w)

    def release(w):
        if w in held:
            ops.append((RELEASE, names.index(w), 0))
            held.discard(w)

    at = lambda ns: ops.append((AT, int(round(ns * k)), 0))
    mark = lambda: ops.append((MARK, 0, 0))
    sample = lambda w: ops.append((SAMPLE, names.index(w), 0))

    def edge(w, level, owner, after):
        if me == owner:
            at(after)
            drive(w, level)
            mark()
        else:
            ops.append((EDGE, names.index(w), level))

    # the bus rests before a message: time for the chip to start, and longer than any gap inside one
    first = 5000 + 2 * max(s.get(x, 0) for x in ("half", "bit", "slot", "mark", "long"))
    true = msg = on_wire(s, v)
    if wrong is not None:  # one flipped bit, to see whether the chip notices
        msg = list(msg)
        o, b, n, j, kind = msg[wrong]
        msg[wrong] = (o, b ^ 1, n, j, kind)
    fam = s["family"]
    line = lambda o: names[names.index("D")] if "D" in names else "DA" if o == "A" else "DB"

    if fam == "clocked":
        h, clk, co = s["half"], "CLK", s["clock_owner"]
        on, off = 1 - s["clock_idle"], s["clock_idle"]
        if s["framing"] == "start":
            edge("D", 1 - s["data_idle"], "A", first)   # and holds it for half a period
            at(h)
            mark()
        elif s["framing"] != "none":
            edge("SEL", 1 - idle["SEL"], "A", first)
        wait = first if s["framing"] == "none" else h

        def put(o, b):
            if o == me:
                drive(line(o), b)
            elif s["lines"] == "shared":
                release("D")
        for o, b, _, _, kind in msg:
            if s["sample_edge"] == 1:
                put(o, b)
                edge(clk, on, co, wait)
                if kind != "turn":
                    sample(line(o))
                edge(clk, off, co, h)
            else:
                edge(clk, on, co, wait)
                put(o, b)
                edge(clk, off, co, h)
                if kind != "turn":
                    sample(line(o))
            wait = h
        if s["framing"].startswith("select"):
            edge("SEL", idle["SEL"], "A", h)
        at(h)                                           # the last bit stays up for half a period
    elif fam == "async":
        t, n, i0 = s["bit"], s["data_bits"], s["idle"]
        prev, end = None, 0.0
        for c in range(0, len(msg), n):
            o, bits = msg[c][0], [m[1] for m in msg[c:c + n]]
            w = line(o)
            if s["parity"]:
                bits.append((sum(m[1] for m in true[c:c + n]) + (s["parity"] == "odd")) & 1)
            wait = first if prev is None else end if prev == o else end + s["gap"] * t
            if prev is not None and prev != o and prev == me:
                at(end)
                release(line(prev))
            edge(w, 1 - i0, o, wait)
            frame = [1 - i0] + bits + [i0]
            for j, b in enumerate(frame):
                if o == me and j:
                    at(j * t)
                    drive(w, b)
                at((j + .5) * t)
                if 0 < j <= len(bits):
                    sample(w)
            end, prev = (len(bits) + 1 + s["stop_bits"]) * t, o
        if me != "W":
            at(end)
    elif fam == "biphase":
        h, one = s["half"], 1 if s["one_is"] == "rising" else 0
        lev = lambda b: b if one else 1 - b
        prev, wait = None, first
        for o, b, _, _, _ in msg:
            if o != prev:
                if prev is not None:
                    if prev == me:
                        at(h)
                        release("D")
                    wait = h * (1 + s["gap"])
                edge("D", 1 - idle["D"], o, wait)
                edge("D", idle["D"], o, h)              # a sync 1
            if o == me:
                at(h)
                drive("D", 1 - lev(b))
            else:
                at(1.5 * h)                              # past the bit boundary, before mid-bit
            if o == me:
                edge("D", lev(b), o, 2 * h)
            else:
                ops.append((EDGE, 0, lev(b)))
            at(.25 * h)
            sample("D")
            prev = o
        at(h)
    elif fam == "slots":
        T = s["slot"]
        low, rec = lambda o, w: edge("D", 0, o, w), .1 * T
        wait = first
        if s["presence"]:
            low("A", first)
            edge("D", 1, "A", 4 * T)
            low("B", .3 * T)
            edge("D", 1, "B", 1.5 * T)
            wait = T
        for o, b, _, _, _ in msg:
            low("A", wait)
            if me == o and me == "B":
                drive("D", b)
            if me == "A":
                at(s["open"] * T)
                drive("D", b if o == "A" else 1)
            at(s["sample"] * T)
            sample("D")
            at(s["hold"] * T)
            release("D")
            wait = T
        at(s["hold"] * T)
    else:
        act, m = 1 - s["idle"], s["mark"]
        edge("D", act, "A", first)
        for _, b, _, _, _ in msg:
            sp = s["long"] if b else s["short"]
            if me == "A":
                at(m)
                drive("D", 1 - act)
                at(m + sp)
                drive("D", act)
                mark()
            else:                                       # is the next mark here by the midpoint?
                ops.append((7, int(round((m + (s["short"] + s["long"]) / 2) * k)), act))
        at(m)
    for w in list(held):
        release(w)
    return ops + [(END, 0, 0)]


def heard(s, v):
    """the bits a party logs, in order"""
    m = [c for c in on_wire(s, v) if c[4] != "turn"]
    if s["family"] == "biphase":
        return [c[1] if s["one_is"] == "rising" else 1 - c[1] for c in m]
    if s["family"] == "async" and s["parity"]:
        out, n = [], s["data_bits"]
        for c in range(0, len(m), n):
            b = [x[1] for x in m[c:c + n]]
            out += b + [(sum(b) + (s["parity"] == "odd")) & 1]
        return out
    return [c[1] for c in m]
