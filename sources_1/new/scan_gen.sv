`timescale 1ns/1ps

module scan_gen #(
  // 640x480 @ 59.94/60Hz nominal timing
  parameter int H_RES   = 640,
  parameter int H_FP    = 16,
  parameter int H_SYNC  = 96,
  parameter int H_BP    = 48,
  parameter int V_RES   = 480,
  parameter int V_FP    = 10,
  parameter int V_SYNC  = 2,
  parameter int V_BP    = 33,
  // VGA requires negative polarity syncs for this mode
  parameter bit NEG_HSYNC = 1,
  parameter bit NEG_VSYNC = 1
)(
  input  logic       clk_pix,
  input  logic       rst_pix,   // active-high
  output logic [9:0] pixel_x,
  output logic [9:0] pixel_y,
  output logic       video_on,
  output logic       hsync,
  output logic       vsync
);
  localparam int H_TOTAL = H_RES + H_FP + H_SYNC + H_BP; // 800
  localparam int V_TOTAL = V_RES + V_FP + V_SYNC + V_BP; // 525

  // Size counters to fit totals (not just 10 bits by habit)
  logic [$clog2(H_TOTAL)-1:0] h_count;
  logic [$clog2(V_TOTAL)-1:0] v_count;

  // Horizontal/vertical counters
  always_ff @(posedge clk_pix or posedge rst_pix) begin
    if (rst_pix) begin
      h_count <= '0;
      v_count <= '0;
    end else begin
      if (h_count == H_TOTAL-1) begin
        h_count <= '0;
        v_count <= (v_count == V_TOTAL-1) ? '0 : v_count + 1;
      end else begin
        h_count <= h_count + 1;
      end
    end
  end

  // Active video window
  assign video_on      = (h_count < H_RES) && (v_count < V_RES);
  assign pixel_x       = h_count[9:0];
  assign pixel_y       = v_count[9:0];

  // Sync pulse windows (full width; no -1)
  wire hsync_active = (h_count >= (H_RES + H_FP)) &&
                      (h_count <  (H_RES + H_FP + H_SYNC));
  wire vsync_active = (v_count >= (V_RES + V_FP)) &&
                      (v_count <  (V_RES + V_FP + V_SYNC));

  // Polarity
  assign hsync = NEG_HSYNC ? ~hsync_active : hsync_active;
  assign vsync = NEG_VSYNC ? ~vsync_active : vsync_active;
endmodule
