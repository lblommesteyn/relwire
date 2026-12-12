import cocotb
from cocotb.triggers import ClockCycles
from peers import boot
from relwire_tt import Core
import image_same

@cocotb.test()
async def stable(d):
    await boot(d,image_same,[Core(["tx"],{})],idle=1)
    await ClockCycles(d.clk,1500)
    assert int(d.status.value)&0xf8==0x88
    assert int(d.oe.value)==0
    d._log.info("Already high, supplier MATCH but aggregate halt absent after 1500 clocks")

@cocotb.test()
async def transition(d):
    await boot(d,image_same,[Core(["tx"],{})],idle=0)
    await ClockCycles(d.clk,1500)
    assert int(d.status.value)&0xf8==0xc8
    d._log.info("Low idle control, aggregate halt reached")
