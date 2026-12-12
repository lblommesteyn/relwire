import os
from pathlib import Path
from types import SimpleNamespace
import random
import cocotb
from cocotb.triggers import ClockCycles, FallingEdge, Timer
from peers import boot, fields, send
from relwire_tt import Core, load_stream
import image_push, image_transient, image_7e1

def vectors():
    for line in Path(os.environ["AUDIT_CASES"]).read_text().splitlines():
        a,b,wait,mode,win,w,k=line.split()
        words=list(map(int,w.split(",")))
        ks=list(map(int,k.split(",")))
        n=len(a)
        # Independent ISA v1 encoding for this restricted grammar.
        assert words[:4]==[0x900003+(n<<8),0x284000,0x400000,0x384000]
        assert words[4]==0x710001 and words[5]>>20==4 and words[6:]==[0]
        assert ks[0]==int(wait) and ks[(words[5]>>13)&7]==3
        assert (min if mode=="1" else max)(a,b)==win
        img=SimpleNamespace(WORDS=words,CONSTS=ks,WIRES=[("D",int(mode))],
            ROLES={"tx":0},LAYOUT={"x":(0,n)},LITS={})
        yield img,a,b,win,int(mode)==1

async def reset(d, idle):
    await FallingEdge(d.clk)
    d.stb.value=0
    d.frame.value=0
    d.peer_oe.value=0
    d.idle.value=idle
    d.rst_n.value=0
    await ClockCycles(d.clk,8)
    d.rst_n.value=1
    await ClockCycles(d.clk,8)

@cocotb.test()
async def contests(d):
    for i,(img,a,b,win,idle) in enumerate(vectors()):
        cores=[Core(["tx"],{"x":v}) for v in (a,b)]
        if not i:
            await boot(d,img,cores,idle=int(idle))
        else:
            await reset(d,int(idle))
            for byte in load_stream(img,cores):
                await send(d,byte)
        await ClockCycles(d.clk,1400)
        assert int(d.status.value)&64, (i,a,b)
        assert int(d.captured.value)==(8 if a!=b else 0), (i,a,b,d.captured.value)
        await send(d,7)
        for j in range(4):
            assert (await fields(d,img,j))["x"]==win, (i,a,b,j)
    assert i==47
    d._log.info("48 compiled contests, four readbacks each, arbitration flag checked")

@cocotb.test()
async def overwrite(d):
    await boot(d,image_transient,[Core(["tx"],{})])
    await ClockCycles(d.clk,90)
    assert int(d.status.value)&64
    assert int(d.status.value)>>3&7==1
    assert int(d.captured.value)==128
    d._log.info("MISMATCH overwritten by MATCH, separate capture retained code 7")

@cocotb.test()
async def push(d):
    await boot(d,image_push,[Core(["tx"],{"x":"0"})])
    for _ in range(150):
        await FallingEdge(d.clk)
        assert int(d.oe.value)==0
    assert int(d.captured.value)==8
    await send(d,7)
    assert (await fields(d,image_push,0))["x"]=="1"

@cocotb.test()
async def framing(d):
    await boot(d,image_push,[])
    rng=random.Random(4803)
    for cmd,size in [(1,6),(2,4),(3,4),(4,3),(5,3),(8,3),(255,8)]:
        for length in range(1,size):
            await send(d,cmd)
            for _ in range(length-1):
                await send(d,rng.randrange(256))
            await Timer(rng.randrange(1,20),unit="ns")
            d.frame.value=1
            await ClockCycles(d.clk,8)
            assert not int(d.status.value)&128 and int(d.oe.value)==0
            d.frame.value=0
            await ClockCycles(d.clk,5)
            for byte in [3,0,0,0x5a,8,0,0]:
                await send(d,byte)
            assert int(d.status.value)==0x5a
    d._log.info("24 partial or unknown commands recovered by frame reset")

@cocotb.test()
async def malformed(d):
    bits="1010100"
    await boot(d,image_7e1,[])
    for i,phase in enumerate([1,4,7,10,13,16,19,2,11]):
        if i:
            await reset(d,15)
            for byte in load_stream(image_7e1,[]):
                await send(d,byte)
        await Timer(8000+phase,unit="ns")
        d.peer_oe.value=1
        parity=(bits.count("1")%2)^(i%3==1)
        for bit in "0"+bits+str(parity)+str(int(i%3!=2)):
            d.peer_out.value=int(bit)
            await Timer(22000,unit="ns")
        await ClockCycles(d.clk,150)
        assert int(d.status.value)&64
        assert int(d.captured.value)==(0 if i%3==0 else 128), (phase,d.captured.value)
        await send(d,7)
        assert (await fields(d,image_7e1,0))["data"]==bits
    d._log.info("Nine phase offsets across clean, parity and stop cases")
