// SPDX-License-Identifier: Apache-2.0
// The chip, with the insides the web page shows brought out as ports.
module demo (
    input clk, input rst_n, input [7:0] ui, input [7:0] uio_in,
    output [7:0] out, output [7:0] oe, output run, output [3:0] slot, output [15:0] tick,
    output [3:0] now, output [3:0] clash, output [15:0] drivers,  // per wire, a mask of cores
    output [3:0] halted, output [3:0] ev, output [11:0] ev_code, output [27:0] ev_addr,
    output [31:0] pc, output [255:0] dmem);
  wire [7:0] uo;
  tt_um_relwire dut (.ui_in(ui), .uo_out(uo), .uio_in(uio_in), .uio_out(out), .uio_oe(oe),
                     .ena(1'b1), .clk(clk), .rst_n(rst_n));
  assign {run, slot, tick, now, clash} = {dut.run, dut.slot, dut.tick, dut.now, dut.cnow};
  genvar c, w;
  generate for (c = 0; c < 4; c = c + 1) begin : k
    assign halted[c] = dut.halted[c];
    assign ev[c] = dut.ev_valid[c];
    assign ev_code[3*c+:3] = dut.ev_code[c];
    assign ev_addr[7*c+:7] = dut.ev_addr[c];
    assign pc[8*c+:8] = dut.pc[c];
    assign dmem[64*c+:64] = dut.dmem[c];
    // on an open-drain (or open-source) wire only the dominant level drives
    for (w = 0; w < 4; w = w + 1) begin : d
      assign drivers[4*w+c] = dut.oe[c][w] && (dut.wres[2*w+:2] == 1 ? !dut.out[c][w]
                              : dut.wres[2*w+:2] == 2 ? dut.out[c][w] : 1'b1);
    end
  end endgenerate
endmodule
