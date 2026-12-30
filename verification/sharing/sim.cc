// SPDX-License-Identifier: Apache-2.0
// Up to 5 chips on the same wires, each with its own program, next to the
// independent device and the passive witness of ../invented. The chip is the
// RTL, turned into C++ by Verilator. Same clocking, loader timing
// and step lists as ../invented/tb_invented.v; time is in ns at 50 MHz.
//   sim DIR CHIPS BYTES IDLE LIMIT
#include "Vchip.h"
#include <array>
#include <memory>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>
typedef double T;
static int line_, idle_;
static T now_ = 0;

struct Seq {
  bool drives, done = false, waiting = false;
  int oe = 0, val = 0;
  size_t pc = 0;
  T t0 = 0;
  std::vector<std::array<int, 3>> ops;
  std::string bits;
  Seq(bool d, std::string path) : drives(d) {
    FILE *f = fopen(path.c_str(), "r");
    int a, b, c;
    while (fscanf(f, "%d %d %d", &a, &b, &c) == 3) ops.push_back({a, b, c});
    fclose(f);
  }
  // when this sequencer next acts on its own
  T next() {
    if (done) return 1e18;
    int o = ops[pc][0];
    if (o == 4 || (o == 7 && waiting)) return 1e18;
    if (o == 3 || o == 7) return std::max(now_, t0 + ops[pc][1]);
    return now_;
  }
  void run() {               // everything due at now_
    while (!done) {
      auto &o = ops[pc];
      int w = o[1];
      switch (o[0]) {
        case 0: oe = 0; done = true; return;
        case 1: if (drives) { val = (val & ~(1 << w)) | o[2] << w; oe |= 1 << w; } break;
        case 2: oe &= ~(1 << w); break;
        case 3: if (t0 + w > now_) return; break;
        case 4: return;
        case 5: t0 = now_; break;
        case 6: pc++; bits += char('0' + (line_ >> w & 1)); return;
        case 7:
          if (waiting || t0 + w > now_) return;
          bits += '1'; waiting = true; return;       // too late: the edge is still to come
      }
      pc++;
      if (o[0] == 1 || o[0] == 2) return;            // let the wires settle first
    }
  }
  void change(int was) {
    if (done) return;
    auto &o = ops[pc];
    int w = o[0] == 4 ? o[1] : o[0] == 7 ? 0 : -1;
    if (w < 0 || !((was ^ line_) >> w & 1) || (line_ >> w & 1) != o[2]) return;
    if (o[0] == 7 && !waiting) bits += '0';
    waiting = false; t0 = now_; pc++;
  }
};

int main(int argc, char **argv) {
  std::string dir = argv[1];
  int n = atoi(argv[2]), nbytes = atoi(argv[3]);
  idle_ = strtol(argv[4], 0, 2);
  T limit = atof(argv[5]);
  std::vector<uint8_t> stream;
  { FILE *f = fopen((dir + "/load.hex").c_str(), "r"); unsigned b; while (fscanf(f, "%x", &b) == 1) stream.push_back(b); fclose(f); }
  if ((int)stream.size() != n * nbytes) return 2;
  Seq peer(true, dir + "/peer.txt"), witness(false, dir + "/witness.txt");
  Seq *seqs[2] = {&peer, &witness};
  std::vector<std::unique_ptr<Vchip>> chip;
  for (int i = 0; i < n; i++) chip.emplace_back(new Vchip);
  long clash = 0, events = 0;
  line_ = idle_;
  bool stb = false, both = false;
  auto resolve = [&] {
    int hi = peer.oe & peer.val, lo = peer.oe & ~peer.val;
    for (auto &c : chip) {
      int oe = c->oe, out = c->out;
      hi |= oe & out; lo |= oe & ~out;
    }
    both = hi & lo & 15;
    int was = line_;
    line_ = ~lo & (hi | idle_) & 15;
    if (was != line_) for (auto s : seqs) s->change(was);
  };
  auto cycle = [&](bool go) {
    for (auto &c : chip) { c->uio_in = stb << 7 | line_; c->clk = 1; c->eval(); }
    if (go) for (auto &c : chip) events += __builtin_popcount(c->fault);
    for (auto &c : chip) { c->clk = 0; c->eval(); }
  };
  auto send = [&](int j, const std::vector<uint8_t> *cmd) {
    for (int c = 0; c < n; c++) chip[c]->ui = cmd ? (*cmd)[j] : stream[c * nbytes + j];
    cycle(false); cycle(false); stb = true; cycle(false); cycle(false); cycle(false); stb = false; cycle(false); cycle(false); cycle(false);
  };
  for (auto &c : chip) { c->clk = 0; c->rst_n = 1; c->eval(); c->rst_n = 0; c->eval(); }
  for (int i = 0; i < 4; i++) cycle(false);
  for (auto &c : chip) c->rst_n = 1;
  for (int i = 0; i < 4; i++) cycle(false);
  for (int j = 0; j < nbytes; j++) send(j, nullptr);
  auto halted = [&] { for (auto &c : chip) if (!(c->uo & 0x40)) return false; return true; };
  now_ = 0; peer.t0 = witness.t0 = 0;
  T clk = 20, end = -1;
  while (now_ < limit) {
    T t = std::min(clk, std::min(peer.next(), witness.next()));
    now_ = t;
    if (t < clk) {
      for (auto s : seqs) if (s->next() <= now_) { s->run(); resolve(); }
      continue;
    }
    if (both) clash++;
    cycle(true); resolve();
    clk += 20;
    if (end < 0 && peer.done && witness.done && halted()) end = now_ + 2000;
    if (end > 0 && now_ >= end) break;
  }
  printf("RESULT halted=%d clash=%ld events=%ld\n", end > 0, clash, events);
  std::vector<uint64_t> mem(n);
  for (int b = 0; b < 8; b++) {                       // read core 0 back through the pins
    std::vector<uint8_t> cmd = {8, 0, (uint8_t)b};
    for (int j = 0; j < 3; j++) send(j, &cmd);
    cycle(false); cycle(false);
    for (int c = 0; c < n; c++) mem[c] |= (uint64_t)chip[c]->uo << 8 * b;
  }
  for (int c = 0; c < n; c++) printf("MEM %d %016lx\n", c, mem[c]);
  printf("PEER %s\nWITNESS %s\n", peer.bits.c_str(), witness.bits.c_str());
}
