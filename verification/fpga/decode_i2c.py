"""Check a single two-byte external write from a time_ns,scl,sda transition CSV."""
import csv
import sys

def decode(rows):
    prev = None
    active = stopped = False
    bits, rises = [], []
    for t, scl, sda in rows:
        if scl not in (0, 1) or sda not in (0, 1):
            raise ValueError("nonbinary input")
        if prev is None:
            if (scl, sda) != (1, 1):
                raise ValueError("missing idle")
        else:
            old_t, c, d = prev
            if t <= old_t or (scl != c and sda != d):
                raise ValueError("ambiguous order")
            if scl and d != sda:
                if not sda and not active and not stopped:
                    active = True
                elif sda and active:
                    active, stopped = False, True
                else:
                    raise ValueError("unexpected START or STOP")
            elif scl and not c:
                if not active:
                    raise ValueError("clock outside transfer")
                bits.append(str(sda))
                rises.append(t)
            elif c and not scl and not active:
                raise ValueError("unexpected falling clock")
        prev = t, scl, sda
    # STOP setup raises SCL once more with SDA low.
    if not stopped or len(bits) != 19 or bits[-1] != "0":
        raise ValueError("missing STOP or wrong clock count")
    payload = "".join(bits)
    result = int(payload[:8],2), int(payload[9:17],2), payload[8]+payload[17]
    if result != (0xA6, 0x5D, "00"):
        raise ValueError(f"unexpected address, payload or ACKs {result}")
    return result, min(b-a for a,b in zip(rises[:17],rises[1:18]))

def synthetic(word):
    rows=[(0,1,1),(50,1,0)]
    for bit in word+"0":
        t,c,d=rows[-1]
        rows.extend([(t+5000,0,d),(t+5500,0,int(bit)),(t+10000,1,int(bit))])
    return rows+[(rows[-1][0]+5000,1,1)]

if __name__=="__main__":
    if sys.argv[1:] == ["--self-test"]:
        word="10100110"+"0"+"01011101"+"0"
        assert decode(synthetic(word))==((166,93,"00"),10000)
        bad=[synthetic(word)[:-1],synthetic(word[:-1])]
        for i in range(18):
            bad.append(synthetic(word[:i]+str(1-int(word[i]))+word[i+1:]))
        for rows in bad:
            try:
                decode(rows)
            except ValueError:
                continue
            raise AssertionError("missed malformed capture")
        print("Synthetic only: accepted one write and rejected 20 malformed captures")
    else:
        with open(sys.argv[1],newline="") as f:
            r=csv.reader(f)
            if next(r)!=["time_ns","scl","sda"]:
                raise ValueError("expected time_ns,scl,sda")
            print("Address byte, data, ACKs and shortest period (ns)",decode(tuple(map(int,row)) for row in r))
