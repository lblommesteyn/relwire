#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""The draw sent each protocol one message. Send the ones that worked more.

    python3 verification/invented/more_messages.py --seed SEED --messages 10 --out more.jsonl

Same programs, device, witness and pass rule as run.py, as both sides, as A and as
B, in the faster simulator of ../sharing. A failure is tried again five times
slower with the same message, and at full speed in run.py's own Icarus test bench.
"""
import argparse, json, os, random, subprocess, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "../sharing"))
sys.dont_write_bytecode = True
from size import S, D, ROOT, build, build_sim, contents, decode, nominal, owner, Core, load_stream


def go(sim, icarus, t, s, v, b, roles, side):
    img, notes = b[0], b[1]
    want, _ = contents(s, v, notes)
    cores = [Core([r], {k: "".join(map(str, want.get(k, [0] * img.LAYOUT[k][1]))) for k in img.LAYOUT
                        if k not in img.LITS and k != notes["chip"] and owner(s, k) == r}) for r in roles]
    x = load_stream(img, cores + [Core([], {})])
    open(t + "/load.hex", "w").write("".join("%02x\n" % y for y in x))
    for f, ops in (("peer.txt", D.script(s, v, side) if side else [(0, 0, 0)]), ("witness.txt", D.script(s, v, "W"))):
        open(t + "/" + f, "w").write("".join("%d %d %d\n" % y for y in ops))
    idle = "".join(str(w[2]) for w in reversed(D.wires(s))).rjust(4, "1")
    limit = str(100000 + int(1.6 * nominal(s, D.on_wire(s, v))))
    cmd = ["vvp", "-n", sim, "+dir=" + t, "+bytes=%d" % len(x), "+idle=" + idle, "+limit=" + limit] if icarus else [sim, t, "1", str(len(x)), idle, limit]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=300).stdout.splitlines()
    f = {l.split()[0]: "".join(l.split()[1:2]) for l in r if l[:4] in ("PEER", "WITN")}
    res = dict(q.split("=") for q in next(l for l in r if l.startswith("RESULT")).split()[1:])
    heard = "".join(map(str, D.heard(s, v)))
    if res["halted"] not in ("1", "1111") or res["events"] != "0" or res["clash"] != "0" or f["WITNESS"] != heard: return False
    if side and not (s["family"] == "interval" and side == "A") and f["PEER"] != heard: return False
    for m in [l.split()[2] for l in r if l.startswith("MEM")][:len(cores) + 1 if icarus else 1]:
        d = decode(img, int(m, 16))
        if any(d[n] != "".join(map(str, y)) for n, y in want.items()): return False
    return True


def one(job):
    seed, i, n, sim, old = job
    out = dict(id=i, failed=[])
    with tempfile.TemporaryDirectory() as t:
        s = S.draw(seed, i); b = build(s, t); slow = None
        for k in range(n):
            v = S.message(s, random.Random("%s:%d:more%d" % (seed, i, k)))
            for roles, side in (("AB", None), ("A", "B"), ("B", "A")):
                if go(sim, False, t, s, v, b, roles, side): continue
                if slow is None:
                    slow = S.draw(seed, i)
                    for q in ("half", "bit", "slot", "mark", "short", "long"):
                        if q in slow: slow[q] *= 5
                    bs = build(slow, t)
                out["failed"].append(dict(message=k, run=roles, slower=go(sim, False, t, slow, v, bs, roles, side),
                                          icarus=go(old, True, t, s, v, b, roles, side) if len(out["failed"]) < 2 else None))
    return dict(out, family=s["family"], half=s.get("half"))


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--seed", required=True); ap.add_argument("--messages", type=int, default=10)
    ap.add_argument("--jobs", type=int, default=os.cpu_count()); ap.add_argument("--out")
    a = ap.parse_args()
    ids = [r["id"] for r in map(json.loads, open(os.path.join(HERE, "../evidence/invented/results.jsonl"))) if r["result"] == "works"]
    subprocess.run(["dune", "build", "./bin/relwirec.exe"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory() as t:
        sim, old = build_sim(t), t + "/old"
        subprocess.run(["iverilog", "-g2012", "-o", old, "-s", "tb", HERE + "/tb_invented.v", ROOT + "/hw/rpm_top.v", ROOT + "/hw/rpm_core.v"], check=True)
        with ProcessPoolExecutor(a.jobs) as ex: res = list(ex.map(one, [(a.seed, i, a.messages, sim, old) for i in ids], chunksize=2))
    if a.out: open(a.out, "w").writelines(json.dumps(r) + "\n" for r in res)
    bad = [r for r in res if r["failed"]]
    f = [x for r in bad for x in r["failed"]]
    print("%d protocols, %d messages each: %d pass every one" % (len(res), a.messages, len(res) - len(bad)))
    print("%d failed runs of %d; %d of them work five times slower; Icarus agrees on %d of the %d it repeated" % (
        len(f), 3 * a.messages * len(res), sum(x["slower"] for x in f), sum(x["icarus"] is False for x in f), sum(x["icarus"] is not None for x in f)))
    for r in bad: print(r["id"], r["family"], "half period %s ns," % r["half"], len(r["failed"]), "failed, as", sorted({x["run"] for x in r["failed"]}))
