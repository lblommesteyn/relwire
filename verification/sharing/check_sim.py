#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Does sim.cc agree with the Icarus test bench? Runs unmodified programs, one chip,
as both sides, as A and as B, through both and compares everything they report:
faults, clashes, core 0's memory and every bit the device and the witness heard.

    python3 verification/sharing/check_sim.py --seed SEED --count 40
"""
import argparse, os, random, subprocess, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
from size import S, D, ROOT, build, build_sim, contents, nominal, owner, Core, load_stream


def one(job):
    seed, i, new, old = job
    s, bad, runs, dirty = S.draw(seed, i), [], 0, 0
    v = S.message(s, random.Random("%s:%d:message" % (seed, i)))
    with tempfile.TemporaryDirectory() as t:
        b = build(s, t)
        if b is None or nominal(s, D.on_wire(s, v)) > 2.5e6: return 0, 0, []   # Icarus is slow: short messages only
        img, notes = b[0], b[1]
        want, _ = contents(s, v, notes)
        for roles, side in (("AB", None), ("A", "B"), ("B", "A")):
            cores = [Core([r], {k: "".join(map(str, want.get(k, [0] * img.LAYOUT[k][1]))) for k in img.LAYOUT
                                if k not in img.LITS and k != notes["chip"] and owner(s, k) == r}) for r in roles]
            x = load_stream(img, cores)
            open(t + "/load.hex", "w").write("".join("%02x\n" % y for y in x))
            for f, ops in (("peer.txt", D.script(s, v, side) if side else [(0, 0, 0)]), ("witness.txt", D.script(s, v, "W"))):
                open(t + "/" + f, "w").write("".join("%d %d %d\n" % y for y in ops))
            idle = "".join(str(w[2]) for w in reversed(D.wires(s))).rjust(4, "1")
            limit = 100000 + int(1.6 * nominal(s, D.on_wire(s, v)))
            a = subprocess.run([new, t, "1", str(len(x)), idle, str(limit)], capture_output=True, text=True).stdout.split("\n")
            c = subprocess.run(["vvp", "-n", old, "+dir=" + t, "+bytes=%d" % len(x), "+idle=" + idle, "+limit=%d" % limit],
                               capture_output=True, text=True).stdout.split("\n")
            A = {l.split()[0]: l.split()[1:] for l in a if l and l[:3] != "MEM"}
            C = {l.split()[0]: l.split()[1:] for l in c if l and l[:3] != "MEM"}
            f = dict(q.split("=") for q in C["RESULT"])
            ra = [A["RESULT"], A["PEER"], A["WITNESS"], next(l.split()[2] for l in a if l[:3] == "MEM")]
            ended = f["halted"] == "1111" and f["peer"] == f["witness"] == "1"
            rc = [["halted=%d" % ended, "clash=" + f["clash"], "events=" + f["events"]], C["PEER"], C["WITNESS"],
                  next(l.split()[2] for l in c if l[:3] == "MEM")]
            runs += 1
            dirty += rc[0] != ["halted=1", "clash=0", "events=0"]
            if ra != rc: bad.append((i, s["family"], roles, ra, rc))
    return runs, dirty, bad


if __name__ == "__main__":
    ap = argparse.ArgumentParser(); ap.add_argument("--seed", required=True); ap.add_argument("--count", type=int, default=40)
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    a = ap.parse_args()
    subprocess.run(["dune", "build", "./bin/relwirec.exe"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory() as t:
        new, old = build_sim(t), t + "/old"
        subprocess.run(["iverilog", "-g2012", "-o", old, "-s", "tb", ROOT + "/verification/invented/tb_invented.v",
                        ROOT + "/hw/rpm_top.v", ROOT + "/hw/rpm_core.v"], check=True)
        with ProcessPoolExecutor(a.jobs) as ex: r = list(ex.map(one, [(a.seed, i, new, old) for i in range(a.count)]))
    bad = [b for x in r for b in x[2]]
    print("%d runs compared, %d of them with a fault, clash or stall; %d differ" % (sum(x[0] for x in r), sum(x[1] for x in r), len(bad)))
    for b in bad[:12]: print(*b[:3]); print("  new", b[3]); print("  old", b[4])
    sys.exit(bool(bad))
