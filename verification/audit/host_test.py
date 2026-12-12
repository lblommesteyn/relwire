from relwire_tt import Core, RelWireChip, load_stream
from types import SimpleNamespace

img = SimpleNamespace(WORDS=[0], CONSTS=[], WIRES=[("D",0)], LAYOUT={"x":(0,1),"stop":(1,1)}, LITS={"stop":1}, ROLES={"tx":0})
for n in range(5):
    cores=[Core([], {}) for _ in range(n)]
    stream=load_stream(img,cores)
    assert stream==load_stream(img,[Core([], {})]*4,raw=True)
    assert len(stream)-len(load_stream(img,cores,raw=True))==35*(4-n)
for key,value in dict(WORDS=[0]*129, CONSTS=[0]*9, WIRES=[("D",0)]*5, LAYOUT={"x":(63,2)}, ROLES={"tx":4}).items():
    try:
        RelWireChip(None).load(SimpleNamespace(**{**vars(img),key:value}),[])
    except ValueError:
        continue
    raise AssertionError(key)
for v in ("2","x","0?",""):
    try:
        RelWireChip(None).load(img,[Core(["tx"],{"x":v})])
    except ValueError:
        continue
    raise AssertionError(v)
print("Five listener counts, five image bounds and four malformed inputs passed before port I/O")
