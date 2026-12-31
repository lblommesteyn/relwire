#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""python3 web/pack.py chip.wasm programs.json reference.json > web/index.html"""
import base64
import json
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
read = lambda f: open(os.path.join(here, f)).read()
programs = json.load(open(sys.argv[2]))
for p in programs.values():
    del p["source"]
page = read("page.html")
picture = lambda f: "data:image/webp;base64," + base64.b64encode(open(os.path.join(here, "chip", f), "rb").read()).decode()
layers = '<img alt="" width="2000" height="576" src="%s">' % picture("rest.webp")
layers += "".join('<img alt="" src="%s">' % picture("core%d.webp" % c) for c in (1, 2, 3, 4))
tags = [("1", 14.6, 51), ("2", 37.3, 24), ("3", 21.5, 78), ("4", 26.0, 17), ("program memory", 70.4, 50)]
layers += "".join('<span style="left:%s%%;top:%s%%%s">%s</span>' % (x, y, ";color:var(--c%s);font-weight:700" % t if len(t) == 1 else "", t)
                  for t, x, y in tags)
for mark, text in (("/*CHIP*/", read("chip.mjs").replace("export ", "")),
                   ("/*PROGRAMS*/null", json.dumps(programs, separators=(",", ":"))),
                   ("<!--LAYERS-->", layers),
                   ("/*WASM*/", base64.b64encode(open(sys.argv[1], "rb").read()).decode()),
                   ("<!--RUNS-->", str(len(json.load(open(sys.argv[3])))))):
    assert page.count(mark) == 1, mark
    page = page.replace(mark, text)
sys.stdout.write(page)
