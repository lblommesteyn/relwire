#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Compile UART, SPI and Manchester at every bit time from fast to slow, for speed.mjs.

    python3 verification/evaluation/speed.py images.json
"""
import json
import os
import re
import runpy
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CASES = {"spi": ("half", 1), "manchester": ("half", 1), "uart": ("bit", 2)}
subprocess.run(["dune", "build", "./bin/relwirec.exe"], cwd=ROOT, check=True)
out = []
with tempfile.TemporaryDirectory() as tmp:
    for name, (const, step) in CASES.items():
        text = open(os.path.join(ROOT, "examples", name + ".rw")).read()
        for v in range(step, 25 * step, step):
            src, img = os.path.join(tmp, "p.rw"), os.path.join(tmp, "p.py")
            new, n = re.subn(r"(?m)^const %s\s*=.*$" % const, "const %s = %d" % (const, v), text)
            assert n == 1
            open(src, "w").write(new)
            p = subprocess.run([os.path.join(ROOT, "_build/default/bin/relwirec.exe"), src, "--emit-image", img],
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if p.returncode:
                out.append({"program": name, "value": v, "refused": p.stdout.strip()})
                continue
            g = runpy.run_path(img)
            out.append({"program": name, "value": v, **{k.lower(): g[k] for k in
                        ("WORDS", "CONSTS", "WIRES", "BIASES", "LAYOUT", "LITS", "OWNERS", "ROLES")}})
json.dump(out, open(sys.argv[1], "w"))
