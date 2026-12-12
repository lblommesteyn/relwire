"""Compare compiled pin-suite images in two source trees, except bias metadata."""
import pathlib, tempfile, subprocess, runpy, sys
roots = [pathlib.Path(x).resolve() for x in sys.argv[1:]]
assert len(roots)==2
programs = ["examples/"+name+".rw" for name in ("uart","spi","i2c")]
programs += ["verification/programs/"+name+".rw" for name in (
    "poll_reply","spi1","spi2","spi3","uart7e1","handshake")]
programs += ["verification/audit/"+name+".rw" for name in ("transient","push")]
with tempfile.TemporaryDirectory() as tmp:
    out=pathlib.Path(tmp)/"image.py"
    def image(root,name,tick):
        source=root/name
        if name=="baud":
            source=pathlib.Path(tmp)/"baud.rw"
            text=(root/"examples/uart.rw").read_text()
            assert "const bit  = 100" in text
            source.write_text(text.replace("const bit  = 100","const bit  = "+("474" if tick==220 else "236")))
        subprocess.run(["dune","exec","relwirec","--",source,"--tick-ns",str(tick),"--emit-image",out],
                       cwd=root,check=True,stdout=subprocess.DEVNULL)
        return {k:v for k,v in runpy.run_path(str(out)).items() if k.isupper() and k!="BIASES"}
    for name,tick in [(n,20) for n in programs]+[(n,t) for t in (220,440) for n in ("baud","examples/i2c_ns.rw")]:
        a,b=[image(root,name,tick) for root in roots]
        assert a==b and "WORDS" in a
        print(name,tick,len(a["WORDS"]),"words and loader metadata agree excluding BIASES")
