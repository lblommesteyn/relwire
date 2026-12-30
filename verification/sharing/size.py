#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""One shared program, or one program per role? See README.md.

    python3 verification/sharing/size.py --seed SEED --out results.jsonl
    python3 verification/sharing/size.py --seed SEED --parties --count 6000 --out parties.jsonl
"""
import argparse, copy, json, os, random, runpy, statistics as st, subprocess, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
from types import SimpleNamespace

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path[:0] = [os.path.join(ROOT, "verification/invented"), os.path.join(ROOT, "host")]
sys.dont_write_bytecode = True
import spec as S
import device as D
from to_rw import translate, TICK
from relwire_tt import Core, data_bits, decode, load_stream
from run import RELWIREC, contents, nominal, owner

HALT, EDGE, PUT, SAMPLE, AFTER, TOGGLE, RUN, BIT, JUMP, LOOP, SETCRC = range(11)
SHARED_BITS, SEPARATE_BITS = 26, 24
NONE = -1       # owner of an instruction nobody owns
NOT_MINE = -2   # in a separate program: owned by somebody else

# ---------- words <-> a tree without loops ----------
# leaf: (op, owner, wire, level, flags, addr, ticks, where it came from)      branch: (BIT, level, addr, then, else)


def lift(words, consts):
    K = lambda i: consts[i]

    def leaf(pc, idx):
        x = words[pc]
        op, w, lvl = x >> 20 & 15, x >> 17 & 3, x >> 16 & 1
        own = x >> 24 & 3 if x >> 19 & 1 else NONE
        a = (x >> 7 & 127) + (idx if x >> 14 & 1 else 0)
        if op == EDGE: return (op, own, w, lvl, 0, None, (K(x >> 13 & 7), K(x >> 10 & 7)), pc)
        if op == PUT: return (op, own, w, lvl, x & 0x40, a, (), pc)
        if op == SAMPLE: return (op, own, w, lvl, x & 0x8060, a, (), pc)
        if op == AFTER: return (op, NONE, 0, 0, 0, None, (K(x >> 13 & 7),), pc)
        if op == TOGGLE: return (op, own, w, 0, 0, a, tuple(K((x & 7) + j) for j in range(3)), pc)
        if op == SETCRC: return (op, NONE, 0, 0, x & 0xFFFF, None, (), pc)
        raise ValueError("op %d" % op)

    def seq(i, end, idx):
        out = []
        while i < end:
            x = words[i]
            op = x >> 20 & 15
            if op == LOOP:
                n = x & 255
                for t in range(x >> 8 & 255):
                    out += seq(i + 1, i + 1 + n, t)
                i += 1 + n
            elif op == BIT:
                n, stop = x & 127, i + 1 + (x & 127)
                other = []
                nxt = stop
                if n and words[stop - 1] >> 20 & 15 == JUMP:
                    nxt = stop + (words[stop - 1] & 1023)
                    other = seq(stop, nxt, idx)
                    stop -= 1
                a = (x >> 7 & 127) + (idx if x >> 14 & 1 else 0)
                out.append((BIT, x >> 16 & 1, a, tuple(seq(i + 1, stop, idx)), tuple(other)))
                i = nxt
            else:
                out.append(leaf(i, idx))
                i += 1
        return out
    assert words[-1] == 0
    return seq(0, len(words) - 1, 0)


# ---------- what one role needs ----------
def project(tree, role, lits, lean, keep=(), live=None, spare=None):
    """Drop what `role` does not need. role None is a listener. Wires it cannot be
    driving need no release. What can be dropped is dropped, unless it came from an
    instruction in keep: a needless one is harmless and can make a loop regular.
    live collects the ids of needed instructions, spare the sources of needless ones."""
    level = {}  # the literal last put on each wire, if known

    def go(seq, driving, path):
        out = []
        for n, x in enumerate(seq):
            here = path + (n,)
            if x[0] == BIT:
                t, d1 = go(x[3], set(driving), here + (0,))
                e, d2 = go(x[4], set(driving), here + (1,))
                driving = d1 | d2
                level.clear()
                out.append((BIT, x[1], x[2], tuple(t), tuple(e)))
                continue
            op, own, w, lvl, fl, a, tk, src = x
            mine = role is not None and own == role
            y = (op, own if mine else NONE if own == NONE else NOT_MINE, w, lvl, fl, a, tk, src)
            if op in (PUT, TOGGLE, EDGE):
                was = level.get(w)
                now = lits[a] ^ lvl if op == PUT and not fl and a in lits else None
                level[w] = now
            if op == PUT and not mine:
                if w not in driving:
                    if spare is not None: spare.add(src)
                    if src in keep:
                        out.append(y)
                        continue
                    out.append(("gone", w, was is None or was != now))
                    continue
                driving.discard(w)
            elif op in (PUT, TOGGLE, EDGE) and mine:
                driving.add(w)
            elif lean and op == SAMPLE and mine and not fl & 0x60:
                if spare is not None: spare.add(src)
                if src not in keep: continue   # it knows what it sent
            if live is not None:
                live.add(here)
            out.append(y)
        return out, driving

    def tidy(seq, last, driving):
        seq = list(seq)
        if last and not driving:               # nothing left to do but wait
            while seq and seq[-1][0] in (AFTER, "gone"):
                seq.pop()
        out = []
        for x in seq:
            if x[0] == BIT:
                x = (BIT, x[1], x[2], tuple(tidy(x[3], False, True)), tuple(tidy(x[4], False, True)))
            if lean and x[0] in (TOGGLE, EDGE) and x[1] == NOT_MINE:
                k = len(out)                   # waiting for an edge needs no countdown first
                while k and out[k - 1][0] in (AFTER, "gone"):
                    k -= 1
                if not any(g[0] == "gone" and g[1] == x[2] and g[2] for g in out[k:]):
                    out[k:] = []
            out.append(x)
        return [x for x in out if x[0] != "gone"]
    out, driving = go(tree, set(), ())
    return tidy(out, True, driving)


def drop_dead(tree, roles, lits, keep=(), spare=None):
    """the shared program: drop only what no role needs"""
    live = set()
    for r in roles:
        project(tree, r, lits, False, (), live)

    def go(seq, path):
        out = []
        for n, x in enumerate(seq):
            here = path + (n,)
            if x[0] == BIT:
                out.append((BIT, x[1], x[2], tuple(go(x[3], here + (0,))), tuple(go(x[4], here + (1,)))))
            elif here in live or x[7] in keep:
                out.append(x)
            if x[0] != BIT and here not in live and spare is not None: spare.add(x[7])
        return out
    return go(tree, ())


def merge_waits(seq):
    out = []
    for x in seq:
        if x[0] == BIT:
            x = (BIT, x[1], x[2], tuple(merge_waits(x[3])), tuple(merge_waits(x[4])))
        if x[0] == AFTER and out and out[-1][0] == AFTER and out[-1][6][0] + x[6][0] < 65535:
            x = (AFTER, NONE, 0, 0, 0, None, (out.pop()[6][0] + x[6][0],), x[7])
        out.append(x)
    return out


# ---------- the smallest set of loops ----------
def relation(x, y):
    """per address in x: 1 if y has the same one, 2 if it is one higher; None if they differ otherwise"""
    if x[0] != y[0]: return None
    if x[0] == BIT:
        if x[1] != y[1] or len(x[3]) != len(y[3]) or len(x[4]) != len(y[4]): return None
        r = [1 if x[2] == y[2] else 2 if y[2] == x[2] + 1 else 0]
        for a, b in zip(x[3] + x[4], y[3] + y[4]):
            q = relation(a, b)
            if q is None: return None
            r += q
        return None if 0 in r else r
    if x[:5] != y[:5] or x[6] != y[6]: return None
    if x[5] == y[5]: return [1]
    return [2] if x[5] is not None and y[5] == x[5] + 1 else None


def size(seq):
    return sum(1 + size(x[3]) + size(x[4]) + bool(x[4]) if x[0] == BIT else 1 for x in seq)


def roll(seq):
    """Minimum number of words, by dynamic programming. The hardware has one loop level.
    Returns [(count, [(node, relation)])] with count 0 for a plain node."""
    n = len(seq)
    if not n: return 0, []
    cost = [size([x]) for x in seq]
    plain = []
    for x in seq:
        if x[0] == BIT:
            a, t = roll(x[3]); b, e = roll(x[4])
            plain.append((1 + a + b + bool(x[4]), (BIT, x[1], x[2], t, e)))
        else:
            plain.append((1, x))
    loops = [[] for _ in range(n)]
    for p in range(1, min(n // 2, 60) + 1):
        rel = [relation(seq[i], seq[i + p]) for i in range(n - p)]
        run, how = [0] * n, [None] * n           # how many further repeats of node i, p apart, in one way
        for i in range(n - p - 1, -1, -1):
            if rel[i] is None: continue
            run[i], how[i] = (run[i + p] + 1, rel[i]) if i + p < n - p and rel[i + p] == rel[i] else (1, rel[i])
        for i in range(n - 2 * p + 1):
            c = min(run[i:i + p])
            if c: loops[i].append((p, min(c + 1, 255), how[i:i + p]))
    best = [(0, None)] * (n + 1)
    for i in range(n - 1, -1, -1):
        b = (plain[i][0] + best[i + 1][0], None)
        for p, cmax, how in loops[i]:
            body = 1 + sum(cost[i:i + p])
            for c in range(2, cmax + 1):
                t = body + best[i + p * c][0]
                if t < b[0]: b = (t, (p, c, how))
        best[i] = b
    out, i = [], 0
    while i < n:
        pick = best[i][1]
        if pick is None:
            out.append((0, plain[i][1])); i += 1
        else:
            p, c, how = pick
            out.append((c, list(zip(seq[i:i + p], how)))); i += p * c
    return best[0][0], out


# ---------- back to words ----------
def table(seq, crc_poly):
    """the 8-entry constant table; the toggle triples go first"""
    seqs = []

    def walk(s):
        for x in s:
            if x[0] == BIT: walk(x[3]); walk(x[4])
            elif x[6]:
                seqs.extend([x[6]] if x[0] == TOGGLE else [(v,) for v in x[6]])
    walk(seq)
    t = []
    find = lambda v: next((i for i in range(len(t) - len(v) + 1) if tuple(t[i:i + len(v)]) == v), None)
    for v in sorted(dict.fromkeys(seqs), key=lambda v: -len(v)):
        if find(v) is None: t.extend(v)
    if len(t) > (8 if crc_poly is None else 7): return None
    out = t + [0] * (8 - len(t))
    if crc_poly is not None: out[7] = crc_poly
    return out, find


def lower(rolled, find):
    def leaf(x, rel):
        op, own, w, lvl, fl, a, tk, _ = x
        r = op << 20 | w << 17 | lvl << 16
        if own >= 0: r |= own << 24 | 1 << 19
        if a is not None: r |= a << 7 | (1 << 14 if rel == 2 else 0)
        if op == EDGE: return r | find(tk[:1]) << 13 | find(tk[1:]) << 10
        if op == AFTER: return r | find(tk) << 13
        if op == TOGGLE:
            assert find(tk) <= 5
            return r | find(tk)
        return r | fl

    def branch(lvl, a, ix, t, e):
        return [BIT << 20 | lvl << 16 | (1 << 14 if ix else 0) | a << 7 | (len(t) + bool(e))] + t + (
            [JUMP << 20 | len(e)] + e if e else [])

    def fixed(x, rel):                           # inside a loop
        rel = list(rel)
        if x[0] != BIT: return [leaf(x, rel.pop(0))]
        ix, arms = rel.pop(0) == 2, []
        for arm in (x[3], x[4]):
            out = []
            for y in arm:
                k = leaves(y)
                out += fixed(y, rel[:k]); del rel[:k]
            arms.append(out)
        return branch(x[1], x[2], ix, *arms)
    leaves = lambda x: 1 + sum(map(leaves, x[3] + x[4])) if x[0] == BIT else 1

    def go(rolled):
        out = []
        for c, x in rolled:
            if c:
                b = [w for y, rel in x for w in fixed(y, rel)]
                out += [LOOP << 20 | c << 8 | len(b)] + b
            elif x[0] == BIT: out += branch(x[1], x[2], False, go(x[3]), go(x[4]))
            else: out.append(leaf(x, 1))
        return out
    return go(rolled) + [0]


def bare(seq):
    return [(BIT, x[1], x[2], tuple(bare(x[3])), tuple(bare(x[4]))) if x[0] == BIT else
            (x[0], max(x[1], NONE)) + x[2:7] for x in seq]


def shrink(tree, crc_poly):
    """the smallest program that fits the constant table, with waits merged or not"""
    best = None
    for t in (merge_waits(tree), tree):
        tab = table(t, crc_poly)
        if tab is None: continue
        n, r = roll(t)
        w = lower(r, tab[1])
        assert len(w) == n + 1 and bare(lift(w, tab[0])) == bare(t)   # it unrolls to exactly what went in
        if best is None or len(w) < len(best[0]): best = (w, tab[0])
    return best


def best(make, crc_poly):
    """make(keep, spare) -> tree. Try dropping everything needless and nothing, then
    improve the better one by changing its mind about one source instruction at a time."""
    spare = set()
    make((), spare)
    tried = {}

    def go(keep):
        if keep not in tried: tried[keep] = shrink(make(keep, None), crc_poly)
        return len(tried[keep][0]) if tried[keep] else 999
    at = min((frozenset(), frozenset(spare)), key=go)
    while True:
        nxt = min((at ^ {x} for x in spare), key=go, default=at)
        if go(nxt) >= go(at): return tried[at]
        at = nxt


# ---------- on the RTL ----------
def simulate(sim, t, s, v, img, notes, chips, side):
    """chips: [(words, consts, role name or None)]; side: the independent device's party, if any"""
    want, own = contents(s, v, notes)
    streams = []
    for words, consts, role in chips:
        image = SimpleNamespace(**dict(vars(img), WORDS=words, CONSTS=consts))
        core = Core([role] if role else [], {k: "".join(map(str, want.get(k, [0] * img.LAYOUT[k][1]))) for k in img.LAYOUT
                    if role and k not in img.LITS and k != notes["chip"] and owner(s, k) == role})
        streams.append(load_stream(image, [core]))
    n = max(map(len, streams))
    pad = [5, 0, img.WIRES[0][1]]
    streams = [x[:-1] + pad * ((n - len(x)) // 3) + x[-1:] for x in streams]
    assert all(len(x) == n for x in streams)
    open(os.path.join(t, "load.hex"), "w").write("".join("%02x\n" % b for x in streams for b in x))
    for f, ops in (("peer.txt", D.script(s, v, side) if side else [(0, 0, 0)]), ("witness.txt", D.script(s, v, "W"))):
        open(os.path.join(t, f), "w").write("".join("%d %d %d\n" % x for x in ops))
    idle = "".join(str(w[2]) for w in reversed(D.wires(s))).rjust(4, "1")
    limit = 100000 + int(1.6 * nominal(s, D.on_wire(s, v)))
    r = subprocess.run([sim, t, str(len(streams)), str(n), idle, str(limit)], capture_output=True, text=True, timeout=300).stdout
    lines = dict(l.split(" ", 1) for l in r.splitlines() if l[:4] in ("RESU", "PEER", "WITN") and " " in l)
    if lines.get("RESULT") != "halted=1 clash=0 events=0": return lines.get("RESULT", "no result " + r[-100:])
    heard = "".join(map(str, D.heard(s, v)))
    if lines["WITNESS"].strip() != heard: return "witness"
    if side and not (s["family"] == "interval" and side == "A") and lines["PEER"].strip() != heard: return "device"
    mem = {int(l.split()[1]): l.split()[2] for l in r.splitlines() if l.startswith("MEM")}
    for k in range(len(chips)):
        if "x" in mem[k]: return "memory"
        m = decode(img, int(mem[k], 16))
        if any(m[f] != "".join(map(str, b)) for f, b in want.items()): return "chip %d memory" % k
    return ""


def build_sim(t):
    """the chip's RTL as C++, with sim.cc around it"""
    hw = os.path.join(ROOT, "hw")
    subprocess.run(["verilator", "--cc", "--exe", "--build", "-j", "4", "-O3", "-Wno-fatal", "-Wno-lint", "-CFLAGS", "-O3 -std=c++17", "--top-module", "chip",
                    "--Mdir", t + "/obj", "-o", t + "/sim", HERE + "/chip.v", hw + "/rpm_top.v", hw + "/rpm_core.v", HERE + "/sim.cc"],
                   check=True, stdout=subprocess.DEVNULL)
    return t + "/sim"


def build(s, t):
    src, notes = translate(s)
    p = os.path.join(t, "p.rw")
    open(p, "w").write(src)
    c = subprocess.run([RELWIREC, p, "--tick-ns", str(TICK), "--emit-image", os.path.join(t, "image.py")], capture_output=True, text=True)
    if c.returncode: return None
    img = SimpleNamespace(**runpy.run_path(os.path.join(t, "image.py")))
    lits = {img.LAYOUT[n][0]: b for n, b in img.LITS.items()}
    poly = img.CONSTS[7] if notes["chip"] else None
    return img, notes, lits, poly, lift(img.WORDS, img.CONSTS)


def one(job):
    seed, i, sim = job
    s = S.draw(seed, i)
    out = dict(id=i, family=s["family"])
    with tempfile.TemporaryDirectory() as t:
        b = build(s, t)
        if b is None: return dict(out, bad="does not fit")
        img, notes, lits, poly, tree = b
        R = {r: img.ROLES.get(r) for r in "AB"}
        two = R["B"] is not None                 # some messages are all from A; B then only receives
        prog = dict(shared=best(lambda k, sp: drop_dead(tree, list(img.ROLES.values()) + [None], lits, k, sp), poly))
        for r in "AB":
            prog["full" + r] = best(lambda k, sp: project(tree, R[r], lits, False, k, None, sp), poly)
            prog["lean" + r] = best(lambda k, sp: project(tree, R[r], lits, True, k, None, sp), poly)
        prog["listen"] = best(lambda k, sp: project(tree, None, lits, False, k, None, sp), poly)
        out.update(original=len(img.WORDS), two_way=two, **{k: x and len(x[0]) for k, x in prog.items()})
        if any(x is None for x in prog.values()): return dict(out, bad="constants")
        P = lambda k, r: (*prog[k], r)
        msgs = [S.message(s, random.Random("%s:%d:%s" % (seed, i, m))) for m in ("message", "second")]
        test = lambda runs: next((name + ": " + why for v in msgs for name, chips, side in runs
                                  for why in [simulate(sim, t, s, v, img, notes, chips, side)] if why), "")
        out["original_bad"] = test([("original B", [(img.WORDS, img.CONSTS, "B")], "A"), ("original A", [(img.WORDS, img.CONSTS, "A")], "B")])
        out["bad"] = test([("shared", [P("shared", "A"), P("shared", "B"), P("shared", None)], None)]) or test([
            ("full", [P("fullA", "A"), P("fullB", "B"), P("listen", None)], None),
            ("full muted", [P("fullA", "A"), P("fullB", "B"), P("fullB", None)], None),
            ("full A", [P("fullA", "A"), P("listen", None)], "B"), ("full B", [P("fullB", "B"), P("listen", None)], "A")])
        # the smallest pair of lean programs that works; if none does, one side or both stay full
        out["lean"] = ["full", "full"]
        for a, b in sorted([("lean", "lean"), ("full", "lean"), ("lean", "full")], key=lambda p: len(prog[p[0] + "A"][0]) + len(prog[p[1] + "B"][0])):
            if not test([("lean", [P(a + "A", "A"), P(b + "B", "B")], None),
                         ("lean A", [P(a + "A", "A")], "B"), ("lean B", [P(b + "B", "B")], "A")]):
                out["lean"] = [a, b]
                break
    return out


def parties(job):
    """hand B's items to one, two or three parties in turn"""
    seed, i, sim = job
    base = S.draw(seed, i)
    if base["family"] not in ("clocked", "slots") or base.get("lines") == "split" or base.get("drive") == "push_pull": return None
    if sum(it["owner"] == "B" for _, it in S.named(base["items"])) < 3: return None
    out = dict(id=i, family=base["family"])
    for extra in (1, 2, 3):
        s, k = copy.deepcopy(base), 0
        for _, it in S.named(s["items"]):
            if it["owner"] == "B":
                it["owner"] = "BCD"[k % extra]; k += 1
        with tempfile.TemporaryDirectory() as t:
            b = build(s, t)
            if b is None: return None
            img, notes, lits, poly, tree = b
            names = "ABCD"[:extra + 1]
            shared = best(lambda k, sp: drop_dead(tree, list(img.ROLES.values()) + [None], lits, k, sp), poly)
            sep = [best(lambda k, sp: project(tree, img.ROLES[r], lits, False, k, None, sp), poly) for r in names]
            if shared is None or None in sep: return dict(out, bad="constants")
            v = S.message(s, random.Random("%s:%d:message" % (seed, i)))
            bad = simulate(sim, t, s, v, img, notes, [(*shared, r) for r in names] + [(*shared, None)], None) or \
                simulate(sim, t, s, v, img, notes, [(*x, r) for x, r in zip(sep, names)] + [(*sep[1], None)], None)
            if bad: return dict(out, bad="%d parties: %s" % (extra + 1, bad))
            out[str(extra + 1)] = [len(shared[0]), [len(x[0]) for x in sep]]
    return dict(out, bad="")


def line(name, sep, sh):
    r = [a / b for a, b in zip(sep, sh)]
    q = st.quantiles(r, n=10)
    print("%-34s median %.2f   middle 80%% %.2f to %.2f   all together %.2f   bigger than shared in %d of %d" % (
        name, st.median(r), q[0], q[-1], sum(sep) / sum(sh), sum(x > 1 for x in r), len(r)))


def report(res, works):
    res = [r for r in res if r["id"] in works]
    ok = [r for r in res if not r["bad"]]
    print("%d protocols that work; %d counted; left out:" % (len(res), len(ok)), [(r["id"], r["bad"]) for r in res if r["bad"]])
    print("lean pairs that failed, so one side or both stayed full: %d" % sum(r["lean"] != ["lean", "lean"] for r in ok))
    print("shared program: median %d words, %d before optimizing" % (st.median(r["shared"] for r in ok), st.median(r["original"] for r in ok)))
    lean = lambda r, k: r[r["lean"]["AB".index(k)] + k]
    for title, rows in [("all", ok), ("both sides send", [r for r in ok if r["two_way"]]), ("only A sends", [r for r in ok if not r["two_way"]])] + [
            (f, [r for r in ok if r["family"] == f]) for f, _ in S.FAMILIES]:
        print("\n%s (%d): bits compared with shared" % (title, len(rows)))
        sh = [SHARED_BITS * r["shared"] for r in rows]
        B = SEPARATE_BITS
        line("  two full (listener muted)", [B * (r["fullA"] + r["fullB"]) for r in rows], sh)
        line("  three full", [B * (r["fullA"] + r["fullB"] + r["listen"]) for r in rows], sh)
        line("  two lean, no listener", [B * (lean(r, "A") + lean(r, "B")) for r in rows], sh)
        line("  A alone, lean", [B * lean(r, "A") for r in rows], sh)
        line("  B alone, lean", [B * lean(r, "B") for r in rows], sh)
    two = lambda r: r["fullA"] + r["fullB"]
    print("\nfit in 128 words: shared %d, two full %d, three full %d, two lean %d" % tuple(
        sum(f(r) <= 128 for r in ok) for f in (lambda r: r["shared"], two, lambda r: two(r) + r["listen"], lambda r: lean(r, "A") + lean(r, "B"))))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--seed", required=True)
    ap.add_argument("--count", type=int, default=1000)
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    ap.add_argument("--parties", action="store_true")
    ap.add_argument("--out")
    a = ap.parse_args()
    subprocess.run(["dune", "build", "./bin/relwirec.exe"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory() as t:
        sim = build_sim(t)
        with ProcessPoolExecutor(a.jobs) as ex:
            res = [r for r in ex.map(parties if a.parties else one, [(a.seed, i, sim) for i in range(a.count)], chunksize=2) if r]
    if a.out:
        open(a.out, "w").writelines(json.dumps(r) + "\n" for r in res)
    if a.parties:
        ok = [r for r in res if not r["bad"]]
        print("%d protocols, %d counted; left out:" % (len(res), len(ok)), [(r["id"], r["bad"]) for r in res if r["bad"]])
        for n in "234":
            line("  %s parties, one full program each" % n, [SEPARATE_BITS * sum(r[n][1]) for r in ok], [SHARED_BITS * r[n][0] for r in ok])
        return
    ev = os.path.join(ROOT, "verification/evidence/invented/results.jsonl")
    report(res, {r["id"] for r in map(json.loads, open(ev)) if r["result"] == "works"})


if __name__ == "__main__":
    main()
