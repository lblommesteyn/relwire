# RelWire competition status

## Frozen revisions
Source 0d56622002c39fc98340c1bf284b31394532d250 and tapeout b8bb4526eef351071c095b69c10cd730b22d5c89 have local tags competition/baseline-dec11 in their respective repositories. Experimental branch competition/verification-dec11. The 8×4 tapeout manifest and source agree on the core bytes (SHA256 a174a8d63fc47e31501ddcf1093d63639f7f7b6f6db4e37b61aaff7003239221). The GitHub repository description still says 6×4.

## Reproduction
Ubuntu 24.04 WSL on lukespc. Run dune build and RELWIRE_HW_DIR=/absolute/path/to/cases dune test --force. The CI host image diff and loader stream comparison passed. See verification/evidence/baseline.log for 46 randomized RTL cases, 800 projection simulations and 7666 timing pairs in bounds.

The tapeout CI recorded successful GDS, precheck, gl_test and gl_pins jobs at [run 43632048010](https://github.com/lblommesteyn/tt-relwire/actions/runs/43632048010). Physical flow results here are historical.

## Priorities
1. Mechanize the wire and role semantics, validate against OCaml, then extend to instruction execution and timing.
2. Exercise the external pins against independent serial peers, nonideal timing and mutations.
3. Freeze compiler and RTL for generality experiments and compare equivalent PIO roles.
4. Build FPGA and waveform demonstrations, prior-art and reproducibility reports.

No physical board has been identified for this checkout. FPGA timing, device interoperability and silicon behavior remain unmeasured. AI assistance includes the baseline setup, execution and evidence notes.
