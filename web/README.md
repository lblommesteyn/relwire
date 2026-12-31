# The chip in a web page

`index.html` is one file with no dependencies: open it in a browser. It runs the chip's
Verilog, compiled to WebAssembly, and loads programs through the chip's pins.

| file | what it is |
|---|---|
| `page.html` | the page; edit this one |
| `chip.mjs` | loads the chip, builds the loader's bytes, runs one message |
| `sim.cc`, `demo.v` | the harness around the RTL |
| `shim/` | empty thread types: WebAssembly has one thread, Verilator's runtime expects more |
| `chip/` | pictures of the chip's layout, one at rest and one per lit core, rendered from its placed cells and wires |
| `chip.html` | the finished layout in 3D, coloured by what each cell does |
| `chip/layout.js`, `chip/trace.py` | where the cells are and what they do, and the script that works it out |
| `images.py` | compiles the programs and records reference runs in Icarus |
| `check.mjs` | compares the page's chip with those runs |
| `build.sh` | does all of it |

`check.mjs` compares the loader's bytes, every wire on every tick, who drives it, every
event and all data memory. The 192 runs use random values and roles, and half have a wire
shorted to ground. They all agree. A bug planted in the chip (deadlines ignored) makes 3 of
them differ, and the check fails if any kind of fault never comes up.

To rebuild: `web/build.sh`. It needs dune, Icarus, Verilator 5, Zig 0.17, Node and Python 3.9.
