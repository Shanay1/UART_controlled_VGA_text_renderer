`timescale 1ns / 1ps

module fsm_logic_command_parser #(
  parameter COLS = 80,
  parameter ROWS = 60,
  parameter ADDR_WIDTH = 13 // log2(COLS * ROWS)
)(
  input  logic clk,
  input  logic rst,

  // FIFO interface (non-FWFT)
  input  logic        fifo_empty,
  input  logic [7:0]  fifo_data,
  output logic        fifo_rd_en,

  // Frame Buffer Write Interface
  output logic        fb_we,
  output logic [ADDR_WIDTH-1:0] fb_addr,
  output logic [7:0]  fb_data
);

  // ------------------------------------------------------------
  // Parameters / helpers
  // ------------------------------------------------------------
  localparam int TABW = 4;

  function automatic [ADDR_WIDTH-1:0] addr_from_rc(input [5:0] r, input [6:0] c);
    addr_from_rc = r*COLS + c;
  endfunction

  // ------------------------------------------------------------
  // Cursor & per-row length
  // ------------------------------------------------------------
  logic [$clog2(COLS)-1:0] cursor_x;
  logic [$clog2(ROWS)-1:0] cursor_y;
  logic [6:0] line_len [0:ROWS-1];

  // ------------------------------------------------------------
  // FSM
  // ------------------------------------------------------------
  typedef enum logic [1:0] {
    IDLE    = 2'd0,   // request a read
    WAIT    = 2'd1,   // allow fifo_data to update
    PROCESS = 2'd2,   // consume ch_lat
    TAB_FILL= 2'd3    // write spaces to next tab stop
  } state_t;

  state_t state;

  // Latched byte from FIFO (valid in PROCESS)
  logic [7:0] ch_lat;

  // CRLF handling
  logic cr_pending;

  // TAB filler
  logic [$clog2(COLS):0] tab_remaining;

  // Registered FB outputs
  logic        fb_we_r;
  logic [ADDR_WIDTH-1:0] fb_addr_r;
  logic [7:0]  fb_data_r;

  assign fb_we   = fb_we_r;
  assign fb_addr = fb_addr_r;
  assign fb_data = fb_data_r;

  // Default: only assert rd_en for a single cycle in IDLE
  // (level-true creates "auto-repeat" reads; we want a pulse)
  // We'll drive this in the always_ff.
  // ------------------------------------------------------------
  integer r;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      state        <= IDLE;
      cursor_x     <= '0;
      cursor_y     <= '0;
      ch_lat       <= 8'h00;
      cr_pending   <= 1'b0;
      tab_remaining<= '0;

      fb_we_r      <= 1'b0;
      fb_addr_r    <= '0;
      fb_data_r    <= 8'h00;

      fifo_rd_en   <= 1'b0;

      for (r = 0; r < ROWS; r++) line_len[r] <= 7'd0;
    end else begin
      // defaults each cycle
      fb_we_r    <= 1'b0;
      fifo_rd_en <= 1'b0;

      unique case (state)
        // ------------------------------------------------------
        // Request a read when data exists
        // ------------------------------------------------------
        IDLE: begin
          if (!fifo_empty) begin
            fifo_rd_en <= 1'b1;   // pulse read enable
            state      <= WAIT;
          end
        end

        // ------------------------------------------------------
        // Allow FIFO to update fifo_data (non-FWFT)
        // ------------------------------------------------------
        WAIT: begin
          ch_lat <= fifo_data;    // latch the byte
          state  <= PROCESS;
        end

        // ------------------------------------------------------
        // Consume ch_lat and render immediately
        // ------------------------------------------------------
        PROCESS: begin
          unique case (ch_lat)

            // ---------------- Backspace (BS/DEL) ----------------
            8'h08, 8'h7F: begin
              cr_pending <= 1'b0;
              if (cursor_x > 0) begin
                // Move left and erase that char
                cursor_x  <= cursor_x - 1;
                fb_addr_r <= addr_from_rc(cursor_y, cursor_x - 1);
                fb_data_r <= 8'h20;
                fb_we_r   <= 1'b1;
                if (line_len[cursor_y] == cursor_x)
                  line_len[cursor_y] <= line_len[cursor_y] - 1;
              end else if (cursor_y > 0) begin
                // Wrap to previous row's last real char and erase it
                logic [6:0] new_x;
                new_x = (line_len[cursor_y - 1] == 0) ? 7'd0 : (line_len[cursor_y - 1] - 1);

                fb_addr_r <= addr_from_rc(cursor_y - 1, new_x);
                fb_data_r <= 8'h20;
                fb_we_r   <= 1'b1;

                if (line_len[cursor_y - 1] != 0 && (line_len[cursor_y - 1] - 1) == new_x)
                  line_len[cursor_y - 1] <= line_len[cursor_y - 1] - 1;

                cursor_y  <= cursor_y - 1;
                cursor_x  <= new_x;
              end
              state <= IDLE;
            end

            // ---------------- Carriage Return -------------------
            8'h0D: begin
              cursor_x   <= '0;     // CR sets column to 0
              cr_pending <= 1'b1;   // expect possible LF next
              state      <= IDLE;
            end

            // ---------------- Line Feed ------------------------
            8'h0A: begin
              if (cr_pending) begin
                // Treat CRLF as a single newline
                cursor_y   <= (cursor_y < ROWS - 1) ? cursor_y + 1 : '0;
                cr_pending <= 1'b0;
              end else begin
                // Standalone LF = move down (classic semantics)
                cursor_y   <= (cursor_y < ROWS - 1) ? cursor_y + 1 : '0;
                // (Keep cursor_x as-is; if you want "always col 0", set cursor_x<=0 here)
              end
              state <= IDLE;
            end

            // ---------------- TAB -> real spaces ----------------
            8'h09: begin
              automatic int next_stop = (cursor_x + TABW) & ~(TABW - 1);
              automatic int spaces    = (next_stop == cursor_x) ? TABW : (next_stop - cursor_x);
              tab_remaining <= spaces[$bits(tab_remaining)-1:0];
              state         <= TAB_FILL;
              cr_pending <= 1'b0;
            end

            // ---------------- Printable ------------------------
            default: begin
              cr_pending <= 1'b0;

              // Acceptable printable ASCII range; filter if desired
              if (ch_lat >= 8'h20 && ch_lat <= 8'h7E) begin
                fb_addr_r <= addr_from_rc(cursor_y, cursor_x);
                fb_data_r <= ch_lat;
                fb_we_r   <= 1'b1;

                if (line_len[cursor_y] < (cursor_x + 1))
                  line_len[cursor_y] <= cursor_x + 1;

                // Advance cursor
                if (cursor_x < COLS - 1) begin
                  cursor_x <= cursor_x + 1;
                end else begin
                  cursor_x <= '0;
                  cursor_y <= (cursor_y < ROWS - 1) ? cursor_y + 1 : '0;
                end
              end
              // Unknown control chars are ignored
              state <= IDLE;
            end
          endcase
        end

        // ------------------------------------------------------
        // Write spaces until next tab stop (visible insertion)
        // ------------------------------------------------------
        TAB_FILL: begin
          if (tab_remaining != 0) begin
            fb_addr_r <= addr_from_rc(cursor_y, cursor_x);
            fb_data_r <= 8'h20;
            fb_we_r   <= 1'b1;

            if (line_len[cursor_y] < (cursor_x + 1))
              line_len[cursor_y] <= cursor_x + 1;

            if (cursor_x < COLS - 1) begin
              cursor_x <= cursor_x + 1;
            end else begin
              cursor_x <= '0;
              cursor_y <= (cursor_y < ROWS - 1) ? cursor_y + 1 : '0;
            end

            tab_remaining <= tab_remaining - 1;
          end else begin
            state <= IDLE;
          end
        end

        default: state <= IDLE;
      endcase
    end
  end

endmodule
