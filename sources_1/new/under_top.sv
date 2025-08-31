`timescale 1ns/1ps

module under_top #(
  parameter int COLS = 80,
  parameter int ROWS = 60,
  parameter bit GLYPH_MSB_LEFT = 1'b0
)(
  // System domain
  input  logic       clk,         // 100 MHz
  input  logic       rst,

  // Pixel domain
  input  logic       clk_pixel,   // ~25.175 MHz
  input  logic       rst_pix,

  // UART RX
  input  logic       uart_rx,

  // From scan_gen
  input  logic [9:0] pixel_x,
  input  logic [9:0] pixel_y,
  input  logic       video_on,

  // Switches
  input  logic       sw0_grid,

  // RGB back to top (12-bit split happens in top)
  output logic [3:0] core_r,
  output logic [3:0] core_g,
  output logic [3:0] core_b
);
  localparam int DEPTH = COLS*ROWS;
  localparam int AW    = $clog2(DEPTH);

  // ---------------- UART RX → FIFO (clk) ----------------
  logic [7:0] uart_data;
  logic       uart_valid;

  uart_rx #(
    .CLK_FREQ (100_000_000),
    .BAUD_RATE(115_200)
  ) uart_rx_inst (
    .clk    (clk),
    .rst    (rst),
    .rx     (uart_rx),
    .valid  (uart_valid),
    .rx_data(uart_data)
  );

  logic       fifo_empty, fifo_full;
  logic [7:0] fifo_dout;
  logic       fifo_rd_en;

  fifo #(
    .DATA_WIDTH(8),
    .DEPTH     (64)
  ) fifo_inst (
    .clk     (clk),
    .rst     (rst),
    .wr_en   (uart_valid && !fifo_full),
    .data_in (uart_data),
    .rd_en   (fifo_rd_en),
    .data_out(fifo_dout),
    .full    (fifo_full),
    .empty   (fifo_empty)
  );

  // ---------------- Command parser → framebuffer ----------------
  logic        fb_we;
  logic [AW-1:0] fb_addr;
  logic [7:0]    fb_data;

  fsm_logic_command_parser #(
    .COLS       (COLS),
    .ROWS       (ROWS),
    .ADDR_WIDTH (AW)
  ) term_fsm_inst (
    .clk        (clk),
    .rst        (rst),
    .fifo_empty (fifo_empty),
    .fifo_data  (fifo_dout),
    .fifo_rd_en (fifo_rd_en),
    .fb_we      (fb_we),
    .fb_addr    (fb_addr),
    .fb_data    (fb_data)
  );

  // ---------------- Frame Buffer ----------------
  logic [AW-1:0] fb_rd_addr;
  logic [7:0]    fb_rd_data;

  text_frame_buffer #(.COLS(COLS), .ROWS(ROWS)) fb_inst (
    .clk_a   (clk),
    .we      (fb_we),
    .wr_addr (fb_addr),
    .wr_data (fb_data),
    .clk_b   (clk_pixel),
    .rd_addr (fb_rd_addr),
    .rd_data (fb_rd_data)
  );

  // ---------------- Font path & renderer ----------------
  logic [6:0] char_code_rom;
  logic [2:0] row_index_rom;
  logic [7:0] glyph_row;

  font_rom font_rom_inst (
    .clk       (clk_pixel),
    .char_code (char_code_rom),
    .row_index (row_index_rom),
    .glyph_row (glyph_row)
  );

  // Compute FB address for the cell ahead
  wire [5:0] row_w = pixel_y[8:3];
  wire [6:0] col_w = pixel_x[9:3];

  logic [6:0] col_N;
  logic [5:0] row_N;
  always_ff @(posedge clk_pixel or posedge rst_pix) begin
    if (rst_pix) begin
      col_N <= '0; row_N <= '0;
    end else begin
      if (pixel_x[2:0]==3'b111)
        col_N <= (pixel_x[9:3] == COLS-1) ? 7'd0 : (pixel_x[9:3] + 1);
      else
        col_N <= pixel_x[9:3];
      row_N <= row_w;
    end
  end

  logic [AW:0] addr_wide_next;
  logic [AW-1:0] addr_next;
  always_comb addr_wide_next = ((AW+1)'(row_N) * (AW+1)'(COLS)) + (AW+1)'(col_N);
  assign addr_next = addr_wide_next[AW-1:0];

  always_ff @(posedge clk_pixel or posedge rst_pix)
    if (rst_pix) fb_rd_addr <= '0;
    else         fb_rd_addr <= addr_next;

  // Stage alignment
  logic [7:0] fb_data_d1;
  logic [2:0] row_index_d1;
  logic [9:0] pixel_x_d1;
  logic       video_on_d1;
  always_ff @(posedge clk_pixel or posedge rst_pix) begin
    if (rst_pix) begin
      fb_data_d1   <= 8'h20;
      row_index_d1 <= '0;
      pixel_x_d1   <= '0;
      video_on_d1  <= 1'b0;
    end else begin
      fb_data_d1   <= fb_rd_data;
      row_index_d1 <= pixel_y[2:0];
      pixel_x_d1   <= pixel_x;
      video_on_d1  <= video_on;
    end
  end

  assign char_code_rom = fb_data_d1[6:0];
  assign row_index_rom = row_index_d1;

  logic [7:0] glyph_row_d2;
  logic [9:0] pixel_x_d2;
  logic       video_on_d2;
  always_ff @(posedge clk_pixel or posedge rst_pix) begin
    if (rst_pix) begin
      glyph_row_d2 <= 8'h00;
      pixel_x_d2   <= '0;
      video_on_d2  <= 1'b0;
    end else begin
      glyph_row_d2 <= glyph_row;
      pixel_x_d2   <= pixel_x_d1;
      video_on_d2  <= video_on_d1;
    end
  end

  // Glyph shifter
  wire cell_start = (pixel_x_d2[2:0] == 3'b000);

  logic [7:0] shifter;
  always_ff @(posedge clk_pixel or posedge rst_pix) begin
    if (rst_pix) shifter <= 8'h00;
    else if (cell_start) shifter <= glyph_row_d2;
    else begin
      if (GLYPH_MSB_LEFT) shifter <= {shifter[6:0], 1'b0};
      else                shifter <= {1'b0, shifter[7:1]};
    end
  end

  wire fg_txt = video_on_d2 & (GLYPH_MSB_LEFT ? shifter[7] : shifter[0]);

  logic [3:0] r_txt, g_txt, b_txt;
  always_comb begin
    if (fg_txt) begin
      r_txt = 4'hF; g_txt = 4'hF; b_txt = 4'hF;
    end else begin
      r_txt = 4'h0; g_txt = 4'h0; b_txt = 4'h0;
    end
  end

  // Grid overlay
  wire vgrid = (pixel_x_d2[2:0] == 3'b000) & video_on_d2;
  wire hgrid = (pixel_y[2:0]    == 3'b000) & (pixel_x < 640) & (pixel_y < 480);
  wire grid  = sw0_grid & (vgrid | hgrid);

  always_comb begin
    if (grid) begin
      core_r = 4'h0; core_g = 4'hF; core_b = 4'h0;
    end else begin
      core_r = r_txt; core_g = g_txt; core_b = b_txt;
    end
  end

endmodule
