#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Invent protocols, put each on the chip's RTL, and check it from outside.

    python3 verification/invented/run.py --seed SEED --count 1000

Each protocol becomes one program, run four ways through the chip's pins:
  both    cores play A and B, a third core only listens
  as A    the chip plays A against an independent device B, a core listens
  as B    the chip plays B against an independent device A, a core listens
  liar    the device sends one wrong bit under a check: the chip must notice
A passive witness reads the wires in the first three. A run passes if the
witness, the device and every core hold exactly the intended bits, no core
reports a fault, every core finishes, and nothing fought over a wire.
"""
import argparse, collections, json, os, random, runpy, subprocess, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
from types import SimpleNamespace

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path[:0] = [HERE, os.path.join(ROOT, "host")]
sys.dont_write_bytecode = True
import spec as S
import device as D
from to_rw import translate, TICK
from relwire_tt import Core, decode, load_stream

RELWIREC = os.path.join(ROOT, "_build/default/bin/relwirec.exe")


def contents(s, v, notes):
    """what every core should end up holding, field by field, and who supplies it"""
    got, own = collections.OrderedDict(), {}
    for o, b, name, j, kind in S.cells(s, v):
        if kind in ("field", "fork", "check"):
            got.setdefault(name, []).append(b)
            own[name] = o
    if s["family"] == "async" and s["parity"]:
        for k, name in enumerate(list(got)):
            got["p%d" % k] = [(sum(got[name]) + (s["parity"] == "odd")) & 1]
            own["p%d" % k] = own[name]
    if notes["inverted"]:
        got = {k: [1 - b for b in x] for k, x in got.items()}
    return got, own


def one(job):
    seed, i, sim, slow = job
    s = S.draw(seed, i)
    if slow > 1:
        for k in ("half", "bit", "slot", "mark", "short", "long"):
            if k in s:
                s[k] *= slow
    v = S.message(s, random.Random("%s:%d:message" % (seed, i)))
    src, notes = translate(s)
    out = dict(id=i, family=s["family"], host=notes["host"], inverted=notes["inverted"], checked=bool(notes["chip"]))
    with tempfile.TemporaryDirectory() as t:
        p = os.path.join(t, "p.rw")
        open(p, "w").write(src)
        c = subprocess.run([RELWIREC, p, "--tick-ns", str(TICK), "--emit-image", os.path.join(t, "image.py")],
                           capture_output=True, text=True)
        if c.returncode:
            return dict(out, result="does not fit", why=(c.stdout + c.stderr).strip().splitlines()[-1][-160:])
        img = SimpleNamespace(**runpy.run_path(os.path.join(t, "image.py")))
        out["words"] = len(img.WORDS)
        want, own = contents(s, v, notes)
        wires = D.wires(s)
        idle = "".join(str(w[2]) for w in reversed(wires)).rjust(4, "1")
        msg = D.on_wire(s, v)
        # the bit a lying device flips: a data bit it owns, covered by the on-chip check
        chk = notes["chip"]
        lie = None
        if chk and s["family"] not in ("async",) or chk == "p0":
            stop = next((k for k, m in enumerate(msg) if m[2] == chk), len(msg))
            begin = max([k + 1 for k, m in enumerate(msg[:stop]) if m[4] == "check"] or [0])
            can = [k for k in range(begin, stop) if msg[k][4] == "field"]
            if can:
                lie = random.Random("%s:%d:lie" % (seed, i)).choice(can)
        elif chk:
            can = [k for k, m in enumerate(msg) if m[4] == "field"]
            lie = can[-1] if can else None
        runs = [("both", "A", "B", None), ("as A", "A", None, None), ("as B", None, "B", None)]
        if lie is not None:
            o = msg[lie][0]
            # only the check's owner can catch itself out if it also hears the wrong bit, so the
            # listener is told apart: the device must own both the bit and the check
            if S.named and dict(S.named(S.layout(s))).get(chk, {"owner": o})["owner"] == o:
                runs.append(("liar", "B" if o == "A" else "A", None, lie))
        for name, r0, r1, wrong in runs:
            roles = [r for r in (r0, r1) if r]
            side = None if len(roles) == 2 else "B" if roles == ["A"] else "A"
            cores = [Core([r], {k: "".join(map(str, want.get(k, [0] * img.LAYOUT[k][1]))) for k in img.LAYOUT
                                if k not in img.LITS and k != notes["chip"] and owner(s, k) == r}) for r in roles] + [Core([], {})]
            stream = load_stream(img, cores)
            open(os.path.join(t, "load.hex"), "w").write("".join("%02x\n" % b for b in stream))
            steps = D.script(s, v, side) if side else [(0, 0, 0)]
            if wrong is not None:
                steps = lying(s, v, side, wrong)
            dump = lambda f, ops: open(os.path.join(t, f), "w").write("".join("%d %d %d\n" % x for x in ops))
            dump("peer.txt", steps)
            dump("witness.txt", D.script(s, v, "W"))
            limit = 100000 + int(1.6 * nominal(s, msg))
            r = subprocess.run(["vvp", "-n", sim, "+dir=" + t, "+bytes=%d" % len(stream), "+idle=" + idle, "+limit=%d" % limit],
                               capture_output=True, text=True).stdout
            res = {l.split(" ", 1)[0]: l.split(" ", 1)[1] for l in r.splitlines() if l[:4] in ("RESU", "PEER", "WITN") and " " in l}
            mem = [int(l.split()[2], 16) for l in r.splitlines() if l.startswith("MEM") and "x" not in l]
            f = dict(x.split("=") for x in res.get("RESULT", "").split())
            if name == "liar":
                out["liar"] = int(f.get("events", 0)) > 0
                if not out["liar"]:
                    return dict(out, result="fail", run=name, why="wrong bit not noticed")
                continue
            heard, bad = "".join(map(str, D.heard(s, v))), []
            if not f:
                bad.append("no result: " + r[-200:])
            else:
                if f["halted"] != "1111": bad.append("cores unfinished " + f["halted"])
                if f["events"] != "0": bad.append("%s faults, codes %s" % (f["events"], f["last"]))
                if f["clash"] != "0": bad.append("wire fight, %s clocks" % f["clash"])
                if res.get("WITNESS", "").strip() != heard: bad.append("witness heard other bits")
                if side and not (s["family"] == "interval" and side == "A") and res.get("PEER", "").strip() != heard:
                    bad.append("device heard other bits")
                if len(mem) < 4: bad.append("memory unknown")
                else:
                    for k in range(len(cores)):
                        m = decode(img, mem[k])
                        for n, bits in want.items():
                            if m[n] != "".join(map(str, bits)):
                                bad.append("core %d holds %s=%s, not %s" % (k, n, m[n], "".join(map(str, bits))))
                                break
            if bad:
                return dict(out, result="fail", run=name, why="; ".join(bad))
    return dict(out, result="works")


def owner(s, k):
    if k[0] == "p":
        return S.layout(s)[int(k[1:])]["owner"]
    return dict(S.named(S.layout(s)))[k]["owner"]


def lying(s, v, side, k):
    """the device's steps with bit k flipped on the wire only: its check still covers the true bit"""
    return D.script(s, v, side, wrong=k)


