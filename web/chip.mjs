// SPDX-License-Identifier: Apache-2.0
// Loads the chip (web/sim.cc) and runs one message through it.
export async function loadChip(bytes) {
  const mod = await WebAssembly.compile(bytes);
  // the simulator asks the system for nothing it needs here: every call says "ok"
  const imports = {};
  for (const i of WebAssembly.Module.imports(mod)) (imports[i.module] ??= {})[i.name] = () => 0;
  const e = (await WebAssembly.instantiate(mod, imports)).exports;
  e._initialize?.();
  return e;
}

export const roleMask = (p, roles) => roles.reduce((m, r) => m | 1 << p.roles[r], 0);

// The byte stream the chip's loader takes, as host/relwire_tt.py builds it.
export function loadStream(p, cores) {
  const out = [];
  p.words.forEach((w, a) => out.push(1, a, w >>> 24, w >>> 16 & 255, w >>> 8 & 255, w & 255));
  p.consts.forEach((v, i) => out.push(2, i, v >> 8, v & 255));
  for (let c = 0; c < 4; c++) {
    const core = cores[c] ?? {roles: [], inputs: {}}, d = new Uint8Array(8);
    const set = i => { d[i >> 3] |= 1 << (i & 7); };
    for (const [f, [base]] of Object.entries(p.layout))
      if (f in p.lits) p.lits[f] && set(base);
      else [...(core.inputs[f] ?? '')].forEach((b, i) => b === '1' && set(base + i));
    d.forEach((v, b) => out.push(3, c, b, v));
    out.push(4, c, roleMask(p, core.roles));
  }
  p.wires.forEach(([, mode], i) => out.push(5, i, mode));
  out.push(6);
  return out;
}

// short: {wire, from, to} holds a wire low from outside the chip.
export function runChip(e, p, cores, {ticks = 20000, tail = 25, short = null} = {}) {
  const s = loadStream(p, cores), mem = () => e.memory.buffer;
  new Uint8Array(mem(), e.input(), s.length).set(s);
  let idle = 0, floating = 0;
  for (let w = 0; w < 4; w++) {
    const b = p.biases[w] ?? null;
    if (b === 1) idle |= 1 << w;
    if (b === null) floating |= 1 << w;
  }
  const n = e.run(s.length, idle, floating, ticks, tail, short?.wire ?? -1, short?.from ?? 0, short?.to ?? 0);
  const bytes = ptr => new Uint8Array(mem(), ptr, n * 4).slice();
  const ev = new Int32Array(mem(), e.events(), e.event_count() * 4), events = [];
  for (let i = 0; i < ev.length; i += 4) events.push([...ev.subarray(i, i + 4)]);
  const data = new Uint8Array(mem(), e.data(), 32).slice();
  return {ticks: n, level: bytes(e.level()), driver: bytes(e.driver()), pc: bytes(e.pc()), events, data,
    halted: [...new Int32Array(mem(), e.halted(), 4)]};
}

export const field = (p, r, core, f) => {
  const [base, width] = p.layout[f];
  let s = '';
  for (let i = base; i < base + width; i++) s += r.data[core * 8 + (i >> 3)] >> (i & 7) & 1;
  return s;
};
