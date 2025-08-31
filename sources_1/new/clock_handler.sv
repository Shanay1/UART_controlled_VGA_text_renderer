`timescale 1ns / 1ps

module clock_handler (
  input logic clk_in,    // 100 MHz from FPGA
  input  logic rst,
  output logic clk_pixel,  // 25.175 MHz pixel clock
  output logic locked
);

`ifndef SYNTHESIS

  // Use a basic logic clock divider for simulation
  logic [1:0] div_counter;

  always_ff @(posedge clk_in or posedge rst) begin
    if (rst)
      div_counter <= 0;
    else
      div_counter <= div_counter + 1;
  end

  assign clk_pixel = div_counter[1]; // ≈ 25 MHz (divide by 4)
  assign locked = 1'b1;

`else

  // Use instantiated PLL/MMCM block for synthesis
  logic clk_fb, clk_out, ch_locked;

  // You must generate this with Vivado Clocking Wizard as "clk_pll_inst.v"
  clk_pll_inst pll_inst (
    .clk_in1(clk_in),
    .clk_out1(clk_out),   // ~25.175 MHz
    .reset(rst),
    .locked(ch_locked)
  );

  assign clk_pixel = clk_out;
  assign locked = ch_locked;
`endif
endmodule
