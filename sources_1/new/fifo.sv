`timescale 1ns/1ps

module fifo #(
  parameter int DATA_WIDTH = 8,
  parameter int DEPTH      = 64,
  parameter int ADDR_WIDTH = $clog2(DEPTH)
)(
  input  logic                    clk,
  input  logic                    rst,

  input  logic                    wr_en,
  input  logic [DATA_WIDTH-1:0]   data_in,

  input  logic                    rd_en,      // pops current word
  output logic [DATA_WIDTH-1:0]   data_out,   // FWFT: shows mem[rd_ptr] whenever !empty
  output logic                    full,
  output logic                    empty
);

  // Use distributed RAM for async read (FWFT)
  (* ram_style = "distributed" *)
  logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];

  logic [ADDR_WIDTH-1:0] wr_ptr, rd_ptr;
  logic [ADDR_WIDTH  :0] count;

  // Asynchronous read = FWFT view
  assign data_out = mem[rd_ptr];

  // Status
  assign empty = (count == 0);
  assign full  = (count == DEPTH);

  // Write
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      wr_ptr <= '0;
    end else if (wr_en && !full) begin
      mem[wr_ptr] <= data_in;
      wr_ptr      <= wr_ptr + 1'b1;
    end
  end

  // Read pointer
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rd_ptr <= '0;
    end else if (rd_en && !empty) begin
      rd_ptr <= rd_ptr + 1'b1;
    end
  end

  // Count
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      count <= '0;
    end else begin
      unique case ({wr_en && !full, rd_en && !empty})
        2'b10: count <= count + 1'b1;
        2'b01: count <= count - 1'b1;
        default: /* no change */ ;
      endcase
    end
  end

endmodule
