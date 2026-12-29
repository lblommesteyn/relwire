"""Independent serial peers use only package pins and wall-clock time."""
import os
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer
import image_i2c
import image_spi
import image_uart
from relwire_tt import Core, RelWireChip, decode, load_stream

# Scale fixed-tick programs with the input clock. Physical-rate tests below
# use absolute times and separately compiled board-specific constants.
SCALE = 2 if os.environ.get("RELWIRE_ECP5") else 1

def tick_delay(ns, unit="ns"):
    return Timer(ns * SCALE, unit=unit)

async def send(d, b):
    await FallingEdge(d.clk)
    d.data.value = b
    await ClockCycles(d.clk, 2, rising=False)
    d.stb.value = 1
    await ClockCycles(d.clk, 3, rising=False)
    d.stb.value = 0
    await ClockCycles(d.clk, 3, rising=False)

async def boot(d, img, cores, idle=15, host_api=False, raw=False):
    cocotb.start_soon(Clock(d.clk, 20 * SCALE, unit="ns").start())
    d.rst_n.value = 0
    d.idle.value = idle
    d.peer_oe.value = 0
    d.stb.value = 0
    await ClockCycles(d.clk, 8)
    d.rst_n.value = 1
    await ClockCycles(d.clk, 8)
    if host_api:
        # Record the synchronous MicroPython port interface and replay every
        # loader transition at the package pins, including frame reset.
        actions = []
        class Port:
            def set_data(self, value): actions.append((d.data, value))
            def set_frame(self, value): actions.append((d.frame, value))
            def set_strobe(self, value): actions.append((d.stb, value))
            def wait(self, cycles): actions.append((None, cycles))
        RelWireChip(Port()).load(img, cores)
        await FallingEdge(d.clk)
        for signal, value in actions:
            if signal is None:
                await ClockCycles(d.clk, value, rising=False)
            else:
                signal.value = value
    else:
        for b in load_stream(img, cores, raw=raw):
            await send(d, b)

async def fields(d, img, core):
    value = 0
    for idx in range(8):
        for b in (8, core, idx):
            await send(d, b)
        await ClockCycles(d.clk, 2, rising=False)
        value |= int(d.status.value) << (8*idx)
    return decode(img, value)

async def finish(d):
    await tick_delay(20000, unit="ns")
    assert int(d.status.value) & 64, "cores failed to halt"
    await send(d, 7)

@cocotb.test(timeout_time=3, timeout_unit="ms")
async def uart_external_tx(d):
    await boot(d, image_uart, [Core([], {})])
    await tick_delay(8003, unit="ns")
    bits = "01100101"
    d.peer_oe.value = 1
    for i,b in enumerate("0"+bits+"1"):
        d.peer_out.value = int(b)
        await tick_delay(21780 + [0,37,-23][i%3], unit="ns")
    await finish(d)
    assert (await fields(d, image_uart, 0))["data"] == bits

@cocotb.test(timeout_time=3, timeout_unit="ms")
async def uart_external_rx(d):
    bits = "01100101"
    await boot(d, image_uart, [Core(["tx"], {"data": bits})])
    await FallingEdge(d.scl)
    await tick_delay(11000, unit="ns")
    samples = []
    for _ in range(10):
        samples.append(str(d.scl.value))
        await tick_delay(22000, unit="ns")
    assert "".join(samples) == "0"+bits+"1"

@cocotb.test(timeout_time=3, timeout_unit="ms")
async def spi_external_controller(d):
    mosi, miso = "01101001", "11000101"
    await boot(d, image_spi, [Core(["target"], {"miso":miso}), Core([], {})], idle=13)
    await tick_delay(8403, unit="ns")
    d.peer_oe.value = 7
    seen = []
    for b in mosi:
        d.peer_out.value = int(b)<<2
        await tick_delay(7003, unit="ns")
        d.peer_out.value = int(b)<<2 | 2
        await tick_delay(113, unit="ns")
        seen.append(str((int(d.bus.value)>>3)&1))
        await tick_delay(6903, unit="ns")
    d.peer_out.value = 0
    await tick_delay(7100, unit="ns")
    d.peer_out.value = 1
    await finish(d)
    assert "".join(seen)==miso
    for core in range(2):
        got = await fields(d, image_spi, core)
        assert (got["mosi"],got["miso"])==(mosi,miso)

