`timescale 1ns/1ps

module top (
  input  logic        clk,        // 100 MHz
  input  logic        rst,
  input  logic        uart_rx,

  // Switches
  input  logic        sw0,        // grid overlay

  // VGA PMOD (12-bit color)
  output logic [3:0]  vga_r,
  output logic [3:0]  vga_g,
  output logic [3:0]  vga_b,
  output logic        hsync,
  output logic        vsync,

  // LEDs
  output logic        led0,       // PLL lock
  output logic        led1        // heartbeat
);

  // -------- Pixel clock (Clocking Wizard) --------
  logic clk_pixel, locked;
  clock_handler clock_handler_inst (
    .clk_in    (clk),
    .rst       (rst),
    .clk_pixel (clk_pixel),
    .locked    (locked)
  );

  // Pixel reset synced to lock
  logic rst_pix_s1, rst_pix_s2;
  always_ff @(posedge clk_pixel or posedge rst) begin
    if (rst) begin
      rst_pix_s1 <= 1'b1;
      rst_pix_s2 <= 1'b1;
    end else begin
      rst_pix_s1 <= ~locked;
      rst_pix_s2 <= rst_pix_s1;
    end
  end
  wire rst_pix = rst_pix_s2;

  // -------- 640x480@60 scan generator (neg sync) --------
  logic [9:0] pixel_x, pixel_y;
  logic       video_on;

  scan_gen #(.NEG_HSYNC(1), .NEG_VSYNC(1)) sg (
    .clk_pix (clk_pixel),
    .rst_pix (rst_pix),
    .pixel_x (pixel_x),
    .pixel_y (pixel_y),
    .video_on(video_on),
    .hsync   (hsync),
    .vsync   (vsync)
  );

  // -------- Text pipeline core (two clocks) --------
  logic [3:0] core_r, core_g, core_b;

  under_top #(
    .COLS(80), .ROWS(60),
    .GLYPH_MSB_LEFT(1'b0) // confirmed orientation
  ) u_text (
    .clk        (clk),
    .clk_pixel  (clk_pixel),
    .rst        (rst),
    .rst_pix    (rst_pix),

    .uart_rx    (uart_rx),

    .pixel_x    (pixel_x),
    .pixel_y    (pixel_y),
    .video_on   (video_on),

    .sw0_grid   (sw0),

    .core_r     (core_r),
    .core_g     (core_g),
    .core_b     (core_b)
  );

  assign vga_r = core_r;
  assign vga_g = core_g;
  assign vga_b = core_b;

  // LEDs
  assign led0 = locked;

  // HSYNC heartbeat
  logic hsync_d;
  logic [12:0] line_cnt;
  always_ff @(posedge clk_pixel or posedge rst_pix) begin
    if (rst_pix) begin
      hsync_d  <= 1'b1;
      line_cnt <= '0;
      led1     <= 1'b0;
    end else begin
      hsync_d <= hsync;
      if (hsync_d && !hsync) begin
        line_cnt <= line_cnt + 13'd1;
        if (line_cnt == 13'd2047) begin
          led1     <= ~led1;
          line_cnt <= '0;
        end
      end
    end
  end

endmodule
