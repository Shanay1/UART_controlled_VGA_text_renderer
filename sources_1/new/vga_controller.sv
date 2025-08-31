`timescale 1ns / 1ps

module vga_controller #(
    parameter H_RES = 640,
    parameter V_RES = 480,
    parameter COLS = 80,
    parameter ROWS = 60
)(
    input logic clk,
    input logic rst,
    
    // Frame Buffer Read
    output logic [$clog2(COLS*ROWS)-1:0] fb_addr,
    input logic [7:0] fb_data,
    
    // Font ROM Read
    output logic [6:0] char_code,
    output logic [2:0] row_index,
    input logic [7:0] glyph_row,
    
    // VGA Output
    output logic [9:0] pixel_x,
    output logic [9:0] pixel_y,
    output logic hsync,
    output logic vsync,
    output [2:0] rgb
);

    // VGA Timing Parameters (800x525 total)
    localparam H_FP = 16, H_SYNC = 96, H_BP = 48, H_TOTAL = 800;
    localparam V_FP = 10, V_SYNC = 2, V_BP = 33, V_TOTAL = 525;
    
    // Counters
    logic [9:0] h_count = 0;
    logic [9:0] v_count = 0;
    
    // Drive interface/debug signals
    assign pixel_x = h_count;
    assign pixel_y = v_count;
    
    // Horizontal Pixel Counter
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            h_count <= 0;
        end else begin
            if (h_count == H_TOTAL - 1) begin
                h_count <= 0;
            end else begin
                h_count <= h_count + 1;
            end
        end
    end
    
    // Vertical Pixel Counter
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            v_count <= 0;
        end else begin
            if (v_count == V_TOTAL - 1) begin
                v_count <= 0;
            end else begin
                v_count <= v_count + 1;
            end
        end
    end
    
    // Active Display Region
    wire video_on = (h_count < H_RES) && (v_count < V_RES);
    
    // Pixel Coordinates
    assign hsync = (h_count >= (H_RES + H_FP) && h_count < (H_RES + H_FP + H_SYNC));
    assign vsync = (v_count >= (V_RES + V_FP) && v_count < (V_RES + V_FP + V_SYNC));
    
    // Character and Font Positioning
    wire [6:0] col = h_count[9:3];
    wire [5:0] row = v_count[8:3];
    wire [12:0] addr = row * COLS + col;
    assign fb_addr = (addr >= COLS * ROWS) ? 0 : addr;  // Wrap to 0 if somehow outside range
    
    assign char_code = fb_data;
    assign row_index = v_count[2:0];
    
    // Pixel Output
    wire [2:0] font_bit = 3'd7 - h_count[2:0];
    
    assign rgb = (video_on && glyph_row[font_bit]) ? 3'b111 : 3'b000;

    
endmodule
