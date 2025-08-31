`timescale 1ns / 1ps

module font_rom (
  input  logic        clk,
  input  logic [6:0]  char_code,  // ASCII code (0–127)
  input  logic [2:0]  row_index,  // Glyph row (0–7)
  output logic [7:0]  glyph_row   // 8 pixels: MSB = leftmost
);
  (* rom_style = "block", ram_style = "block" *)
  // Internal Memory
  logic [7:0] font_mem [0:1023]; // 128 chars × 8 rows
  
  // Optional: preload font (for simulation or real build)
  initial begin
    //#1
    $readmemh("font8x8.mem", font_mem);
  end

  wire [9:0] rom_addr; // 7+3 bits = 10 bits for addressing

  // Address Mapping
  assign rom_addr = {char_code, row_index}; // Concatenate

  // Synchronous ROM read
  always_ff @(posedge clk) begin
    glyph_row <= font_mem[rom_addr];
  end

endmodule