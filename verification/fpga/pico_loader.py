"""MicroPython on a Pico. Copy relwire_tt.py and a 440 ns i2c_ns image alongside this file."""
from machine import Pin
from time import sleep_us
from relwire_tt import Core, RelWireChip
import i2c_image as img

class Port:
    def __init__(self):
        self.data=[Pin(i,Pin.OUT,value=0) for i in range(8)]
        self.status=[Pin(i,Pin.IN) for i in range(8,16)]
        self.strobe=Pin(16,Pin.OUT,value=0)
        self.frame=Pin(17,Pin.OUT,value=0)
        self.reset=Pin(18,Pin.OUT,value=0)
        sleep_us(10)
        self.reset(1)
    def set_data(self,b):
        for i,p in enumerate(self.data):
            p((b>>i)&1)
    def read_out(self):
        return sum(p()<<i for i,p in enumerate(self.status))
    def set_strobe(self,v):
        self.strobe(v)
    def set_frame(self,v):
        self.frame(v)
    def wait(self,cycles):
        sleep_us(max(1,(cycles+24)//25))

def run(external=False):
    # External controller writes 0x5D to the listening RelWire target at 0x53.
    cores=[Core(["target"],{"ack":"0","ack2":"0"}),Core([],{})]
    if not external:
        cores.insert(0,Core(["controller"],{"addr":"10100110","data":"01011101"}))
    chip=RelWireChip(Port())
    chip.load(img,cores)
    chip.run_until_halted(max_wait=500_000_000)
    values=[chip.fields(img,i) for i in range(len(cores))]
    for v in values:
        assert (v["addr"],v["data"],v["ack"],v["ack2"])==("10100110","01011101","0","0"),v
    print(values)
