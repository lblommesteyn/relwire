"""Generate an Icarus delay model for this nextpnr ECP5 packing.

Expand max SDF arcs onto the relevant inputs of each output equation. This
avoids depending on Icarus support for INTERCONNECT and vendor timing checks.
"""
import json
import sys
from pathlib import Path
from collections import defaultdict

base = Path(sys.argv[1])
design, = json.loads((base/'route.json').read_text())['modules'].values()
sdf = (base/'route.sdf').read_text().replace(chr(92), '')
assert '(TIMESCALE 1ps)' in sdf
routes = {}
arcs = defaultdict(dict)
for line in sdf.splitlines():
    words = line.strip().split()
    if not words:
        continue
    if words[0] == '(INSTANCE':
        name = words[1][:-1]
    if words[0] not in ('(INTERCONNECT', '(IOPATH'):
        continue
    rise, fall = [int(w.rstrip(')').split(':')[-1]) for w in words[3:]]
    assert rise == fall and rise >= 0
    if words[0] == '(INTERCONNECT':
        dst = tuple(words[2].rsplit('/', 1))
        assert dst not in routes
        routes[dst] = rise
    else:
        arcs[name][words[1],words[2]] = rise

print("`timescale 1ps/1ps")
print("module routed(input clk, reset_n, strobe, frame, input [7:0] data, output [7:0] status, inout [3:0] pins);")
external = {}
for name,port in design['ports'].items():
    for i,b in enumerate(port['bits']):
        external[b] = name if len(port['bits'])==1 else f'{name}[{i}]'
nets = {b for c in design['cells'].values() for v in c['connections'].values() for b in v}
for b in sorted(nets - external.keys()):
    print(f'wire n{b};')

def net(pin):
    bit, = ports[pin]
    return external.get(bit, f'n{bit}')

def inp(pin, out='', default="1'b1"):
    if not ports.get(pin):
        return default
    delay = routes.get((name,pin),0) + arcs[name].get((pin,out),0)
    if not delay:
        return net(pin)
    key = (pin,delay)
    if key not in delayed:
        wire = f'd{idx}_{pin}_{delay}'
        print(f'wire #{delay} {wire} = {net(pin)};')
        delayed[key] = wire
    return delayed[key]

def vector(keys,out=''):
    return '{'+','.join(inp(k,out) for k in keys)+'}'

def drive(pin, expr):
    print(f'assign {net(pin)} = {expr};')

def lut(out,keys='DCBA'):
    return f'l{idx}[{vector(keys,out)}]'

registers = []
for idx,(name,cell) in enumerate(design['cells'].items()):
    ports = cell['connections']
    typ = cell['type']
    par = cell['parameters']
    delayed = {}
    if typ=='TRELLIS_IO':
        direction=par['DIR']
        if direction!='OUTPUT':
            drive('O',net('B'))
        if direction!='INPUT':
            disable=inp('T',default="1'b0")
            drive('B',f"{disable} ? 1'bz : {inp('I')}")
    elif typ=='DCCA':
        drive('CLKO',inp('CLKI','CLKO'))
    elif typ=='TRELLIS_RAMW':
        for src,dst in arcs[name]:
            drive(dst,inp(src,dst))
    elif typ=='MULT18X18D':
        assert par['A0MUX'].strip()==par['A1MUX'].strip()=='1'
        assert all(par[f'A{i}MUX'].strip()=='0' and par[f'B{i}MUX'].strip()=='0' for i in range(2,18))
        assert len(set(arcs[name].values()))==1
        print('assign {'+','.join(net(f'P{i}') for i in reversed(range(36)))+'} = 36\'d3 * '+vector(['B1','B0'],'P0')+';')
    elif typ=='TRELLIS_FF':
        q=f'q{idx}'
        registers.append((q,name))
        init=int(par['REGSET']=='SET')
        rst=inp('LSR',default="1'b0")
        ce=inp('CE')
        d=inp('DI' if ports.get('DI') else 'M')
        clock=inp('CLK')
        edge=f' or posedge {rst}' if ports.get('LSR') else ''
        print(f'reg {q}={init}; always @(posedge {clock}{edge}) if ({rst}) {q} <= {init}; else if ({ce}) {q} <= {d};')
        print(f"assign #{arcs[name]['CLK','Q']} {net('Q')} = {q};")
    elif typ=='TRELLIS_COMB':
        mode=par.get('MODE','LOGIC')
        if mode=='RAMW_BLOCK':
            continue
        if mode=='DPRAM':
            assert int(par['INITVAL'],2)==0
            addr=vector(['WAD3','WAD2','WAD1','WAD0'])
            print(f"reg [15:0] l{idx}=0; always @(posedge {inp('WCK')}) if ({inp('WRE')}) l{idx}[{addr}] <= {inp('WD')};")
            drive('F',lut('F','ACBD'))
            continue
        print(f"localparam [15:0] l{idx}=16'b{par['INITVAL']};")
        if mode=='CCU2':
            inject=par['CCU2_INJECT1']=='YES'
            if ports.get('F'):
                drive('F',lut('F') if inject else lut('F')+' ^ '+inp('FCI','F'))
            if ports.get('FCO'):
                alt="1'b0" if inject else lut('FCO','BA')
                drive('FCO',f"{lut('FCO')} ? {inp('FCI','FCO')} : {alt}")
        else:
            assert mode=='LOGIC'
            if ports.get('F'):
                drive('F',lut('F'))
            if ports.get('OFX'):
                a,b=(inp('FXB','OFX'),inp('FXA','OFX')) if ports.get('FXA') else (inp('F1','OFX'),lut('OFX'))
                drive('OFX',f"{inp('M','OFX')} ? {a} : {b}")
    else:
        raise ValueError(typ)
# Optional per-edge register traces for locating internal divergence.
(base/'registers.txt').write_text(''.join(n+'\n' for _,n in registers))
print("integer fd; reg [8191:0] path;")
print('initial if ($value$plusargs("trace=%s", path)) fd=$fopen(path,"w");')
print('always @(posedge clk) if (fd) $fdisplay(fd,"%b",{'+','.join(q for q,_ in registers)+'});')
print('endmodule')
