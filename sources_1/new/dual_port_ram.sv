`timescale 1ns / 1ps

module text_frame_buffer #(
  parameter COLS = 80,
  parameter ROWS = 60,
  parameter ADDR_WIDTH = $clog2(COLS * ROWS),
  parameter DATA_WIDTH = 8
)(
  // Write Port (System Domain)
  input  logic clk_a,
  input  logic we,
  input  logic [ADDR_WIDTH-1:0] wr_addr,
  input  logic [DATA_WIDTH-1:0] wr_data,

  // Read Port (VGA / Pixel Domain)
  input  logic clk_b,
  input  logic [ADDR_WIDTH-1:0] rd_addr,
  output logic [DATA_WIDTH-1:0] rd_data
);

  // Dual-Port RAM
  logic [DATA_WIDTH-1:0] mem [0:(COLS*ROWS)-1];

  // Write Port Logic
  always_ff @(posedge clk_a) begin
    if (we) begin
      mem[wr_addr] <= wr_data;
    end
  end

  // Read Port Logic
  always_ff @(posedge clk_b) begin
    rd_data <= mem[rd_addr];
  end

endmodule