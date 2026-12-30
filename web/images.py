#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Compile the programs the web page offers, and record reference runs in Icarus.

    python3 web/images.py programs.json reference.json

Needs dune and iverilog. The reference runs use random values, random roles and,
in half of them, a wire shorted to ground part way through.
"""
import json
import os
import random
import runpy
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from types import SimpleNamespace

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "host"))
from relwire_tt import Core, load_stream

PROGRAMS = {"tutorial": 1000, "i2c_ns": 1500, "swd": 3000, "onewire": 9000, "uart": 2000, "can_crc": 9000}
CASES = 32


def compile_all(tmp):
    subprocess.run(["dune", "build", "./bin/relwirec.exe"], cwd=ROOT, check=True)
    out = {}
    for name in PROGRAMS:
        src, img = os.path.join(ROOT, "examples", name + ".rw"), os.path.join(tmp, name + ".py")
        subprocess.run([os.path.join(ROOT, "_build/default/bin/relwirec.exe"), src, "--tick-ns", "220",
                        "--emit-image", img], check=True, stdout=subprocess.DEVNULL)
        g = runpy.run_path(img)
        out[name] = {k.lower(): g[k] for k in ("WORDS", "CONSTS", "WIRES", "BIASES", "LAYOUT", "LITS", "OWNERS", "ROLES")}
        out[name]["source"] = open(src).read()
    return out


def reference(tmp, sim, programs, name, k):
    rng = random.Random("%s %d" % (name, k))
    p = programs[name]
    img = SimpleNamespace(**{a.upper(): v for a, v in p.items()})
    cores = []
    for c in range(4):
        # mostly one core per role; often a role is played twice or not at all
        roles = [r for r, i in img.ROLES.items() if (i == c) != (rng.random() < 0.25)]
        cores.append(Core(roles, {f: "".join(rng.choice("01") for _ in range(img.LAYOUT[f][1])) for f in img.OWNERS
                                  if f not in img.LITS}))
    rng.shuffle(cores)
    ticks, wires = PROGRAMS[name], len(img.WIRES)
    pull = [rng.randrange(wires), rng.randrange(ticks // 2)] if k % 2 else [-1, 0]
    stream = load_stream(img, cores)
    d = os.path.join(tmp, "%s-%d" % (name, k))
    os.mkdir(d)
    open(d + "/load.hex", "w").write("".join("%02x\n" % b for b in stream))
    cfg = [{0: "00", 1: "10", None: "20"}[b] for b in img.BIASES]
    open(d + "/cfg.hex", "w").write("\n".join(cfg + ["20"] * (4 - len(cfg))) + "\n")
    subprocess.run(["vvp", "-n", sim, "+dir=" + d, "+ticks=%d" % ticks, "+wires=%d" % wires, "+bytes=%d" % len(stream),
                    "+pull_wire=%d" % pull[0], "+pull_from=%d" % pull[1]], check=True, stdout=subprocess.DEVNULL)
    rows = lambda f: [l.split() for l in open(d + "/" + f) if l.strip()]
    mem = rows("dmem_hw.txt")
    return {"program": name, "cores": [{"roles": c.roles, "inputs": c.inputs} for c in cores], "ticks": ticks,
            "pull": pull, "stream": stream, "trace": [r[1] for r in rows("trace_hw.txt")],
            "drive": [r[0] for r in rows("drive_hw.txt")],
            "events": [list(map(int, r)) for r in rows("events_hw.txt")], "memory": [m[0] for m in mem[:4]],
            "halted": next(m[1] for m in mem if m[0] == "halted")[::-1]}


def main():
    with tempfile.TemporaryDirectory() as tmp:
        programs = compile_all(tmp)
        json.dump(programs, open(sys.argv[1], "w"))
        sim = os.path.join(tmp, "sim")
        subprocess.run(["iverilog", "-g2012", "-o", sim] + [os.path.join(ROOT, "hw", f) for f in
                       ("tb_top.v", "rpm_top.v", "rpm_core.v")], check=True)
        with ThreadPoolExecutor(8) as ex:
            runs = list(ex.map(lambda a: reference(tmp, sim, programs, *a),
                               [(n, k) for n in PROGRAMS for k in range(CASES)]))
        json.dump(runs, open(sys.argv[2], "w"))


main()
