"""Execute the actual PIO target's OE control path on RelWire-derived cuts."""
from pathlib import Path
import json, subprocess, sys, tempfile
with tempfile.TemporaryDirectory() as tmp:
    out=Path(tmp)/"pio.json"
    subprocess.run([sys.argv[1],"-o","json","verification/evaluation/pio/spi_participant.pio",out],check=True)
    code=[int(i["hex"],16) for i in json.loads(out.read_text())["programs"][0]["instructions"]]
cases=subprocess.check_output(["dune","exec","verification/audit/abort.exe"],text=True)
for i,line in enumerate(cases.splitlines()):
    cut,stuck,trace=line.split()
    pc=x=oe=0
    for t,s in enumerate(map(int,trace)):
        cs,clk=s>>1,s&1
        w=code[pc]
        if w==0x80a0 or w in (0x6001,0x4002): pass  # preloaded FIFO, unstalled data path
        elif w>>13==1:
            assert w&31 in (2,3)
            if (cs if w&31==2 else clk)!=(w>>7&1): continue
        elif w>>5==0xe080>>5: oe=w&1
        elif w>>5==0xe020>>5: x=w&31
        elif w>>5==2:
            if x:
                x-=1
                pc=w&31
                continue
        else: raise ValueError(hex(w))
        pc=(pc+1)%len(code)
    assert (stuck=="true")==bool(oe)==(i<8)
    print(f"completed clocks={i} cut={cut} model_oe={stuck} PIO_oe={oe} wait_pc={pc}")
assert i==8
