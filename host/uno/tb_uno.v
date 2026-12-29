// SPDX-License-Identifier: Apache-2.0
// The chip's RTL with its pins outside the simulator. Each tick, once the pins
// have updated, it writes which wires the chip pulls low and waits for the
// levels read back from the real wires. Used by host/uno/run.py.
`timescale 1ns / 1ps
module tb_uno;
  reg clk = 0, rst_n = 0, stb = 0;
  always #1 clk = ~clk;
  reg [7:0] ui_in = 0;
  reg [1:0] level = 2'b11;
  wire [7:0] uo_out, uio_out, uio_oe;
  tt_um_relwire dut (
      .ui_in(ui_in), .uo_out(uo_out), .uio_in({stb, 5'b0, level}), .uio_out(uio_out),
      .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

  reg [7:0] stream[0:16383];
  reg [8*512-1:0] dir;
  integer to_wire, from_wire, ft, fd, nbytes, ticks, i, c, n = 0;
  reg [3:0] who[0:1];  // cores pulling each wire low, as of the last pin update

  task send(input [7:0] b);
    begin
      ui_in = b;
      repeat (2) @(posedge clk);
      stb = 1;
      repeat (3) @(posedge clk);
      stb = 0;
      repeat (3) @(posedge clk);
    end
  endtask

  always @(posedge clk) begin
    if (dut.slot == 0)
      for (c = 0; c < 4; c = c + 1) begin
        who[0][c] <= dut.oe[c][0] & ~dut.out[c][0];
        who[1][c] <= dut.oe[c][1] & ~dut.out[c][1];
      end
    #0.1;
    if (rst_n && dut.run && dut.slot == 1 && n < ticks) begin
      $fwrite(to_wire, "%c", 8'd65 + {6'b0, uio_oe[1] & ~uio_out[1], uio_oe[0] & ~uio_out[0]});
      $fflush(to_wire);
      c = $fgetc(from_wire);
      if (c < 97 || c > 100) begin
        $display("no answer from the wires");
        $fatal(1);
      end
      level = c - 97;
      $fwrite(ft, "%b%b %h%h\n", level[0], level[1], who[0], who[1]);
      n = n + 1;
    end
  end

  initial begin
    if (!$value$plusargs("dir=%s", dir)) dir = ".";
    if (!$value$plusargs("bytes=%d", nbytes)) nbytes = 0;
    if (!$value$plusargs("ticks=%d", ticks)) ticks = 3000;
    $readmemh({dir, "/load.hex"}, stream);
    to_wire = $fopen({dir, "/to_wire"}, "w");
    from_wire = $fopen({dir, "/from_wire"}, "r");
    ft = $fopen({dir, "/trace.txt"}, "w");
    repeat (4) @(posedge clk);
    rst_n = 1;
    repeat (4) @(posedge clk);
    for (i = 0; i < nbytes; i = i + 1) send(stream[i]);
    wait (n == ticks || (dut.halted[0] && dut.halted[1] && dut.halted[2] && dut.halted[3]));
    repeat (60) @(posedge clk);
    $fclose(ft);
    fd = $fopen({dir, "/result.txt"}, "w");
    for (i = 0; i < 4; i = i + 1) $fwrite(fd, "%h %b\n", dut.dmem[i], dut.halted[i]);
    $fclose(fd);
    $finish;
  end
endmodule
