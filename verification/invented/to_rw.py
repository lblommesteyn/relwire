# SPDX-License-Identifier: Apache-2.0
"""Write a RelWire program for an invented protocol. One program, every role.

translate(spec) returns (source, notes). notes["host"] names the check fields
the host must work out because the chip's one checksum register is taken or
cannot be used; notes["inverted"] says the host complements every bit.
"""
from device import wires
from spec import layout, named

TICK = 220


def translate(s, tick=TICK):
    T = lambda ns: max(1, int(round(ns / tick)))
    up = lambda ns: max(1, -(-int(ns) // tick))
    fam, items = s["family"], layout(s)
    decl, body, consts, lits = [], [], {}, {}
    checks = [n for n, it in named(items) if it["kind"] == "check"]
    parity = fam == "async" and s["parity"]
    inverted = (fam == "biphase" and s["one_is"] == "falling") or (fam == "interval" and s["idle"] == 0)
    # one checksum register: it goes to the last check, or to a lone character's parity
    chip = checks[-1] if checks and not inverted else None
    if parity and not checks and len(items) == 1:
        chip = "p0"
    host = [n for n in checks if n != chip]
    ends = {}
    for name, it in named(items):
        ends[name] = it
    shared = any(w[0] == "D" for w in wires(s))
    line = lambda o: "D" if shared else "D" + o
    emit = lambda text, d=1: body.append("  " * d + text)

    def lit(level, owner):
        n = "%s_%s" % ("one" if level else "zero", owner)
        lits[n] = (level, owner)
        return n

    for w, res, idle in wires(s):
        decl.append("wire %s %s %s" % (w, res, "pull_up" if idle else "pull_down"))
    for name, it in named(items):
        if it["kind"] in ("field", "fork") or name in host:
            decl.append("field %s[%d] from %s" % (name, it.get("width", 1), it["owner"]))
        elif name == chip:
            decl.append("crc %s[%d] poly %d init %d%s from %s" % (
                name, it["width"], it["poly"], it["init"], " invert" if it["invert"] else "", it["owner"]))
    if parity:
        for k, it in enumerate(items):
            if chip == "p0":
                decl.append("crc p0[1] poly 1 init 0%s from %s" % (" invert" if s["parity"] == "odd" else "", it["owner"]))
            else:
                decl.append("field p%d[1] from %s" % (k, it["owner"]))
                host.append("p%d" % k)

    # which items the chip's checksum covers: everything since the check before it
    covered = set()
    if chip and chip != "p0":
        for k, it in enumerate(items):
            if it["kind"] == "check":
                if "f%d" % k == chip:
                    break
                covered.clear()
            elif it["kind"] != "ack":
                covered.add("f%d" % k)
                if it["kind"] == "fork":
                    for a, arm in enumerate(it["arms"]):
                        covered |= {n for n, sub in named(arm, "f%d%s" % (k, "xy"[a])) if sub["kind"] == "field"}
    elif chip == "p0":
        covered.add("f0")

    def sample(w, f, name):
        return "sample %s %s%s" % (w, f, " into " + chip if name in covered else "")

    times = {}

    def paced(w, level, time, owner, after, d=1):
        """an edge its owner makes `after` ticks on; others allow for its clock and for whole ticks"""
        times[time] = owner
        v = consts[after]
        consts[after + "_lo"] = max(0, v // 2 if fam != "clocked" else v - 2 - v // 20)
        emit("toggle %s %s[0] @%s at %s in [%s_lo, inf]" % (w, lit(level, owner), time, after, after), d)

    def delay(ticks, d=1):
        """wait by adding up constants already loaded, nearest sum of at most eight"""
        best = (ticks, [])
        pool = sorted({v: n for n, v in consts.items() if v > 0}.items(), reverse=True)

        def search(left, i, used):
            nonlocal best
            if abs(left) < best[0]:
                best = (abs(left), used)
            if left <= 0 or len(used) == 8 or best[0] == 0:
                return
            for j in range(i, len(pool)):
                if pool[j][0] <= left + 1:
                    search(left - pool[j][0], j, used + [pool[j][1]])
        search(ticks, 0, [])
        for n in best[1]:
            emit("after pause %s" % n, d)

    def item_bits(name, it):
        """[(field text, repeat count)]"""
        if it["kind"] in ("const", "ack"):
            bits = it["bits"] if it["kind"] == "const" else [it["level"]]
            runs = []
            for b in bits:
                if runs and runs[-1][0] == b:
                    runs[-1][1] += 1
                else:
                    runs.append([b, 1])
            return [(lit(b, it["owner"]) + "[0]", n) for b, n in runs]
        w = it.get("width", 1)
        return [(name + "[0]", 1)] if w == 1 else [(name + "[i]", w)]

    def walk(items, prefix, cell, d, state):
        """state: who drove the shared line last; cell(owner, text, name, depth)"""
        for k, it in enumerate(items):
            name, o = prefix + str(k), it["owner"]
            if state["last"] not in (None, o) and state["turns"]:
                cell(None, None, None, d)
            state["last"] = o
            for text, n in item_bits(name, it):
                if n > 1:
                    emit("repeat i %d {" % n, d)
                    cell(o, text, name, d + 1)
                    emit("}", d)
                else:
                    cell(o, text, name, d)
            if it["kind"] == "fork":
                emit("if %s[0] == 1 {" % name, d)
                for a in (0, 1):
                    if a:
                        emit("} else {", d)
                    walk(it["arms"][a], "%s%s" % (name, "xy"[a]), cell, d + 1, dict(state, last=o))
                emit("}", d)
                state["last"] = "?"

    if fam == "clocked":
        h, co = up(s["half"]), s["clock_owner"]
        consts["half"] = h
        on, off = 1 - s["clock_idle"], s["clock_idle"]

        def cell(o, text, name, d):
            if o is None:
                lits["free"] = (s["data_idle"], "nobody")
            w = line(o) if o else "D"
            put = "put %s %s" % (w, text or "free[0]")
            look = lambda: emit(sample(w, text, name), d) if o else None
            if s["sample_edge"] == 1:
                emit(put, d)
                paced("CLK", on, "lead", co, "half", d)
                look()
                paced("CLK", off, "trail", co, "half", d)
            else:
                paced("CLK", on, "lead", co, "half", d)
                emit(put, d)
                paced("CLK", off, "trail", co, "half", d)
                look()
        if s["framing"] == "start":
            times["begin"] = "A"
            paced("D", 1 - s["data_idle"], "begin", "A", "half")
            emit("after held half")
        elif s["framing"] != "none":
            times["begin"] = "A"
            si = 1 if s["framing"] == "select_low" else 0
            paced("SEL", 1 - si, "begin", "A", "half")
        walk(items, "f", cell, 1, dict(last="A" if s["framing"] == "start" else None,
                                       turns=shared and s["drive"] == "push_pull"))
        if s["framing"].startswith("select"):
            paced("SEL", si, "finish", "A", "half")
    elif fam == "async":
        bit = T(s["bit"])
        consts["early"], consts["late"] = bit // 2, bit - bit // 2
        i0, prev = s["idle"], None
        for k, it in enumerate(items):
            o, w, name = it["owner"], line(it["owner"]), "f%d" % k
            if prev is not None:                                    # from mid stop bit to the next start
                for _ in range(s["stop_bits"] - 1):
                    emit("after mid2 early")
                    emit("after boundary2 late")
                if prev != o:
                    emit("after boundary2 late")
                    if shared:
                        lits["free"] = (i0, "nobody")
                        emit("put D free[0]")
                    emit("repeat g %d {" % max(1, round(s["gap"] * s["bit"] / tick / bit - 1)))
                    emit("after mid2 early", 2)
                    emit("after boundary2 late", 2)
                    emit("}")
                    emit("after mid2 late")
            paced(w, 1 - i0, "start_" + o, o, "early")
            emit("after mid early")
            emit("sample %s %s[0]" % (w, lit(1 - i0, o)))

            def one(text, name, d):
                emit("after boundary late", d)
                emit("put %s %s" % (w, text), d)
                emit("after mid early", d)
                emit(sample(w, text, name), d)
            emit("repeat i %d {" % s["data_bits"])
            one(name + "[i]", name, 2)
            emit("}")
            if parity:
                one("p%d[0]" % k, "-", 1)
            one(lit(i0, o) + "[0]", "-", 1)
            prev = o
    elif fam == "biphase":
        h, prev = T(s["half"]), None
        consts["half"], consts["half_lo"], consts["nip"], consts["tail"] = h, h // 2, max(1, h // 4), max(1, h - max(1, h // 4))
        idle = 1 - (1 if inverted else 0)
        for k, it in enumerate(items):
            o, name = it["owner"], "f%d" % k
            if o != prev:
                if prev is not None:
                    lits["free"] = (idle, "nobody")
                    emit("after end tail")
                    consts["tail"] = max(1, h - consts["nip"])
                    emit("put D free[0]")
                    emit("repeat g %d {" % max(1, round(s["gap"] * s["half"] / tick / h - 1)))
                    emit("after rest half", 2)
                    emit("}")
                times["sof_" + o], times["mid_" + o] = o, o
                paced("D", 1 - idle, "sof_" + o, o, "half")
                emit("toggle D %s[0] @mid_%s at half in [half_lo, inf]" % (lit(idle, o), o))
                emit("after settle nip")
            consts["tail"] = max(1, h - consts["nip"])
            emit("repeat i %d {" % it["width"])
            emit("after boundary tail", 2)
            emit("put_not D %s[i]" % name, 2)
            if name == chip:                                         # the chip cannot toggle a checksum bit: time it
                emit("after middle half", 2)
                emit("put D %s[i]" % name, 2)
            else:
                emit("toggle D %s[i] @mid_%s at half in [half_lo, inf]" % (name, o), 2)
            emit("after settle nip", 2)
            if name in covered or name == chip:
                emit(sample("D", name + "[i]", name), 2)
            emit("}")
            prev = o
        emit("after end tail")
    elif fam == "slots":
        t = s["slot"]
        a, b, c = T(s["open"] * t), T(s["sample"] * t), T(s["hold"] * t)
        consts.update(open=a, look=b - a, hold=c - b, rest=max(1, T(t) - c))
        lits["idle"] = (1, "A")
        times["slot"] = "A"
        if s["presence"]:
            consts["whole"] = T(t)
            paced("D", 0, "reset", "A", "rest")
            for level, time, o, ns in ((1, "reset_end", "A", 4 * t), (0, "here", "B", .3 * t), (1, "here_end", "B", 1.5 * t)):
                delay(T(ns) - consts["rest"])
                paced("D", level, time, o, "rest")
            delay(T(t) - consts["rest"])

        def cell(o, text, name, d):
            paced("D", 0, "slot", "A", "rest", d)
            emit("after start open", d)
            emit("put D %s" % text, d)
            emit("after mid look", d)
            emit(sample("D", text, name), d)
            emit("after close hold", d)
            emit("put D idle[0]", d)
        walk(items, "f", cell, 1, dict(last=None, turns=False))
    else:
        act, m = 1 - s["idle"], T(s["mark"])
        d_ = max(1, min(T((s["long"] - s["short"]) / 2), m // 2))
        consts.update(mark=m, short=T(s["short"]), look=d_, more=max(1, T(s["mark"] + s["long"]) - m - T(s["short"]) - d_),
                      left=max(1, m - d_))
        paced("D", act, "pulse", "A", "more")
        emit("after m0 mark")
        for k, it in enumerate(items):
            name = "f%d" % k
            w = it["width"]
            ix = "i" if w > 1 else "0"
            if w > 1:
                emit("repeat i %d {" % w)
            lits["space"] = (1 - act, "A")
            emit("put D space[0]", 2)
            emit("after short_end short", 2)
            # a short space ends here: the next mark is the bit itself
            emit("%s D %s[%s]" % ("put", name, ix), 2)
            emit("after mid look", 2)
            emit(sample("D", "%s[%s]" % (name, ix), name), 2)
            emit("if %s[%s] == %d {" % (name, ix, 1 - act), 2)
            paced("D", act, "pulse", "A", "more", 3)
            emit("after m1 mark", 3)
            emit("} else {", 2)
            emit("after m2 left", 3)
            emit("}", 2)
            if w > 1:
                emit("}")
        emit("put D space[0]")
    for n, (lv, o) in lits.items():
        decl.append("lit %s = %d from %s" % (n, lv, o))
    for n, o in times.items():
        decl.append("time %s from %s" % (n, o))
    src = ["# invented protocol %s (%s)" % (s["id"], fam)] + ["const %s = %d" % c for c in consts.items()] + decl
    return "\n".join(src + ["protocol {"] + body + ["}"]) + "\n", dict(host=host, chip=chip, inverted=inverted)
