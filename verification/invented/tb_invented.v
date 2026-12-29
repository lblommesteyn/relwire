// SPDX-License-Identifier: Apache-2.0
// The chip at its pins, against one independent device and one passive witness.
// Both run step lists written by device.py. Time is in ns at a 50 MHz clock.
`timescale 1ns / 1ps
module seq #(parameter DRIVES = 1) (input go, input [3:0] line, output reg [3:0] oe, output reg [3:0] val, output reg done);
  integer op[0:4095], a[0:4095], b[0:4095], n = 0, pc, fd, r, len = 0;
  reg [2047:0] bits = 0;
  reg [8191:0] path;
  realtime t0;
  reg hit;
  task load(input [8191:0] p);
    begin
      fd = $fopen(p, "r");
      while (!$feof(fd)) begin r = $fscanf(fd, "%d %d %d\n", op[n], a[n], b[n]); n = n + 1; end
      $fclose(fd);
    end
  endtask
  task until_edge(input integer w, input lv);
    if (lv) @(posedge line[w]); else @(negedge line[w]);
  endtask
  initial begin
    oe = 0; val = 0; done = 0;
    @(posedge go); t0 = $realtime;
    for (pc = 0; pc < n && op[pc] != 0; pc = pc + 1)
      case (op[pc])
        1: if (DRIVES) begin val[a[pc]] = b[pc]; oe[a[pc]] = 1; end
        2: oe[a[pc]] = 0;
        3: if (t0 + a[pc] > $realtime) #(t0 + a[pc] - $realtime);
        4: begin until_edge(a[pc], b[pc]); t0 = $realtime; end
        5: t0 = $realtime;
        6: begin bits[len] = line[a[pc]]; len = len + 1; end
        7: begin
          hit = 0;
          fork : race
            begin until_edge(0, b[pc]); hit = 1; disable race; end
            begin #(t0 + a[pc] - $realtime); disable race; end
          join
          bits[len] = !hit; len = len + 1;
          if (!hit) until_edge(0, b[pc]);
          t0 = $realtime;
        end
      endcase
    oe = 0; done = 1;
  end
endmodule

module tb;
  reg clk = 0; always #10 clk = ~clk;
  reg rst_n = 0, stb = 0, go = 0;
  reg [7:0] ui = 0, stream[0:4095];
  wire [7:0] uo, out, oe;
  reg [3:0] idle, line;
  wire [3:0] poe, pval, woe, wval;
  wire pdone, wdone;
  integer clash = 0, w, i, c, nbytes, limit;
  reg [8191:0] dir; integer r_ok;
  wire [3:0] halted = {dut.halted[3], dut.halted[2], dut.halted[1], dut.halted[0]};
  always @* for (w = 0; w < 4; w = w + 1)
    line[w] = oe[w] ? (poe[w] && pval[w] == 0 ? 1'b0 : out[w]) : poe[w] ? pval[w] : idle[w];
  // two drivers pushing opposite ways, looked at once per clock
  always @(negedge clk) for (c = 0; c < 4; c = c + 1) if (oe[c] && poe[c] && out[c] != pval[c]) clash = clash + 1;
  tt_um_relwire dut (.ui_in(ui), .uo_out(uo), .uio_in({stb, 1'b0, 2'b0, line}), .uio_out(out), .uio_oe(oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));
  seq #(1) peer (go, line, poe, pval, pdone);
  seq #(0) witness (go, line, woe, wval, wdone);
  reg [511:0] ev = 0; integer nev = 0;
  always @(posedge clk) begin #0.1; if (go) for (i = 0; i < 4; i = i + 1)
    if (dut.ev_valid[i] && dut.ev_code[i] >= 3 && dut.ev_code[i] <= 7) begin nev = nev + 1; ev[8*(nev & 63)+:8] = {i[3:0], 1'b0, dut.ev_code[i]}; end
  end
  integer j;
  initial begin
    r_args;
    peer.load({dir, "/peer.txt"}); witness.load({dir, "/witness.txt"});
    $readmemh({dir, "/load.hex"}, stream, 0, nbytes - 1);
    repeat (4) @(posedge clk); rst_n = 1; repeat (4) @(posedge clk);
    for (j = 0; j < nbytes; j = j + 1) begin
      ui = stream[j]; repeat (2) @(posedge clk); stb = 1; repeat (3) @(posedge clk); stb = 0; repeat (3) @(posedge clk);
    end
    go = 1;
    fork : run
      begin wait (pdone && wdone && (&halted)); #2000; disable run; end
      begin #(limit * 1.0); disable run; end
    join
    $display("RESULT halted=%b peer=%0d witness=%0d clash=%0d events=%0d last=%h ns=%0.0f", halted, pdone, wdone, clash, nev, ev[63:0], $realtime);
    for (j = 0; j < 4; j = j + 1) $display("MEM %0d %h", j, dut.dmem[j]);
    $write("PEER "); for (j = 0; j < peer.len; j = j + 1) $write("%b", peer.bits[j]); $write("\n");
    $write("WITNESS "); for (j = 0; j < witness.len; j = j + 1) $write("%b", witness.bits[j]); $write("\n");
    $finish;
  end
  task r_args; begin
    r_ok = $value$plusargs("dir=%s", dir); r_ok = $value$plusargs("bytes=%d", nbytes);
    r_ok = $value$plusargs("idle=%b", idle); r_ok = $value$plusargs("limit=%d", limit);
  end endtask
endmodule
