"""Render an annotated timing diagram from the selected cocotb RTL capture."""
from pathlib import Path
import html
base=Path(__file__).resolve().parents[1]/"evidence"
rows=[list(map(int,line.split())) for line in (base/"poll-trace.txt").read_text().splitlines()]
start=next(i for i,r in enumerate(rows) if r[7])
edges=[i for i in range(1,len(rows)) if rows[i-1][1]==0 and rows[i][1]==1][:13]
assert len(edges)==13 and all(not r[6] for r in rows)
assert all(not r[3] for r in rows[start:])
width,height=1100,480
x=lambda tick: 195+850*tick/rows[-1][0]
items=[f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">',
'<rect width="100%" height="100%" fill="white"/><g font-family="sans-serif" fill="#132740">']
def label(px,py,s,size=14):
    items.append(f'<text x="{px:.1f}" y="{py}" font-size="{size}">{html.escape(str(s))}</text>')
label(20,32,"Shared poll/reply image · four RTL cores",24)
label(20,56,"Package pins and internal drive enables, sampled once per logical tick. Each tick spans 11 input clocks.")
for j,(name,k) in enumerate([("Clock",1),("Resolved data",2),("Losing initiator drives",3),("Winning initiator drives",4),("Target drives",5),("Observer drives",6),("Losing role demoted",7)]):
    y=107+j*44
    label(20,y,name)
    d=[f'M{x(rows[0][0]):.1f} {y-15*rows[0][k]}']
    for prev,r in zip(rows,rows[1:]):
        if prev[k]!=r[k]: d.append(f'H{x(r[0]):.1f} V{y-15*r[k]}')
    d.append(f'H{x(rows[-1][0]):.1f}')
    items.append(f'<path d="{" ".join(d)}" fill="none" stroke="#176a74" stroke-width="2"/>')
for n,i in enumerate(edges):
    label(x(rows[i][0])-4,78,("ID" if n<4 else "Q" if n==4 else "R" if n<9 else "C"),11)
    label(x(rows[i][0])-4,133,rows[i][2],11)
t=rows[start][0]
items.append(f'<path d="M{x(t):.1f} 150 V382" stroke="#aa482c" stroke-dasharray="3 4"/>')
label(20,409,f"Tick {t}: initiator 0 has lost arbitration. Its output enables stay clear for the rest of this trace.")
label(20,437,"ID = winning ID 0011, Q = request 1, R = target reply 1100, C = CRC-4. All four cores read back the same fields.")
label(20,459,"A high drive-enable lane means at least one protocol wire is driven by that core.")
items.append('</g></svg>')
(base/"poll-wave.svg").write_text("\n".join(items))
