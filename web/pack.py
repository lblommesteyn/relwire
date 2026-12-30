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
for mark, text in (("/*CHIP*/", read("chip.mjs").replace("export ", "")),
                   ("/*PROGRAMS*/null", json.dumps(programs, separators=(",", ":"))),
                   ("/*WASM*/", base64.b64encode(open(sys.argv[1], "rb").read()).decode()),
                   ("<!--RUNS-->", str(len(json.load(open(sys.argv[3])))))):
    assert page.count(mark) == 1, mark
    page = page.replace(mark, text)
sys.stdout.write(page)
