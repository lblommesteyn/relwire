import cocotb
from cocotb.triggers import ClockCycles, FallingEdge, Timer
from peers import boot, send, image_spi, fields
from relwire_tt import Core, load_stream

@cocotb.test()
async def abort_and_recover(d):
    cores=[Core(["target"],{"miso":"10010110"})]
    await boot(d,image_spi,cores,idle=13)
    d.peer_oe.value=7
    d.peer_out.value=1
    for n in [0,1,7,8]:
        await ClockCycles(d.clk,300)
        d.arm.value=1
        await ClockCycles(d.clk,3)
        d.arm.value=0
        d.peer_out.value=0
        await Timer(8403,unit="ns")
        for b in "01010011"[:n]:
            d.peer_out.value=int(b)<<2
            await Timer(7000,unit="ns")
            d.peer_out.value=(int(b)<<2)+2
            assert int(d.guarded.value)==1
            await Timer(7000,unit="ns")
            d.peer_out.value=int(b)<<2
        await Timer(7200,unit="ns")
        assert int(d.guarded.value)==1
        d.peer_out.value=1
        await Timer(1,unit="ns")
        assert int(d.guarded.value)==0
        await ClockCycles(d.clk,300)
        assert bool(int(d.oe.value)&8)==(n<8)
        if n<8:
            d.peer_out.value=0
            await ClockCycles(d.clk,10)
            assert int(d.guarded.value)==0
            d.peer_out.value=1
            await FallingEdge(d.clk)
            d.frame.value=1
            await ClockCycles(d.clk,8)
            assert int(d.oe.value)==0
            d.frame.value=0
            await ClockCycles(d.clk,8)
            for byte in load_stream(image_spi,cores):
                await send(d,byte)
        else:
            assert int(d.status.value)&64
            await send(d,7)
            assert (await fields(d,image_spi,0))["mosi"]=="01010011"
        d._log.info("Clocks=%d guard released and recovery checked",n)