@cocotb.test(timeout_time=3, timeout_unit="ms")
async def i2c_external_target(d):
    addr, payload = "10100110","01011101"
    await boot(d, image_i2c, [Core(["controller"], {"addr":addr,"data":payload}), Core([], {})])
    await FallingEdge(d.sda)
    assert int(d.scl.value)==1
    await FallingEdge(d.scl)
    d.peer_out.value=0
    d.peer_oe.value=1
    await tick_delay(22003, unit="ns")
    assert int(d.scl.value)==0 and int(d.oe.value)&1==0
    d.peer_oe.value=0
    seen=[]
    for i in range(18):
        if i in (8,17):
            d.peer_oe.value=2
        await RisingEdge(d.scl)
        seen.append(str(d.sda.value))
        await FallingEdge(d.scl)
        d.peer_oe.value=0
    await RisingEdge(d.scl)
    assert int(d.sda.value)==0
    await RisingEdge(d.sda)
    assert int(d.scl.value)==1
    await finish(d)
    assert "".join(seen)==addr+"0"+payload+"0"
    for core in range(2):
        got=await fields(d,image_i2c,core)
        assert (got["addr"],got["ack"],got["data"],got["ack2"])==(addr,"0",payload,"0")

@cocotb.test(timeout_time=2, timeout_unit="ms")
async def arbitrate_poll_reply(d):
    import image_poll
    winner, loser, reply = "0011", "1011", "1100"
    await boot(d,image_poll,[Core(["initiator"],{"id":loser,"request":"0"}),
                             Core(["initiator"],{"id":winner,"request":"1"}),
                             Core(["target"],{"reply":reply}),Core([],{})])
    await FallingEdge(d.scl)
    captured=[]
    for _ in range(13):
        await RisingEdge(d.scl)
        captured.append(str(d.sda.value))
        await FallingEdge(d.scl)
    await finish(d)
    prefix=winner+"1"+reply
    crc=0
    for bit in prefix:
        carry=(crc>>3)^int(bit)
        crc=((crc<<1)&15)^(3 if carry else 0)
    assert "".join(captured)==prefix+format(crc,"04b")
    for core in range(4):
        got=await fields(d,image_poll,core)
        assert (got["id"],got["request"],got["reply"])==(winner,"1",reply)

@cocotb.test(timeout_time=3, timeout_unit="ms")
async def external_wins_arbitration(d):
    """An independent controller joins START, wins bit 0, and clocks the rest."""
    wanted, data = "00100110", "10110010"
    await boot(d,image_i2c,[Core(["controller"],{"addr":"10100110","data":"01001101"}),
                            Core(["target"],{"ack":"0","ack2":"0"}),Core([],{})])
    await FallingEdge(d.sda)
    d.peer_out.value=0
    d.peer_oe.value=2
    await FallingEdge(d.scl)
    for i,b in enumerate(wanted+"1"+data+"1"):
        low_sda=2 if b=="0" else 0
        d.peer_oe.value=1|low_sda
        await tick_delay(22003,unit="ns")
        d.peer_oe.value=low_sda
        await tick_delay(5000,unit="ns")
        assert int(d.scl.value)==1
        assert int(d.sda.value)==(0 if i in (8,17) else int(b))
        if i>0 and i not in (8,17):
            assert int(d.oe.value)&3==0, "loser drove after surrender"
        await tick_delay(5000,unit="ns")
    d.peer_oe.value=1
    await tick_delay(2000,unit="ns")
    d.peer_oe.value=3
    await tick_delay(20000,unit="ns")
    d.peer_oe.value=2
    await tick_delay(10000,unit="ns")
    d.peer_oe.value=0
    await finish(d)
    for core in range(3):
        got=await fields(d,image_i2c,core)
        assert (got["addr"],got["data"])==(wanted,data)

@cocotb.test(timeout_time=2, timeout_unit="ms")
@cocotb.parametrize(mode=[0,1,2,3])
async def spi_external_target(d, mode):
    import importlib
    img=importlib.import_module("image_spi"+(str(mode) if mode else ""))
    idle=mode>>1
    mosi,miso="10010110","00101101"
    # The board supplies the passive clock bias while the controller releases it.
    await boot(d,img,[Core(["controller"],{"mosi":mosi}),Core([],{})],idle=13|(idle<<1))
    await FallingEdge(d.scl)  # chip select on pin 0
    leading=FallingEdge if idle else RisingEdge
    trailing=RisingEdge if idle else FallingEdge
    d.peer_oe.value=8
    received=[]
    for bit in miso:
        if mode%2:
            await leading(d.sda)  # clock on pin 1
        d.peer_out.value=int(bit)<<3
        if mode%2:
            await trailing(d.sda)
        else:
            await leading(d.sda)
        received.append(str((int(d.bus.value)>>2)&1))
        if not mode%2:
            await trailing(d.sda)
    await RisingEdge(d.scl)
    await finish(d)
    assert "".join(received)==mosi
    for core in (0,1):
        got=await fields(d,img,core)
        assert (got["mosi"],got["miso"])==(mosi,miso)

