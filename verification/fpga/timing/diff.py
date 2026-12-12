"""Compare two +trace files up to the first sampled register mismatch."""
import sys
from pathlib import Path

_, mapping, reference, probe, skip = sys.argv
names = Path(mapping).read_text().splitlines()
with open(reference) as a, open(probe) as b:
    count = 0
    for first, second in zip(a, b):
        assert len(first.strip()) == len(second.strip()) == len(names)
        if count < int(skip):
            count += 1
            continue
        if first != second:
            print(f'First divergence at rising edge {count} (zero based from power up)')
            for reg, expected, got in zip(names, first, second):
                if expected != got:
                    print(f'{reg} reference={expected} probe={got}')
            break
        count += 1
    else:
        print(f'Matched {count-int(skip)} common samples after skipping {skip}')
