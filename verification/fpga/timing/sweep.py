"""Run identical loader, execution and readback vectors at each clock period."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import subprocess

parser=argparse.ArgumentParser()
parser.add_argument('sim',type=Path)
parser.add_argument('cases',type=Path)
parser.add_argument('programs',help='comma-separated case names')
parser.add_argument('mhz',type=float,nargs='+')
parser.add_argument('--jobs',type=int,default=6)
args=parser.parse_args()
vectors={}
for line in (args.cases/'cases.txt').read_text().splitlines():
    name,size,cycles=line.split()
    vectors[name]=(size,cycles)

def run(pair):
    name,mhz=pair
    size,cycles=vectors[name]
    half=round(500000/mhz)
    out=subprocess.check_output(['vvp',args.sim,f'+dir={args.cases}/cases/{name}',
                                 f'+bytes={size}',f'+cycles={cycles}',f'+half={half}'],
                                text=True,stderr=subprocess.STDOUT,timeout=600)
    result,=[s for s in out.splitlines() if s.startswith(('FAIL ','PASS '))]
    print(f'{name},{mhz:.3f},{2*half},{500000/half:.6f},{result}',flush=True)

print('case,requested_MHz,period_ps,actual_MHz,result',flush=True)
with ThreadPoolExecutor(args.jobs) as pool:
    list(pool.map(run,[(name,f) for f in args.mhz for name in args.programs.split(',')]))
