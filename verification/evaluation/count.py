"""Usage: python count.py /path/to/pico-examples /path/to/pioasm"""
import json
from pathlib import Path
import re
import runpy
import subprocess
import sys
import tempfile

examples=Path(sys.argv[1]).resolve()
assembler=Path(sys.argv[2]).resolve()
rev=subprocess.check_output(["git","-C",examples,"rev-parse","HEAD"],text=True).strip()
assert rev=="0d62f75bafc2c8120d3276c3343d1a9195e909e9"
print("target,source,program,source_lines,words,word_bits,instruction_bits")
with tempfile.TemporaryDirectory() as tmp:
    out=Path(tmp)
    for family in ("uart_rx","uart_tx","spi","i2c"):
        source=examples/"pio"/family/(family+".pio")
        obj=out/"pio.json"
        subprocess.run([assembler,"-o","json",source,obj],check=True)
        programs=json.loads(obj.read_text())["programs"]
        # Program body includes assembler directives and labels. Exclude embedded host C and comments.
        body=re.sub(r'%\s*c-sdk\s*\{.*?%\}',"",source.read_text(),flags=re.S)
        sections=re.split(r'(?m)^\.program\s+(\w+)',body)
        sizes={name:sum(bool(l.split(";",1)[0].strip()) for l in chunk.splitlines())+1
               for name,chunk in zip(sections[1::2],sections[2::2])}
        for p in programs:
            n=len(p["instructions"])
            print(f"PIO,{source.name},{p['name']},{sizes[p['name']]},{n},16,{16*n}")
    for name in ("uart","spi","i2c","spi1","spi2","spi3","poll_reply"):
        root=Path("examples") if name in ("uart","spi","i2c") else Path("verification/programs")
        source=root/(name+".rw")
        image=out/"program.py"
        subprocess.run(["dune","exec","relwirec","--",source,"--emit-image",image],check=True,stdout=subprocess.DEVNULL)
        n=len(runpy.run_path(str(image))["WORDS"])
        loc=sum(bool(l.split("#",1)[0].strip()) for l in source.read_text().splitlines())
        print(f"RelWire,{source.name},{name},{loc},{n},26,{26*n}")