@cocotb.test(timeout_time=2, timeout_unit="ms")
@cocotb.parametrize(fault=["clean","parity","stop","omitted_cores","host_load"])
async def uart7e1_external_tx(d, fault):
    import image_7e1
    await boot(d,image_7e1,[Core([], {}) for _ in range(1 if fault in ("omitted_cores","host_load") else 4)], host_api=fault=="host_load", raw=fault=="omitted_cores")
    # A pin-level status monitor must see the transient mismatch even when
    # a later event overwrites last_code.
    observed=[]
    async def monitor():
        for _ in range(14000):
            await FallingEdge(d.clk)
            observed.append((int(d.status.value)>>3)&7)
    monitor_task=cocotb.start_soon(monitor())
    await tick_delay(8003, unit="ns")
    bits="1010100"
    parity=(bits.count("1")%2)^(fault=="parity")
    d.peer_oe.value=1
    for b in "0"+bits+str(parity)+str(int(fault!="stop")):
        d.peer_out.value=int(b)
        await tick_delay(22013,unit="ns")
    d.peer_out.value=1
    await monitor_task
    assert (7 in observed)==(fault in ("parity","stop","omitted_cores"))
    await finish(d)
    assert (await fields(d,image_7e1,0))["data"]==bits

@cocotb.test(timeout_time=3, timeout_unit="ms")
async def uart_standard_baud(d):
    import image_uart9600
    await boot(d,image_uart9600,[Core([], {}) for _ in range(4)])
    await Timer(8307,unit="ns")
    bits="11010001"
    d.peer_oe.value=1
    for b in "0"+bits+"1":
        d.peer_out.value=int(b)
        await Timer(104167,unit="ns")  # independent 9600 baud source
    await finish(d)
    assert (await fields(d,image_uart9600,0))["data"]==bits

@cocotb.test(timeout_time=2, timeout_unit="ms")
@cocotb.parametrize(khz=[100,400])
async def i2c_external_controller_rate(d,khz):
    await drive_i2c_write(d, khz, 6505)

