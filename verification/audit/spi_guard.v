// External to the frozen DUT, for an active-low CS SPI target only.
// One transaction per arm. A sampled deselection locks out a stale target.
// Rearm only after stop, reload, and confirmed idle CS and low target OE.
module spi_guard(input clk, rst_n, cs_n, arm, target_oe, output pad_oe);
  reg armed, selected;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      armed <= 0;
      selected <= 0;
    end else if (cs_n && selected) begin
      armed <= 0;
      selected <= 0;
    end else if (cs_n && arm && !target_oe) armed <= 1;
    else if (!cs_n && armed) selected <= 1;
  end
  assign pad_oe = rst_n && armed && !cs_n && target_oe;
endmodule