def nominal(s, msg):
    f = s["family"]
    n = len(msg) + 12
    if f == "clocked": return 2 * n * max(s["half"], 1500)
    if f == "async": return int(s["bit"] * (n * 1.8 + 40 + s["gap"]))
    if f == "biphase": return 2 * (n + s["gap"]) * s["half"]
    if f == "slots": return (n + 10) * s["slot"]
    return n * (s["mark"] + s["long"])


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--seed", required=True)
    ap.add_argument("--count", type=int, default=1000)
    ap.add_argument("--first", type=int, default=0)
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    ap.add_argument("--out", help="write every result as JSON lines")
    ap.add_argument("--show", type=int, help="print protocol N and its program, then stop")
    a = ap.parse_args()
    if a.show is not None:
        s = S.draw(a.seed, a.show)
        print(json.dumps(s, indent=1)); print(translate(s)[0]); return 0
    subprocess.run(["dune", "build", "./bin/relwirec.exe"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory() as t:
        sim, hw = os.path.join(t, "sim"), os.path.join(ROOT, "hw")
        subprocess.run(["iverilog", "-g2012", "-o", sim, "-s", "tb", os.path.join(HERE, "tb_invented.v"),
                        os.path.join(hw, "rpm_top.v"), os.path.join(hw, "rpm_core.v")], check=True)
        ids = range(a.first, a.first + a.count)
        with ProcessPoolExecutor(a.jobs) as ex:
            res = list(ex.map(one, [(a.seed, i, sim, 1) for i in ids], chunksize=4))
            # a failure that goes away five times slower is a speed limit; one that stays is a bug
            fails = [r for r in res if r["result"] == "fail"]
            for r, again in zip(fails, ex.map(one, [(a.seed, r["id"], sim, 5) for r in fails])):
                r["result"] = "too fast" if again["result"] == "works" else "wrong"
                r["slower"] = again.get("why", "works")
    if a.out:
        with open(a.out, "w") as f:
            f.writelines(json.dumps(r) + "\n" for r in res)
    kinds = ["works", "too fast", "does not fit", "wrong"]
    print("%-10s" % "family" + "".join("%14s" % k for k in kinds))
    for fam in [f for f, _ in S.FAMILIES] + ["all"]:
        c = collections.Counter(r["result"] for r in res if fam in ("all", r["family"]))
        print("%-10s" % fam + "".join("%14d" % c[k] for k in kinds))
    w = [r for r in res if r["result"] == "works"]
    print("%d of the working ones need the host to work out a check bit field; %d also need it to invert the data" % (
        sum(bool(r["host"]) for r in w), sum(r["inverted"] for r in w)))
    print("a lying device was caught in %d of %d tries" % (sum(r.get("liar") is True for r in res), sum("liar" in r for r in res)))
    return 1 if any(r["result"] == "wrong" for r in res) else 0


if __name__ == "__main__":
    sys.exit(main())
