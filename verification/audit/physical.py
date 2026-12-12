"""Audit archived signoff evidence. Run in the source root with ZIP directory."""
import collections, hashlib, json, re, sys, zipfile
from pathlib import Path

root=Path(sys.argv[1])
for line in Path("verification/evidence/signoff.sha256").read_text().splitlines():
    digest,name=line.split()
    with (root/name).open('rb') as f:
        assert hashlib.file_digest(f,"sha256").hexdigest()==digest
    print(name,digest)
with zipfile.ZipFile(root/'tt_submission.zip') as z:
    rev=json.loads(z.read('tt_submission/commit_id.json'))
    assert rev['commit']=='b8bb4526eef351071c095b69c10cd730b22d5c89'
    print(rev)
    net=hashlib.sha256(z.read('tt_submission/tt_um_relwire.v')).hexdigest()
    print('netlist',net)
    assert net=='a34f5a9ead6f2d1a4aeec63f5fed7c5a4b5fc8d544aa78e6ac1ed581820c7f28'
with zipfile.ZipFile(root/'GDS_logs.zip') as z:
    warnings=collections.Counter()
    corners=[]
    for f in z.namelist():
        if '/55-openroad-stapostpnr/' in f and f.endswith('/checks.rpt'):
            s=z.read(f).decode()
            rows=re.findall(r'^([\w./]+)\s+(\d+)\s+(\d+)\s+-\d+\s+\(VIOLATED\)',s,re.M)
            print(f.split('/')[-2],len(rows),'limit',sorted(set(x[1] for x in rows)),
                  'loads',sorted(collections.Counter(int(x[2]) for x in rows).items()))
            assert len(rows)==308 and all(x[0].startswith('clkbuf') for x in rows)
            print('leaf',sum(x[0].startswith('clkbuf_leaf') for x in rows),'worst',rows[0])
            corners.append(sorted(rows))
        if f.endswith('.log'):
            for line in z.read(f).decode(errors='replace').splitlines():
                if line.startswith('%Warning-'):
                    print(line.replace('/home/runner/work/tt-relwire/tt-relwire/src/',''))
                m=re.search(r'\[WARNING ([A-Z]+-\d+)\] (.*)',line)
                if m:
                    warnings[(m[1],m[2][:150])]+=1
    assert len(corners)==3 and corners[0]==corners[1]==corners[2]
    for code in sorted(set(k for k,_ in warnings)):
        matches=[(n,s) for (k,s),n in warnings.items() if k==code]
        print(code,sum(n for n,_ in matches),'log occurrences, example',matches[0][1])
