#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""python3 trace.py tt_um_relwire.def stdcell.lef > layout.js

Which job does each cell of the finished layout do? Flip-flops keep their register's
name, so theirs is exact. Gates have lost theirs: each goes to the registers it is wired
to most closely (the names spread along the nets until they settle)."""
import base64,json,re,struct,sys
import numpy as np
DEF,LEF=sys.argv[1:3]
size={m[1]:(float(m[2]),float(m[3])) for m in re.finditer(r'^MACRO (\S+).*?SIZE\s+([\d.]+) BY ([\d.]+)',open(LEF).read(),re.M|re.S)}
s=open(DEF).read()
comp=s[s.index("\nCOMPONENTS"):s.index("\nEND COMPONENTS")]; body=s[s.index("\nNETS"):s.index("\nEND NETS")]
J=["data","place","timer","check","decide"]           # per core: job + 5*core
SH=["memory","table","loader","wires","clock","other"] # 20..25
G=[f"{c}{j}" for c in range(4) for j in J]+SH; ix={g:i for i,g in enumerate(G)}
def job(nm):
    nm=nm.replace("\\","")
    m=re.match(r'core\[(\d)\]\.u\.(\w+)',nm)
    if m:
        c,f=m[1],m[2]
        # shared registers keep core 0's name for them after flattening
        if f in("tick","now","prev","cprev","rst_n"): return "wires" if f!="rst_n" else "loader"
        if f=="kp": return "table"
        if f in("ld_byte","ld_data"): return "loader"
        if f=="res": return "wires"
        j={"dmem":"data","instr":"place","pc":"place","lstart":"place","lend":"place","lcount":"place","idx":"place","lactive":"place","d":"timer","el":"timer","t0":"timer","crc":"check"}.get(f,"decide")
        return c+j
    b=re.match(r'\w+',nm)[0]
    if b in("prog_mem","dout","sram_waddr","sram_wdata","sram_we","fetch_core"): return "memory"
    if b=="kt": return "table"
    if b in("cmd","cnt","a0","a1","a2","a3","stb_s","frm_s","ld_we","ld_core","run","rb_mode","rb_core","rb_byte","rst_sync"): return "loader"
    if b in("cnow","pin_cf","pins_in","sync_r","slot","last_code","last_core","pin_oe","pin_out"): return "wires"
    return None
idx={};cells=[];typ=[]
for m in re.finditer(r'- (\S+) (\S+)[^;]*?(?:PLACED|FIXED) \( (\d+) (\d+) \)',comp):
    t=m[2].replace("sg13cmos5l_","")
    if re.match(r'fill|decap|antenna',t): continue
    idx[m[1]]=len(cells); cells.append((int(m[3])/1000,int(m[4])/1000,*size[m[2]])); typ.append(t)
n=len(cells); ff=np.array([t.startswith("dfr") for t in typ])
lab=np.full(n,-1); nets=[]
for blk in re.split(r'\n\s*- ',body)[1:]:
    head=blk.split('+',1)[0]; nm=head.split()[0]
    pins=[(idx[a],b) for a,b in re.findall(r'\( (\S+) (\S+) \)',head) if a in idx]
    ck="clk" in nm.lower()
    if not ck and 1<len(pins)<=24: nets.append(np.array([p for p,_ in pins]))
    for p,b in pins:
        if ff[p] and b in("Q","Q_N"):
            j=job(nm)
            if j is None:
                if nm.startswith("net"): j="wires"   # the eight flops that drive the output pins
            if j: lab[p]=ix[j]
fix=lab>=0; P=np.zeros((n,len(G))); P[fix,lab[fix]]=1; keep=P.copy()
allp=np.concatenate(nets); nid=np.repeat(np.arange(len(nets)),[len(p) for p in nets]); sz=np.array([len(p) for p in nets])
for it in range(60):
    A=np.zeros((len(nets),len(G))); np.add.at(A,nid,P[allp])
    V=np.zeros_like(P); np.add.at(V,allp,(A[nid]-P[allp])/sz[nid][:,None])
    P=V/np.maximum(V.sum(1,keepdims=True),1e-9); P[fix]=keep[fix]
conf=P.max(1); lab=np.where(P.sum(1)>0,P.argmax(1),ix["other"])
names={v:k for k,v in idx.items()}
for i in range(n):
    if names[i].startswith(("clkbuf","clkload")): lab[i]=ix["clock"]
C=np.array(cells); area=C[:,2]*C[:,3]

out={}
for g,i in ix.items():
    m=lab==i; f=m&ff
    out[g]=dict(cells=int(m.sum()),flops=int(f.sum()),area=round(float(area[m].sum()/area.sum()*100),2),conf=round(float(conf[m&~ff].mean()) if (m&~ff).any() else 1,2),cx=float(np.median(C[m,0])) if m.any() else 0,cy=float(np.median(C[m,1])) if m.any() else 0)
b=b"".join(struct.pack("<HHBB",round(x*20),round(y*20),min(255,round(w*4)),int(l)|(128 if f else 0)) for (x,y,w,h),l,f in zip(cells,lab,ff))
print("// SPDX-License-Identifier: Apache-2.0. Made by trace.py from the finished layout.\nconst LAYOUT="+json.dumps(dict(groups=G,stats=out,n=n,data=base64.b64encode(b).decode()),separators=(",",":")))
