// Pin-level harness for tt_um_relwire: programs the chip through the byte
// loader (load.hex), applies wire biases (cfg.hex) to the uio pins, runs,
// and records the bus per tick, every core's events, and data memory (the
// last also through the readback command, for core 0).
// Writes trace_hw.txt, events_hw.txt, dmem_hw.txt in +dir=, and drive_hw.txt:
// per tick and wire, a hex mask of the cores driving it.
`timescale 1ns / 1ps
module tb_top;
  localparam NC = 4, NW = 4;
  reg clk = 0;
  always #1 clk = ~clk;
  reg rst_n = 0;
  reg [7:0] ui_in = 0;
  reg stb = 0, frm = 0;
  wire [7:0] uo_out, uio_out, uio_oe;
  reg [7:0] cfg[0:NW-1];
  reg [NW-1:0] pins;
  integer w;
  // [full]: the tick count in 32 bits (the chip's own counter is 16 bits and
  // wraps); +pull_wire/+pull_from: an external device holds that wire low
  // from that tick on
  integer full = 0, pull_wire = -1, pull_from = 0;
  reg [15:0] last_tick = 0;
  always @* for (w = 0; w < NW; w = w + 1)
    pins[w] = (w == pull_wire && full >= pull_from) ? 1'b0 : uio_oe[w] ? uio_out[w] : cfg[w][4];

  tt_um_relwire dut (
      .ui_in(ui_in), .uo_out(uo_out), .uio_in({stb, frm, 2'b0, pins}), .uio_out(uio_out),
      .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

  reg [7:0] stream[0:16383];
  reg [8*1024-1:0] dir;  // up to 1024 characters of path
  integer ticks, nwires, nbytes, ft, fe, fd, fo, i, c, dc, dw;

  // which cores drive each wire, taken at the edge that updates the pins. On an
  // open-drain (or open-source) wire only the dominant level drives.
  reg [NC-1:0] drivers[0:NW-1];
  always @(posedge clk)
    if (dut.slot == 0)
      for (dw = 0; dw < NW; dw = dw + 1)
        for (dc = 0; dc < NC; dc = dc + 1)
          drivers[dw][dc] <= dut.oe[dc][dw] &&
              (dut.wres[2*dw+:2] == 1 ? !dut.out[dc][dw] : dut.wres[2*dw+:2] == 2 ? dut.out[dc][dw] : 1'b1);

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

  // Event and trace capture: an event fired on the last slot of a tick is
  // seen after the tick counter has advanced.
  always @(posedge clk) begin
    #0.1;
    if (dut.tick != last_tick) begin
      full = full + 1;
      last_tick = dut.tick;
    end
    if (rst_n && dut.run) begin
      if (dut.slot == dut.CAPTURE && full < ticks) begin
        $fwrite(ft, "%0d ", full);
        for (w = 0; w < nwires; w = w + 1)
          if (dut.cnow[w]) $fwrite(ft, "x");  // cores drove it both ways
          else if (!uio_oe[w] && cfg[w][5]) $fwrite(ft, "x");  // undriven, floating
          else $fwrite(ft, "%b", dut.now[w]);
        $fwrite(ft, "\n");
        for (w = 0; w < nwires; w = w + 1) $fwrite(fo, "%h", drivers[w]);
        $fwrite(fo, "\n");
      end
      for (c = 0; c < NC; c = c + 1)
        if (dut.ev_valid[c])
          $fwrite(fe, "%0d %0d %0d %0d\n", c, dut.slot == 0 ? full - 1 : full,
                  dut.ev_code[c], dut.ev_addr[c]);
    end
  end

  reg [63:0] rb;
  reg [NC-1:0] done;  // which cores had halted when the run ended (stop clears it)
  initial begin
    if (!$value$plusargs("dir=%s", dir)) dir = ".";
    if (!$value$plusargs("ticks=%d", ticks)) ticks = 1000;
    if (!$value$plusargs("wires=%d", nwires)) nwires = NW;
    if (!$value$plusargs("bytes=%d", nbytes)) nbytes = 0;
    if (!$value$plusargs("pull_wire=%d", pull_wire)) pull_wire = -1;
    if (!$value$plusargs("pull_from=%d", pull_from)) pull_from = 0;
    // a missing input would otherwise leave the chip unprogrammed and the
    // wait below hanging
    fd = $fopen({dir, "/load.hex"}, "r");
    if (fd == 0) begin
      $display("tb_top: cannot open %0s/load.hex", dir);
      $fatal(1);
    end
    $fclose(fd);
    fd = $fopen({dir, "/cfg.hex"}, "r");
    if (fd == 0) begin
      $display("tb_top: cannot open %0s/cfg.hex", dir);
      $fatal(1);
    end
    $fclose(fd);
    $readmemh({dir, "/cfg.hex"}, cfg);
    $readmemh({dir, "/load.hex"}, stream);
    ft = $fopen({dir, "/trace_hw.txt"}, "w");
    fe = $fopen({dir, "/events_hw.txt"}, "w");
    fo = $fopen({dir, "/drive_hw.txt"}, "w");
    repeat (4) @(posedge clk);
    rst_n = 1;
    repeat (4) @(posedge clk);
    for (i = 0; i < nbytes; i = i + 1) send(stream[i]);  // ends with 06 (run)
    fork : run_or_time_out
      wait (full == ticks) disable run_or_time_out;
      begin
        repeat (ticks * dut.T + 1000) @(posedge clk);
        $display("tb_top: tick %0d not reached (is the chip running?)", ticks);
        $fatal(1);
      end
    join
    @(posedge clk);
    #0.1;
    $fclose(ft);
    $fclose(fe);
    $fclose(fo);
    for (c = 0; c < NC; c = c + 1) done[c] = dut.halted[c];
    send(8'h07);
    // read core 0's data memory back through the pins
    for (i = 0; i < 8; i = i + 1) begin
      send(8'h08);
      send(8'h00);
      send(i);
      repeat (2) @(posedge clk);
      rb[8*i+:8] = uo_out;
    end
    fd = $fopen({dir, "/dmem_hw.txt"}, "w");
    for (c = 0; c < NC; c = c + 1) $fwrite(fd, "%h %0d\n", dut.dmem[c], dut.halted[c]);
    $fwrite(fd, "readback %h\n", rb);
    $fwrite(fd, "halted %b\n", done);
    $fclose(fd);
    $finish;
  end
endmodule
