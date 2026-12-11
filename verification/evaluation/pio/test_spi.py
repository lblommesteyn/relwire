"""Cycle-step the assembled subset used by spi_participant.pio against eight-clock frames.

Assume unstalled empty RX FIFO, preloaded TX FIFO, left shift, 16-bit autopush,
IN base 0 (MOSI/MISO), OUT/SET base 1 and observer GPIO OEOVER forced low.
"""
from pathlib import Path
import json
import subprocess
import sys
import tempfile

def transfer(code,tx,rx,observer):
    pc=x=osr=isr=miso=oe=samples=0
    read=[]
    for cycle in range(304):
        cs=int(cycle<12 or cycle>=284)
        phase=max(0,cycle-20)
        active=20<=cycle<276
        i=min(7,phase//32)
        clk=int(active and phase%32>=16)
        mosi=(tx>>(7-i))&1
        pad=(rx>>(7-i))&1 if observer else miso
        if active and phase%32==16:
            assert observer or oe
            read.append(pad)
        if cs: assert not oe or observer
        w=code[pc]
        op=w>>13
        arg=(w>>5)&7
        n=w&31
        if op==4 and w==0x80a0:
            osr=rx<<24
        elif op==1:
            assert (w>>5)&3==0 and n in (2,3)
            if (cs if n==2 else clk)!=((w>>7)&1): continue
        elif op==7 and arg==1: x=n
        elif op==7 and arg==4: oe=n&1
        elif op==3 and arg==0 and n==1:
            miso=(osr>>31)&1
            osr=(osr<<1)&0xffffffff
        elif op==2 and arg==0 and n==2:
            isr=(isr<<2)|(pad<<1)|mosi
            samples+=1
        elif op==0 and arg==2:
            take=x!=0
            x=(x-1)&0xffffffff
            if take:
                pc=n
                continue
        else: raise AssertionError(hex(w))
        pc=(pc+1)%len(code)
    assert samples==8 and read==[(rx>>(7-i))&1 for i in range(8)]
    for i in range(8):
        assert (isr>>(2*i))&3==(((rx>>i)&1)<<1)|((tx>>i)&1)

with tempfile.TemporaryDirectory() as scratch:
    path=Path(scratch)/"compiled.json"
    subprocess.run([sys.argv[1],"-o","json",Path(__file__).with_name("spi_participant.pio"),path],check=True)
    code=[int(i["hex"],16) for i in json.loads(path.read_text())["programs"][0]["instructions"]]
    for i in range(256):
        for role in (False,True): transfer(code,i,i^0x96,role)
    print(f"{len(code)} assembled PIO words, 512 single-frame target/observer simulations passed")
