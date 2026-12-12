`timescale 1ps/1ps
module compare;
  reg clk=0, reset_n=0, strobe=0, frame=0;
  reg [7:0] data=0, stream[0:16383], cfg[0:3];
  wire [7:0] observed, expected;
  wire [3:0] bus, gold;
  integer half_period, cycles, bytes, i, c, b, cycle=0;
  reg [8191:0] dir;
  reg checking=0;
  for (genvar k=0;k<4;k=k+1) begin
    assign (weak0,weak1) bus[k]=cfg[k][4];
    assign (weak0,weak1) gold[k]=cfg[k][4];
  end
  routed dut(clk,reset_n,strobe,frame,data,observed,bus);
  relwire_fpga ref_board(clk,reset_n,strobe,frame,data,expected,gold);
  always @(posedge clk) begin
    if (checking) begin
      if ({observed,bus} !== {expected,gold} || ^{observed,bus} === 1'bx) begin
        $display("FAIL cycle=%0d status=%h/%h pins=%b/%b",cycle,observed,expected,bus,gold);
        $finish;
      end
      cycle=cycle+1;
    end
  end
  task send(input [7:0] v);
    begin
      @(negedge clk); data=v;
      repeat (2) @(negedge clk); strobe=1;
      repeat (3) @(negedge clk); strobe=0;
      repeat (3) @(negedge clk);
    end
  endtask
  initial begin
    if (!$value$plusargs("half=%d",half_period) ||
        !$value$plusargs("dir=%s",dir) ||
        !$value$plusargs("bytes=%d",bytes) ||
        !$value$plusargs("cycles=%d",cycles)) $fatal;
    $readmemh({dir,"/cfg.hex"},cfg);
    $readmemh({dir,"/load.hex"},stream,0,bytes-1);
    fork forever #(half_period) clk=~clk; join_none
    repeat(10) @(negedge clk);
    reset_n=1;
    repeat(10) @(negedge clk);
    for (i=0;i<bytes;i=i+1) send(stream[i]);
    checking=1;
    repeat(cycles) @(negedge clk);
    send(7);
    for(c=0;c<4;c=c+1) for(b=0;b<8;b=b+1) begin
      send(8); send(c); send(b);
      repeat(2) @(negedge clk);
    end
    $display("PASS cycles=%0d",cycle);
    $finish;
  end
endmodule
