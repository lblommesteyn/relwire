#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Compile a RelWire program, load it into the chip's RTL and show what happened.

    python3 host/try.py examples/tutorial.rw \\
        --core controller ask=1010 --core device answer=0110 --core none

Each --core takes the roles it plays (comma-separated, or none for a sniffer)
and the fields it supplies, first transmitted bit first. Up to four cores. All
cores share the chip's pins. The program goes in through the chip's byte
loader, in the format the demo board uses. Needs dune and iverilog; no board.
"""
import argparse
import os
import runpy
import subprocess
import sys
import tempfile
from types import SimpleNamespace

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.dont_write_bytecode = True
from relwire_tt import Core, decode, load_stream

EVENTS = {2: "a peer held the wire", 3: "lost arbitration", 4: "missed deadline",
          5: "early edge", 6: "collision or bad wire", 7: "mismatch"}


def sh(cmd, **kw):
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, **kw)
    if p.returncode:
        sys.exit("%s failed:\n%s" % (cmd[0], p.stdout))
    return p.stdout


def parse_core(words):
    roles = [r for r in words[0].split(",") if r and r != "none"]
    inputs = {}
    for w in words[1:]:
        if "=" not in w:
            sys.exit("expected FIELD=BITS, found " + w)
        k, v = w.split("=", 1)
        inputs[k] = v
    return Core(roles, inputs)


# drive_hw.txt: a hex mask of the cores driving a wire
DRIVER = {"0": "-", "1": "0", "2": "1", "4": "2", "8": "3"}


def waveform(names, trace, drive, columns):
    """One character per group of ticks, with the core driving each wire below it."""
    step = max(1, -(-len(trace) // columns))
    print("\nwaveform, %d tick(s) per column; under each wire, the core driving it" % step)
    legend = {"|": "| wire moved more than once in the column (try --columns %d)" % len(trace),
              "x": "x undriven or conflicting", "-": "- nobody drives", "*": "* several cores drive"}
    used = set()
    for i, name in enumerate(names):
        row, last = "", None
        for k in range(0, len(trace), step):
            part = [t[i] for t in trace[k:k + step]]
            seen = part if last is None else [last] + part
            moves = sum(a != b for a, b in zip(seen, seen[1:]))
            row += "|" if moves > 1 else {"0": "_", "1": "\u203e"}.get(part[-1], "x")
            last = part[-1]
        who = "".join(DRIVER.get(drive[min(k + step, len(drive)) - 1][i], "*")
                      for k in range(0, len(drive), step))
        print("  %-8s %s\n  %-8s %s" % (name, row, "", who))
        used |= set(row + who)
    print("  " + ", ".join(text for mark, text in legend.items() if mark in used))


def write_vcd(path, names, trace, drive, tick_ns):
    with open(path, "w") as f:
        f.write("$timescale 1ns $end\n$scope module bus $end\n")
        for i, n in enumerate(names):
            f.write("$var wire 1 %s %s $end\n" % (chr(33 + i), n))
            f.write("$var wire 4 %s %s_driving_cores $end\n" % (chr(43 + i), n))
        f.write("$upscope $end\n$enddefinitions $end\n")
        last, held = [None] * len(names), [None] * len(names)
        for t, levels in enumerate(trace):
            moved = [i for i in range(len(names)) if drive[t][i] != held[i]]
            changed = [i for i in range(len(names)) if levels[i] != last[i]]
            if changed or moved:
                f.write("#%d\n" % (t * tick_ns))
                for i in moved:
                    held[i] = drive[t][i]
                    f.write("b%s %s\n" % (format(int(held[i], 16), "04b"), chr(43 + i)))
                for i in changed:
                    f.write("%s%s\n" % (levels[i], chr(33 + i)))
                    last[i] = levels[i]
        f.write("#%d\n" % (len(trace) * tick_ns))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("program")
    ap.add_argument("--core", nargs="+", action="append", required=True, metavar=("ROLES", "FIELD=BITS"))
    ap.add_argument("--tick-ns", type=int, default=220, help="220 is the chip at 50 MHz (default)")
    ap.add_argument("--ticks", type=int, default=4000, help="how long to run (default 4000)")
    ap.add_argument("--vcd", help="also write the bus as a VCD file")
    ap.add_argument("--columns", type=int, default=100, help="waveform width in characters (default 100)")
    a = ap.parse_args()
    program = os.path.abspath(a.program)
    vcd = os.path.abspath(a.vcd) if a.vcd else None
    with tempfile.TemporaryDirectory() as tmp:
        image = os.path.join(tmp, "image.py")
        sh(["dune", "build", "./bin/relwirec.exe"], cwd=ROOT)
        sh([os.path.join(ROOT, "_build/default/bin/relwirec.exe"), program,
            "--tick-ns", str(a.tick_ns), "--emit-image", image])
        img = SimpleNamespace(**runpy.run_path(image))
        cores = [parse_core(c) for c in a.core]
        for c in cores:
            for r in c.roles:
                if r not in img.ROLES:
                    sys.exit("no role %s supplies anything (roles: %s)" % (r, ", ".join(sorted(img.ROLES))))
            for k in c.inputs:
                if k not in img.LAYOUT or k in img.LITS:
                    sys.exit("no field %s (fields: %s)" % (
                        k, ", ".join(n for n in img.LAYOUT if n not in img.LITS)))
        for i, c in enumerate(cores):
            for k, owner in img.OWNERS.items():
                if owner in c.roles and k not in c.inputs:
                    print("note: core %d supplies %s but no value was given; using zeros" % (i, k))
                elif owner not in c.roles and k in c.inputs:
                    print("note: core %d does not play %s, so it never sends the %s it was given" % (i, owner, k))
        try:
            stream = load_stream(img, cores)
        except ValueError as e:
            sys.exit(str(e))
        with open(os.path.join(tmp, "load.hex"), "w") as f:
            f.write("".join("%02x\n" % b for b in stream))
        cfg = [{0: "00", 1: "10", None: "20"}[b] for b in img.BIASES]
        with open(os.path.join(tmp, "cfg.hex"), "w") as f:
            f.write("\n".join(cfg + ["20"] * (4 - len(cfg))) + "\n")
        hw = os.path.join(ROOT, "hw")
        sim = os.path.join(tmp, "sim")
        sh(["iverilog", "-g2012", "-o", sim] + [os.path.join(hw, f) for f in
           ("tb_top.v", "rpm_top.v", "rpm_core.v")])
        sh(["vvp", "-n", sim, "+dir=" + tmp, "+ticks=%d" % a.ticks,
            "+wires=%d" % len(img.WIRES), "+bytes=%d" % len(stream)])
        rows = lambda name: [l.split() for l in open(os.path.join(tmp, name)) if l.strip()]
        trace = [r[1] for r in rows("trace_hw.txt")]
        drive = [r[0] for r in rows("drive_hw.txt")]
        events = [tuple(map(int, r)) for r in rows("events_hw.txt")]
        memory = rows("dmem_hw.txt")
        halted = next(r[1] for r in memory if r[0] == "halted")[::-1]

    names = [w for w, _ in img.WIRES]
    print("%s: %d instructions, %d bytes loaded, %d ns per tick" % (
        os.path.basename(program), len(img.WORDS), len(stream), a.tick_ns))
    if vcd:
        write_vcd(vcd, names, trace, drive, a.tick_ns)
    end = max((e[1] for e in events), default=len(trace) - 1)
    shown = min(len(trace), end + 20)
    waveform(names, trace[:shown], drive[:shown], a.columns)
    ok = True
    for i, c in enumerate(cores):
        got = decode(img, int(memory[i][0], 16))
        print("\ncore %d  %s%s" % (i, "+".join(c.roles) or "sniffer", "" if halted[i] == "1" else "  STILL WAITING"))
        for name in img.LAYOUT:
            if name not in img.LITS:
                print("  %-10s %s" % (name, got[name]))
        ok = ok and halted[i] == "1"
        for core, tick, code, addr in events:
            if core == i and code in EVENTS:
                where = ""
                if code in (3, 7):
                    where = "".join(" on %s[%d]" % (n, addr - b) for n, (b, w) in img.LAYOUT.items()
                                    if b <= addr < b + w)
                print("  tick %d: %s%s" % (tick, EVENTS[code], where))
                ok = ok and code == 2
    print("\n" + ("all cores finished, no faults" if ok else "finished with the faults listed above"
                  if "0" not in halted[:len(cores)] else
                  "some cores never finished: raise --ticks, or look for an edge nobody drives"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
