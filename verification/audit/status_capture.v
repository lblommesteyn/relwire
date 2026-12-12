// Separate synchronous receiver for the status bus. Reset both chips between
// runs. During RUN do not issue READ (readback does not carry a mode tag).
module status_capture(input clk, rst_n, frame, input [7:0] status,
                      output reg [7:0] captured);
  wire [2:0] code = status[5:3];
  always @(posedge clk) begin
    if (!rst_n || frame) captured <= 0;
    else if (status[7] && code >= 3) captured[code] <= 1;
  end
endmodule
