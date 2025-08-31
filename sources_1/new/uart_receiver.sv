`timescale 1ns / 1ps

module uart_rx #(
    parameter CLK_FREQ = 100_000_000,
    parameter BAUD_RATE = 115200
    )(
    input logic clk,
    input logic rst,
    input logic rx,
    output logic valid,
    output logic [7:0] rx_data
);
    // Derived Constants
    localparam integer CLKS_PER_BIT = CLK_FREQ / BAUD_RATE;
    localparam integer HALF_BIT = CLKS_PER_BIT / 2;
    
    // FSM States
    typedef enum logic [2:0] {
        IDLE,
        START,
        DATA,
        STOP,
        DONE
    } state_t;
    
    state_t state, next_state;
    
    // Internal Registers
    logic [9:0] baud_counter;
    logic [3:0] bit_index;
    logic [7:0] data_shift;
    logic rx_sync1, rx_sync2;
    logic rx_falling_edge;
    
    // RX Input Synchronization
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            rx_sync1 <= 1'b1;
            rx_sync2 <= 1'b1;
        end else begin
            rx_sync1 <= rx;
            rx_sync2 <= rx_sync1;
        end
    end
    
    assign rx_falling_edge = (rx_sync2 == 1'b1) && (rx_sync1 == 1'b0);
    
    // FSM and Timing
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= IDLE;
            baud_counter <= 0;
            bit_index <= 0;
            data_shift <= 0;
            rx_data <= 0;
            valid <= 0;
        end else begin
            valid <= 0;
            
            case(state)
                IDLE: begin
                    if(rx_falling_edge) begin
                        state <= START;
                        baud_counter <= HALF_BIT;
                    end
                end
                
                START: begin
                    if (baud_counter == 0) begin
                        if (rx_sync2 == 1'b0) begin
                            state <= DATA;
                            baud_counter <= CLKS_PER_BIT - 1;
                            bit_index <= 0;
                        end else begin
                            state <= IDLE;
                        end
                    end else begin
                        baud_counter <= baud_counter - 1;
                    end
                end
                
                DATA: begin
                    if (baud_counter == 0) begin
                        data_shift <= {rx_sync2, data_shift[7:1]};
                        baud_counter <= CLKS_PER_BIT - 1;
                        
                        if (bit_index == 7)
                            state <= STOP;
                        else
                            bit_index <= bit_index + 1;
                    end else begin
                        baud_counter <= baud_counter - 1;
                    end
                end
                
                STOP: begin
                    if (baud_counter == 0) begin
                        if (rx_sync2 == 1'b1) begin
                            rx_data <= data_shift;
                            valid <= 1;
                            state <= DONE;
                        end else begin
                            state <= IDLE;
                        end
                    end else begin
                        baud_counter <= baud_counter - 1;
                    end
                end
                
                DONE: begin 
                    state <= IDLE;
                end
            endcase
        end
    end
endmodule
