#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""RelWire's RTL as an I2C controller, talking to a real I2C target over real wires.

    python3 host/uno/run.py /dev/cu.usbmodemXXXX

Needs an Arduino Uno running host/uno/relwire_uno, two jumpers (D2 to A5, D3 to
A4) and iverilog. The simulator pauses every tick while the Uno drives the wires
and reads them back, so this shows logic and protocol, not speed.
"""
import argparse
import os
import runpy
import select
import subprocess
import sys
import tempfile
import termios
import time
from types import SimpleNamespace

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.dirname(HERE))
sys.dont_write_bytecode = True
from relwire_tt import Core, decode, load_stream

waveform = runpy.run_path(os.path.join(os.path.dirname(HERE), "try.py"), run_name="show")["waveform"]

ADDRESS = 0x53


class Uno:
    def __init__(self, port):
        self.fd = os.open(port, os.O_RDWR | os.O_NOCTTY)
        a = termios.tcgetattr(self.fd)
        a[0] = a[1] = a[3] = 0
        a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
        a[4] = a[5] = termios.B115200
        a[6][termios.VMIN], a[6][termios.VTIME] = 1, 0
        termios.tcsetattr(self.fd, termios.TCSANOW, a)
        # opening the port resets the Uno; the first line can start with stray bytes
        if not any("relwire-uno" in self.line(5) for _ in range(2)):
            sys.exit("the Uno is not running host/uno/relwire_uno")

    def read(self, timeout=2.0):
        if not select.select([self.fd], [], [], timeout)[0]:
            sys.exit("the Uno stopped answering")
        return os.read(self.fd, 1)

    def line(self, timeout=2.0):
        s = b""
        while not s.endswith(b"\n"):
            s += self.read(timeout)
        return s.decode("ascii", "replace").strip()

    def ask(self, text):
        os.write(self.fd, text.encode())
        return self.line()


def bits(value):
    return format(value, "08b")


def run(uno, img, sim, tmp, inputs, reply, ticks):
    """One transaction: core 0 is the controller, the other three only listen."""
    uno.ask("s%02X" % reply)
    stream = load_stream(img, [Core(["controller"], inputs)])
    with open(os.path.join(tmp, "load.hex"), "w") as f:
        f.write("".join("%02x\n" % b for b in stream))
    p = subprocess.Popen(["vvp", "-n", sim, "+dir=" + tmp, "+bytes=%d" % len(stream), "+ticks=%d" % ticks],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    with open(os.path.join(tmp, "to_wire"), "rb", buffering=0) as out, \
            open(os.path.join(tmp, "from_wire"), "wb", buffering=0) as back:
        while True:
            b = out.read(1)
            if not b:
                break
            os.write(uno.fd, b)
            back.write(uno.read())
    text = p.communicate()[0].decode()
    if p.returncode:
        sys.exit("simulation failed:\n" + text)
    rows = [l.split() for l in open(os.path.join(tmp, "trace.txt"))]
    result = [l.split() for l in open(os.path.join(tmp, "result.txt"))]
    seen = uno.ask("?").split()
    return ([r[0] for r in rows], [r[1] for r in rows],
            [decode(img, int(r[0], 16)) for r in result], all(r[1] == "1" for r in result),
            {"received": seen[2:], "read requests": int(seen[1])})


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("port")
    ap.add_argument("--write", type=lambda s: int(s, 16), default=0x9A, help="hex byte the chip writes (default 9A)")
    ap.add_argument("--reply", type=lambda s: int(s, 16), default=0xC5, help="hex byte the Uno answers with (default C5)")
    ap.add_argument("--columns", type=int, default=100, help="waveform width in characters (default 100)")
    a = ap.parse_args()
    img = SimpleNamespace(**runpy.run_path(os.path.join(HERE, "i2c_rw_image.py")))
    uno = Uno(a.port)
    if uno.ask("w") != "1":
        sys.exit("wiring check failed: connect D2 to A5 and D3 to A4")
    print("wiring check passed")
    names, ok = [w for w, _ in img.WIRES], True
    with tempfile.TemporaryDirectory() as tmp:
        sim = os.path.join(tmp, "sim")
        subprocess.check_call(["iverilog", "-g2012", "-o", sim, os.path.join(HERE, "tb_uno.v"),
                               os.path.join(ROOT, "hw", "rpm_top.v"), os.path.join(ROOT, "hw", "rpm_core.v")])
        for f in ("to_wire", "from_wire"):
            os.mkfifo(os.path.join(tmp, f))
        w, r = "%02X" % a.write, "%02X" % a.reply
        other = ADDRESS ^ 0x10
        # title, address byte, fields every core must end with, what Wire must report
        for title, addr, want, wire in (
                ("write %s to 0x%02X" % (w, ADDRESS), ADDRESS << 1,
                 {"ack": "0", "wdata": bits(a.write), "wack": "0"}, {"received": [w], "read requests": 0}),
                ("read from 0x%02X, which holds %s" % (ADDRESS, r), ADDRESS << 1 | 1,
                 {"ack": "0", "rdata": bits(a.reply)}, {"received": [], "read requests": 1}),
                ("write to 0x%02X, where nobody is" % other, other << 1,
                 {"ack": "1", "wack": "1"}, {"received": [], "read requests": 0})):
            t = time.time()
            trace, drive, cores, halted, saw = run(
                uno, img, sim, tmp, {"addr": bits(addr), "wdata": bits(a.write), "rack": "1"}, a.reply, 4000)
            print("\n== %s  (%d ticks in %.1f s)" % (title, len(trace), time.time() - t))
            waveform(names, trace, drive, a.columns)
            low = sum(l[1] == "0" and d[1] == "0" for l, d in zip(trace, drive))
            for i, c in enumerate(cores):
                print("  core %d %-10s %s" % (i, "sniffer" if i else "controller",
                                              " ".join("%s=%s" % (k, c[k]) for k in ["addr"] + list(want))))
            print("  Arduino Wire library: received %s, %d read request(s); SDA held low by the Uno for %d ticks" % (
                " ".join(saw["received"]) or "nothing", saw["read requests"], low))
            good = halted and saw == wire and all(
                c["addr"] == bits(addr) and all(c[k] == v for k, v in want.items()) for c in cores)
            print("  " + ("PASS" if good else "FAIL"))
            ok = ok and good
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
