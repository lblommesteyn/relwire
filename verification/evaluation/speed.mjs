// SPDX-License-Identifier: Apache-2.0
// node verification/evaluation/speed.mjs chip.wasm images.json
// The shortest bit time at which every core on the chip still gets every bit of
// 200 random messages, with no fault reported, there and at every slower setting tried.
// Cores that fall behind together still agree with each other, so UART is also read by
// an ideal receiver that only knows the nominal bit time, and Manchester by one that
// finds each mid-bit edge from the last, as real ones do. Rates come from the wire.
import {readFileSync} from 'node:fs';
import {field, loadChip, runChip} from '../../web/chip.mjs';
const chip = await loadChip(readFileSync(process.argv[2])), images = JSON.parse(readFileSync(process.argv[3]));
let seed = 1;
const bit = () => (seed = Math.imul(seed, 48271) >>> 0 || 1, seed >>> 16 & 1);
function ideal(name, v, r, data) {
  let t0 = 1;
  while (t0 < r.ticks && !(r.level[4 * t0] === 0 && r.level[4 * t0 - 4] === 1)) t0++;
  const at = t => r.level[4 * Math.floor(t)];
  if (name === 'uart') return [...`0${data}1`].every((b, i) => at(t0 + (i + 0.5) * v) === +b) ? v : 0;
  const next = (from, to) => { for (let t = Math.ceil(from); t < to; t++) if (at(t) !== at(t - 1)) return t; return 0; };
  const first = next(t0 + 1, t0 + 2 * v);
  let mid = first;
  for (const b of data) if (!(mid = next(mid + 1.5 * v, mid + 2.5 * v + 2)) || at(mid) !== +b) return 0;
  return (mid - first) / data.length;
}
for (const name of [...new Set(images.map(p => p.program))]) {
  let best = null;
  for (const p of images.filter(p => p.program === name).reverse()) {
    if (p.refused) { console.log(`${name} ${p.value}: refused: ${p.refused.split('\n')[0]}`); break; }
    const roles = Object.keys(p.roles), fields = Object.keys(p.owners).filter(f => !(f in p.lits));
    let good = 0, ticks = 0;
    for (let k = 0; k < 200; k++) {
      const v = Object.fromEntries(fields.map(f => [f, Array.from({length: p.layout[f][1]}, bit).join('')]));
      const cores = [0, 1, 2, 3].map(c => ({roles: roles[c] ? [roles[c]] : [],
        inputs: Object.fromEntries(fields.filter(f => p.owners[f] === roles[c]).map(f => [f, v[f]]))}));
      const r = runChip(chip, p, cores, {ticks: 8000});
      const fine = r.halted.every(h => h >= 0) && !r.events.some(e => e[2] >= 3) && cores.every((_, c) => fields.every(f => field(p, r, c, f) === v[f]));
      const seen = name === 'spi' || ideal(name, p.value, r, v.data);
      good += fine && !!seen;
      if (name === 'spi') {
        const up = [];
        for (let t = 1; t < r.ticks; t++) if (r.level[4 * t + 1] === 1 && r.level[4 * t - 3] === 0) up.push(t);
        ticks = Math.max(ticks, (up.at(-1) - up[0]) / (up.length - 1));
      } else ticks = Math.max(ticks, +seen);
    }
    if (good < 200) { console.log(`${name} ${p.value}: ${good} of 200`); break; }
    best = ticks;
  }
  console.log(`${name}: ${best?.toFixed(1)} ticks per bit, ${(1e6 / (best * 220)).toFixed(0)} kbit/s at 50 MHz`);
}
