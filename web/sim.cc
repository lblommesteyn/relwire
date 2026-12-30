// SPDX-License-Identifier: Apache-2.0
// The smallest harness that drives the chip's RTL, built with Verilator and
// compiled to WebAssembly. It loads a program through the pins and records the
// bus, as hw/tb_top.v does in Icarus. web/check.mjs compares the two.
#include "Vdemo.h"
#include "verilated.h"
#include <cstdint>
#include <cstring>

namespace {
constexpr int MAXT = 40000, MAXE = 4096, CAPTURE = 4;
uint8_t in[16384], level[MAXT * 4], driver[MAXT * 4], pc[MAXT * 4], mem[4 * 8];
int32_t events[MAXE * 4], halt[4];
int nevents;
}
double sc_time_stamp() { return 0; }
extern "C" int __cxa_thread_atexit(void (*)(void *), void *, void *) { return 0; }  // one thread, never exits

#define X(name) __attribute__((export_name(#name)))
extern "C" {
X(input) uint8_t *input_ptr() { return in; }
X(level) uint8_t *level_ptr() { return level; }
X(driver) uint8_t *driver_ptr() { return driver; }
X(pc) uint8_t *pc_ptr() { return pc; }
X(data) uint8_t *mem_ptr() { return mem; }
X(events) int32_t *events_ptr() { return events; }
X(halted) int32_t *halt_ptr() { return halt; }
X(event_count) int event_count() { return nevents; }

// idle: the level of each undriven wire. floating: wires with no pull.
// Something outside holds pull_wire low for ticks [from, to).
// Stops at [ticks], or [tail] ticks after the last core halts (tail < 0: never
// early). Returns how many ticks were recorded.
X(run) int run(int nbytes, int idle, int floating, int ticks, int tail, int pull_wire, int from, int to) {
  Vdemo *top = new Vdemo;
  nevents = 0;
  memset(level, 0, sizeof level);
  memset(driver, 0, sizeof driver);
  memset(pc, 0, sizeof pc);
  for (int &h : halt) h = -1;
  if (ticks > MAXT) ticks = MAXT;
  int full = 0, stb = 0, data = 0, rst = 0, end = ticks;
  uint32_t last = 0, drv = 0;
  auto pins = [&] {
    uint32_t p = ((top->oe & top->out) | (~top->oe & idle)) & 15;
    if (pull_wire >= 0 && full >= from && full < to) p &= ~(1u << pull_wire);
    return p;
  };
  auto clock = [&] {
    if (top->slot == 0) drv = top->drivers;
    top->rst_n = rst;
    top->ui = data;
    top->uio_in = stb << 7 | pins();
    top->clk = 0;
    top->eval();
    top->clk = 1;
    top->eval();
    if (top->tick != last) full++, last = top->tick;
    if (!rst || !top->run) return;
    if (top->slot == CAPTURE && full < ticks)
      for (int w = 0; w < 4; w++) {
        bool lost = top->clash >> w & 1, open = !(top->oe >> w & 1) && (floating >> w & 1);
        level[full * 4 + w] = lost || open ? 2 : top->now >> w & 1;
        driver[full * 4 + w] = drv >> (4 * w) & 15;
        pc[full * 4 + w] = top->pc >> (8 * w);  // here w counts cores
      }
    int t = top->slot == 0 ? full - 1 : full;
    for (int c = 0; c < 4; c++) {
      if ((top->ev >> c & 1) && nevents < MAXE) {
        int32_t *e = events + 4 * nevents++;
        e[0] = c, e[1] = t, e[2] = top->ev_code >> (3 * c) & 7, e[3] = top->ev_addr >> (7 * c) & 127;
      }
      if (halt[c] < 0 && (top->halted >> c & 1)) halt[c] = t;
    }
    if (tail >= 0 && end == ticks && top->halted == 15 && full + tail < ticks) end = full + tail;
  };
  auto wait = [&](int n) { while (n--) clock(); };
  top->clk = 0;
  top->rst_n = 0;
  top->eval();
  wait(4);
  rst = 1;
  wait(4);
  for (int i = 0; i < nbytes; i++) {
    data = in[i];
    wait(2);
    stb = 1;
    wait(3);
    stb = 0;
    wait(3);
  }
  for (long guard = long(ticks) * 11 + 1000; full < end && guard; guard--) clock();
  for (int b = 0; b < 32; b++) mem[b] = top->dmem[b / 4] >> (8 * (b % 4));
  delete top;
  return full;
}
}