async def drive_i2c_write(d, khz, start_ns):
    import image_i2c_ns
    cores=[Core(["target"],{"ack":"0","ack2":"0"})]+[Core([], {}) for _ in range(3)]
    await boot(d,image_i2c_ns,cores)
    await Timer(start_ns,unit="ns")
    low,high=(5500,4500) if khz==100 else (1500,1000)
    d.peer_out.value=0
    d.peer_oe.value=2
    await Timer(5000,unit="ns")
    addr,data="10100110","01011101"
    for n,b in enumerate(addr+"1"+data+"1"):
        # Hold prior SDA until SCL has fallen, then give the peer setup time.
        prev=int(d.peer_oe.value)&2
        d.peer_oe.value=prev|1
        await Timer(100,unit="ns")
        mask=0 if b=="1" else 2
        d.peer_oe.value=mask|1
        await Timer(low-100,unit="ns")
        d.peer_oe.value=mask
        await Timer(high//2,unit="ns")
        assert int(d.sda.value)==(0 if n in (8,17) else int(b)),(khz,n)
        await Timer(high-high//2,unit="ns")
    d.peer_oe.value=1
    await Timer(200,unit="ns")
    d.peer_oe.value=3
    await Timer(low,unit="ns")
    d.peer_oe.value=2
    await Timer(high,unit="ns")
    d.peer_oe.value=0
    await finish(d)
    for core in range(4):
        got=await fields(d,image_i2c_ns,core)
        assert (got["addr"],got["data"])==(addr,data)

@cocotb.test(timeout_time=3, timeout_unit="ms")
@cocotb.parametrize(command=["1100","1101"])
async def clockless_external_responder(d,command):
    import image_handshake
    await boot(d,image_handshake,[Core(["initiator"],{"cmd":command})]+[Core([],{}) for _ in range(3)],idle=0)
    reply="0101" if command[-1]=="1" else ""
    received=[]
    for i,b in enumerate(command+reply):
        await RisingEdge(d.scl)  # REQ
        await tick_delay(3107+(7-i)*830,unit="ns")  # independently varying service time
        d.peer_oe.value=2 if i<4 else 6
        d.peer_out.value=0 if i<4 else int(b)<<2
        await tick_delay(641,unit="ns")
        received.append(str((int(d.bus.value)>>2)&1))
        d.peer_out.value=2 if i<4 else 2|(int(b)<<2)
        await FallingEdge(d.scl)
        await tick_delay(2497,unit="ns")
        d.peer_out.value=0 if i<4 else int(b)<<2
    await finish(d)
    assert "".join(received)==command+reply
    for core in range(4):
        f=await fields(d,image_handshake,core)
        assert f["cmd"]==command and (not reply or f["answer"]==reply)

# SWD. SWCLK is pin 0, SWDIO pin 1. The peers are written from the ADIv5 packet
# format, with the word LSB first; they share nothing with the RelWire program.
WORD = 0x2BA01477
WORD_BITS = [(WORD >> i) & 1 for i in range(32)]
SWD_ACK = {"ok": [1,0,0], "wait": [0,1,0], "fault": [0,0,1]}

@cocotb.test(timeout_time=2, timeout_unit="ms")
@cocotb.parametrize(rnw=[0,1], ack=["ok","wait","fault"])
async def swd_external_target(d, rnw, ack):
    """A target that samples on the rising edge and moves SWDIO just after it."""
    import image_swd
    a, rpar = ("00", 1) if rnw else ("10", 1)
    inputs = {"apndp":"0", "rnw":str(rnw), "a":a, "rpar":str(rpar)}
    roles = ["host"]
    if not rnw:
        roles.append("source")
        inputs["data"] = "".join(map(str, WORD_BITS))
    await boot(d, image_swd, [Core(roles, inputs)] + [Core([], {}) for _ in range(3)], idle=14)
    async def rise():
        await RisingEdge(d.scl)
        return int(d.sda.value)
    async def drive(bit):
        await Timer(11, unit="ns")
        assert int(d.oe.value) & 2 == 0, "the chip still drives SWDIO"
        d.peer_out.value = bit << 1
        d.peer_oe.value = 2
    async def release():
        await Timer(11, unit="ns")
        d.peer_oe.value = 0
    request = [await rise() for _ in range(8)]
    assert request == [1, 0, rnw, int(a[0]), int(a[1]), rpar, 0, 1]
    assert (request[1] ^ request[2] ^ request[3] ^ request[4]) == request[5]
    await rise()                         # turnaround
    out = SWD_ACK[ack] + (WORD_BITS + [sum(WORD_BITS) & 1] if rnw and ack == "ok" else [])
    for bit in out:
        await drive(bit)
        assert await rise() == bit
    await release()
    await rise()                         # turnaround back to the host
    if not rnw and ack == "ok":
        got = [await rise() for _ in range(33)]
        assert got[:32] == WORD_BITS and got[32] == sum(WORD_BITS) & 1
    assert [await rise() for _ in range(8)] == [0] * 8
    await finish(d)
    for core in range(4):
        got = await fields(d, image_swd, core)
        assert got["ack"] == "".join(map(str, SWD_ACK[ack]))
        if ack == "ok":
            assert got["data"] == "".join(map(str, WORD_BITS))

@cocotb.test(timeout_time=2, timeout_unit="ms")
@cocotb.parametrize(rnw=[0,1])
async def swd_external_host(d, rnw):
    """A debug probe at 200 kHz: changes SWDIO as it drops SWCLK, reads before it raises it."""
    import image_swd
    target = Core(["target","source"], {"ack":"100","data":"".join(map(str,WORD_BITS))}) if rnw \
        else Core(["target"], {"ack":"100"})
    await boot(d, image_swd, [target] + [Core([], {}) for _ in range(3)], idle=14)
    d.peer_oe.value = 1
    d.peer_out.value = 0
    await tick_delay(5003, unit="ns")
    async def cycle(bit=None):
        """One clock from SWCLK low. bit None: let SWDIO go and read it."""
        d.peer_oe.value = 1 if bit is None else 3
        d.peer_out.value = 0 if bit is None else bit << 1
        await tick_delay(2500, unit="ns")
        if bit is not None:
            assert int(d.oe.value) & 2 == 0, "the chip drives SWDIO against the host"
        value = int(d.sda.value)
        d.peer_out.value = 1 | (0 if bit is None else bit << 1)
        await tick_delay(2500, unit="ns")
        return value
    a = [0, 0] if rnw else [1, 0]
    for bit in [1, 0, rnw] + a + [rnw ^ a[0] ^ a[1], 0, 1]:
        await cycle(bit)
    await cycle()
    assert [await cycle() for _ in range(3)] == [1, 0, 0]
    parity = sum(WORD_BITS) & 1
    if rnw:
        assert [await cycle() for _ in range(33)] == WORD_BITS + [parity]
        await cycle()
    else:
        await cycle()
        for bit in WORD_BITS + [parity]:
            await cycle(bit)
    for _ in range(8):
        await cycle(0)
    d.peer_oe.value = 1
    d.peer_out.value = 0
    await finish(d)
    for core in range(4):
        assert (await fields(d, image_swd, core))["data"] == "".join(map(str, WORD_BITS))

# MDIO, IEEE 802.3 Clause 22. MDC is pin 0, MDIO pin 1. The frame is written out
# from the standard, most significant bit first.
def mdio_frame(read, phy, reg, data):
    text = "1" * 32 + "01" + ("10" if read else "01") + format(phy, "05b") + format(reg, "05b")
    return [int(c) for c in text + "10" + format(data, "016b")]

@cocotb.test(timeout_time=2, timeout_unit="ms")
@cocotb.parametrize(read=[0,1])
async def mdio_external_phy(d, read):
    """A PHY that samples at MDC rising and moves MDIO 300 ns after it."""
    import image_mdio
    reg, data = (0x01, 0xA5C3) if read else (0x12, 0x3C9A)
    inputs = {"op":"10" if read else "01", "phyad":format(0x15,"05b"), "regad":format(reg,"05b")}
    if not read:
        inputs["wdata"] = format(data, "016b")
    await boot(d, image_mdio, [Core(["sta"], inputs)] + [Core([], {}) for _ in range(3)], idle=14)
    want = mdio_frame(read, 0x15, reg, data)
    for n in range(64):
        await RisingEdge(d.scl)
        assert int(d.sda.value) == want[n], "bit %d" % n
        host_drives = int(d.oe.value) & 2 != 0
        assert host_drives == (not read or n < 46), "bit %d: wrong side drives MDIO" % n
        if read and n >= 46:
            await tick_delay(300, unit="ns")
            d.peer_oe.value = 2 if n < 63 else 0
            d.peer_out.value = want[n + 1] << 1 if n < 63 else 0
    await finish(d)
    for core in range(4):
        got = await fields(d, image_mdio, core)
        assert got["rdata" if read else "wdata"] == format(data, "016b")
        assert got["regad"] == format(reg, "05b")

@cocotb.test(timeout_time=2, timeout_unit="ms")
@cocotb.parametrize(read=[0,1])
async def mdio_external_sta(d, read):
    """A master at 333 kHz: moves MDIO while MDC is low, reads just before it raises MDC."""
    import image_mdio
    reg, data = (0x01, 0xA5C3) if read else (0x12, 0x3C9A)
    phy = Core(["phy"], {"rdata":format(data, "016b")} if read else {})
    await boot(d, image_mdio, [phy] + [Core([], {}) for _ in range(3)], idle=14)
    d.peer_oe.value = 1
    d.peer_out.value = 0
    await tick_delay(5003, unit="ns")
    want = mdio_frame(read, 0x15, reg, data)
    for n in range(64):
        ours = not read or n < 46
        d.peer_oe.value = 3 if ours else 1
        d.peer_out.value = want[n] << 1 if ours else 0
        await tick_delay(1500, unit="ns")
        assert int(d.sda.value) == want[n], "bit %d" % n
        assert (int(d.oe.value) & 2 != 0) == (read and n >= 47), "bit %d: wrong side drives MDIO" % n
        d.peer_out.value = 1 | (want[n] << 1 if ours else 0)
        await tick_delay(1500, unit="ns")
        d.peer_out.value = want[n] << 1 if ours else 0
    await tick_delay(200, unit="ns")
    d.peer_oe.value = 1
    d.peer_out.value = 0
    await finish(d)
    for core in range(4):
        got = await fields(d, image_mdio, core)
        assert got["rdata" if read else "wdata"] == format(data, "016b")

# Cover all 11 clock slots of an FPGA tick at a fixed subcycle offset.
if SCALE == 2 and os.environ.get("RELWIRE_PHASE_SWEEP") == "1":
    @cocotb.test(timeout_time=2, timeout_unit="ms")
    @cocotb.parametrize(slot=list(range(11)))
    async def board_i2c_phase(d, slot):
        await drive_i2c_write(d, 400, 6505 + 40 * slot)
