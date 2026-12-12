`timescale 1ns/1ps
module tb;
  reg clk=0, rst_n=0, stb=0, frame=0;
  reg [7:0] data=0;
  reg [3:0] peer_oe=0, peer_out=0, idle=15;
  wire [7:0] oe, pad, status;
  wire [3:0] bus;
  wire [7:0] captured;
  reg arm=0;
  wire guarded;
  spi_guard guard(clk, rst_n, bus[0], arm, oe[3], guarded);
  status_capture monitor(clk, rst_n, frame, status, captured);
  for (genvar i=0;i<4;i=i+1) begin
    assign (weak0, weak1) bus[i]=idle[i];
    assign bus[i]=peer_oe[i]?peer_out[i]:1'bz;
`ifndef ECP5
    assign bus[i]=oe[i]?pad[i]:1'bz;
`endif
  end
`ifdef ECP5
  relwire_fpga dut(.clk(clk), .reset_n(rst_n), .strobe(stb), .frame(frame),
      .data(data), .status(status), .pins(bus));
  assign oe = dut.enable;
`else
  tt_um_relwire dut(.clk(clk),.rst_n(rst_n),.ena(1'b1),.ui_in(data),
    .uo_out(status),.uio_in({stb,frame,2'b00,bus}),.uio_out(pad),.uio_oe(oe));
`endif
  wire scl=bus[0], sda=bus[1];
`ifndef HARDENED
  integer trace_fd;
  reg [8191:0] trace_path;
  initial if ($value$plusargs("capture=%s",trace_path)) trace_fd=$fopen(trace_path,"w");
  always @(negedge clk) if (trace_fd && dut.run && dut.slot==dut.CAPTURE)
    $fdisplay(trace_fd,"%d %b %b %b %b %b %b %b %d %d %d %d",
      dut.tick, bus[0], bus[1], |dut.oe[0], |dut.oe[1], |dut.oe[2], |dut.oe[3],
      |dut.core[0].u.demoted, dut.pc[0], dut.pc[1], dut.pc[2], dut.pc[3]);
`endif
endmodule
