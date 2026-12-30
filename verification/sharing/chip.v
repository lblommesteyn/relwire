// SPDX-License-Identifier: Apache-2.0
// The chip, plus one wire per core that says it just reported a fault.
module chip (input clk, input rst_n, input [7:0] ui, input [7:0] uio_in, output [7:0] uo, output [7:0] out, output [7:0] oe, output [3:0] fault);
  tt_um_relwire dut (.ui_in(ui), .uo_out(uo), .uio_in(uio_in), .uio_out(out), .uio_oe(oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));
  genvar k;
  generate for (k = 0; k < 4; k = k + 1) begin : f
    assign fault[k] = dut.ev_valid[k] && dut.ev_code[k] >= 3;
  end endgenerate
endmodule
