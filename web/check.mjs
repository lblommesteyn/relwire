// SPDX-License-Identifier: Apache-2.0
// node web/check.mjs chip.wasm programs.json reference.json
// The chip in the page against the same RTL in Icarus: loader bytes, every wire
// on every tick, who drives it, every event, and all data memory.
import {readFileSync} from 'node:fs';
import {loadChip, loadStream, runChip} from './chip.mjs';
const [wasm, programs, runs] = process.argv.slice(2).map((f, i) => i ? JSON.parse(readFileSync(f)) : readFileSync(f));
const chip = await loadChip(wasm);
let bad = 0, faults = 0, shorted = 0, ticks = 0;
for (const [k, r] of runs.entries()) {
  const p = programs[r.program], n = p.wires.length, [wire, from] = r.pull;
  const got = runChip(chip, p, r.cores, {ticks: r.ticks, tail: -1, short: wire < 0 ? null : {wire, from, to: 1e9}});
  const row = (a, t) => [...a.subarray(4 * t, 4 * t + n)];
  const hex = c => [...got.data.subarray(c * 8, c * 8 + 8)].reverse().map(b => b.toString(16).padStart(2, '0')).join('');
  const same = {
    loader: `${loadStream(p, r.cores)}` === `${r.stream}`,
    ticks: got.ticks === r.trace.length,
    wires: r.trace.every((x, t) => row(got.level, t).map(v => '01x'[v]).join('') === x),
    drivers: r.drive.every((x, t) => row(got.driver, t).map(v => v.toString(16)).join('') === x),
    events: JSON.stringify(got.events) === JSON.stringify(r.events),
    memory: r.memory.every((x, c) => hex(c) === x),
    halted: got.halted.map(h => h >= 0 ? 1 : 0).join('') === r.halted,
  };
  const wrong = Object.keys(same).filter(x => !same[x]);
  if (wrong.length) bad++, console.log(`run ${k} (${r.program}): ${wrong.join(', ')} differ`);
  faults += r.events.some(e => e[2] >= 3);
  shorted += wire >= 0;
  ticks += r.ticks;
}
// a check that never sees a kind of event says nothing about it
const NAMES = {1: 'match', 2: 'wire held', 3: 'lost arbitration', 4: 'missed deadline', 5: 'early edge', 6: 'clash', 7: 'mismatch'};
const missing = Object.keys(NAMES).filter(k => !runs.some(r => r.events.some(e => e[2] === +k)));
if (missing.length) bad++, console.log('never happened: ' + missing.map(k => NAMES[k]).join(', '));
console.log(`${runs.length} runs, ${ticks} ticks, ${shorted} with a shorted wire, ${faults} with a fault reported: ${bad} differ`);
process.exit(bad ? 1 : 0);
