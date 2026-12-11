module relwire_fpga(input clk, reset_n, strobe, frame, input [7:0] data,
                    output [7:0] status, inout [3:0] pins);
  wire [7:0] output_data, enable;
  for(genvar n=0;n<4;n=n+1)
    assign pins[n]=enable[n]?output_data[n]:1'bz;
  tt_um_relwire chip(.clk(clk), .ena(1'b1), .rst_n(reset_n), .ui_in(data),
    .uo_out(status), .uio_in({strobe,frame,2'b00,pins}),
    .uio_out(output_data), .uio_oe(enable));
endmodule
