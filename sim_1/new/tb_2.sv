`include "uvm_macros.svh"
import uvm_pkg::*;


// Transaction Class
class transaction extends uvm_sequence_item;
    rand bit [7:0] data;
    bit [2:0] rgb;
    bit [9:0] pixel_x;
    bit [9:0] pixel_y;
    bit [7:0] fb_wr_data;
    bit [12:0] fb_wr_addr;
    bit fb_we;
  
    function new(input string path = "transaction");
        super.new(path);
    endfunction
    
    `uvm_object_utils_begin(transaction)
        `uvm_field_int(data, UVM_DEFAULT)
        `uvm_field_int(rgb, UVM_DEFAULT)
        `uvm_field_int(pixel_x, UVM_DEFAULT)
        `uvm_field_int(pixel_y, UVM_DEFAULT)
        `uvm_field_int(fb_wr_data, UVM_DEFAULT)
        `uvm_field_int(fb_wr_addr, UVM_DEFAULT)
        `uvm_field_int(fb_we, UVM_DEFAULT)
    `uvm_object_utils_end
endclass


// Generator Class
class generator extends uvm_sequence #(transaction);
    `uvm_object_utils(generator)
    transaction t;
    
    function new(input string path = "generator");
        super.new(path);
    endfunction
    
    virtual task body();
        t = transaction::type_id::create("t");
            begin
                start_item(t);
                t.randomize();
                `uvm_info("GEN", $sformatf("Data sent to Driver: %08b", t.data), UVM_NONE);
                finish_item(t);
            end
    endtask
endclass


// Driver Class
class driver extends uvm_driver #(transaction);
    `uvm_component_utils(driver);
    
    function new(input string path = "driver", uvm_component parent = null);
        super.new(path, parent);
    endfunction
    
    virtual vga_if vif;
    transaction tr;
    
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        tr = transaction::type_id::create("tr");
        if(!uvm_config_db #(virtual vga_if)::get(this,"","vif",vif))
            `uvm_error("DRV", "Unable to access uvm_config_db");
    endfunction
    
    virtual task run_phase(uvm_phase phase);
        forever begin
            `uvm_info("DRV", "Waiting for item...", UVM_LOW)
            seq_item_port.get_next_item(tr);
            `uvm_info("DRV", $sformatf("Received item: %0h", tr.data), UVM_LOW)
            send_uart_byte(tr.data);
            `uvm_info("DRV", $sformatf("Sending UART data to DUT: %08b", tr.data), UVM_NONE);
            seq_item_port.item_done();
        end
    endtask
    
    task send_uart_byte(bit [7:0] data);
        `uvm_info("DRV", "UART send task entered", UVM_LOW)
        
        // Make sure UART line is idle first
        vif.uart_rx <= 1;
        repeat (10) @(posedge vif.clk);
        
        // Send start bit (0)
        vif.uart_rx <= 0;
        #1ns;
        `uvm_info("DRV", "Start bit sent", UVM_LOW)
        repeat (868) @(posedge vif.clk);
        
        // Send 8 data bits (LSB first)
        for (int i = 0; i < 8; i++) begin
            vif.uart_rx <= data[i];
            #1ns;
            `uvm_info("DRV", $sformatf("Data sent: %0b, UART recievd: %0b", data[i], vif.uart_rx), UVM_LOW)
            repeat (868) @(posedge vif.clk);
        end
        `uvm_info("DRV", "Data sent", UVM_LOW)
        
        // Send stop bit (1)
        vif.uart_rx <= 1;
        #1ns;
        repeat (868) @(posedge vif.clk);
        `uvm_info("DRV", "UART send task completed", UVM_LOW)
    endtask
endclass


// Monitor Class
class monitor extends uvm_monitor;
    `uvm_component_utils(monitor)
    
    virtual vga_if vif;
    uvm_analysis_port #(transaction) rgb_ap;
    logic [2:0] last_rgb;
    
    function new(string name = "monitor", uvm_component parent = null);
        super.new(name, parent);
        rgb_ap = new("rgb_ap", this);
    endfunction
    
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual vga_if)::get(this, "", "vif", vif))
            `uvm_fatal("MON", "Unable to access vga_if from config DB");
    endfunction
    
    task run_phase(uvm_phase phase);
        transaction t;
        last_rgb = 3'bxxx;
        
        forever begin
            @(posedge vif.clk);
            
            // Check for RGB change
            if (vif.rgb !== last_rgb || vif.fb_we) begin
                last_rgb = vif.rgb;
                
                t = transaction::type_id::create("t", this);
                t.rgb = vif.rgb;
                t.pixel_x = vif.pixel_x;
                t.pixel_y = vif.pixel_y;
                t.fb_we = vif.fb_we;
                t.fb_wr_data = vif.fb_wr_data;
                t.fb_wr_addr = vif.fb_wr_addr;
                
                rgb_ap.write(t);
                if (vif.fb_we)
                    `uvm_info("MON", $sformatf("FB Write: [%0d] = %0h", t.fb_wr_addr, t.fb_wr_data), UVM_MEDIUM);
                if (t.rgb != 3'b000)
                    `uvm_info("MON", $sformatf("RGB Output @ (%0d,%0d): %b", t.pixel_x, t.pixel_y, t.rgb), UVM_MEDIUM);
            end
        end
    endtask
endclass


// Scoreboard Class
class scoreboard extends uvm_scoreboard;
    `uvm_component_utils(scoreboard)
    transaction prev;
    uvm_analysis_imp #(transaction, scoreboard) recv;
    
    bit [7:0] font_mem [0:1023];
    localparam int COLS = 80;
    localparam int ROWS = 60;
    bit [7:0] ref_fb [0:COLS*ROWS-1];
    
    bit [2:0] last_rgb;
    bit [9:0] last_x, last_y;
    bit last_valid;
    
    function new(string name = "scoreboard", uvm_component parent = null);
        super.new(name, parent);
        recv = new("recv", this);
    endfunction
    
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        $readmemh("font8x8.hex", font_mem);
        foreach (ref_fb[i]) ref_fb[i] = 8'h20;
        last_valid = 1'b0;
    endfunction

    
    function void write(transaction t);
    bit [6:0] col;
    bit [5:0] row;
    int expected_addr;
    int expected_row_index, expected_font_bit;
    bit [6:0] expected_char;
    bit [7:0] expected_glyph;
    bit expected_glyph_pixel;
    bit expected_video_on;
    bit [2:0] expected_rgb;
    // 1) Track DUT framebuffer writes to keep ref_fb in sync
    if (t.fb_we) begin
      if (t.fb_wr_addr < COLS*ROWS) begin
        ref_fb[t.fb_wr_addr] = t.fb_wr_data;
        `uvm_info("SCO", $sformatf("REF_FB WRITE: addr=%0d (col=%0d,row=%0d) <= 0x%02h",
                    t.fb_wr_addr, t.fb_wr_addr % COLS, t.fb_wr_addr / COLS, t.fb_wr_data), UVM_LOW)
      end
      else begin
        `uvm_warning("SCO", $sformatf("Write out of bounds: addr=%0d data=0x%02h", t.fb_wr_addr, t.fb_wr_data))
      end
    end

    // 2) Only check visible area; skip porch/blanking
    if (t.pixel_x >= 640 || t.pixel_y >= 480) begin
      last_valid = 1'b0; // reset change-detector across blanking to avoid spam
      return;
    end

    // Compute address for current pixel
    col = t.pixel_x >> 3;             // /8
    row = t.pixel_y >> 3;             // /8
    expected_addr = row * COLS + col;
    expected_row_index = t.pixel_y[2:0];             // 0..7 within glyph
    expected_font_bit = 3'd7 - t.pixel_x[2:0];      // MSB-left

    // Bounds-guard and fetch expected char
    expected_char = (expected_addr < COLS*ROWS) ? ref_fb[expected_addr] : 8'h20;

    // Get glyph row and expected pixel bit
    expected_glyph = font_mem[{expected_char[6:0], expected_row_index[2:0]}];
    expected_glyph_pixel  = expected_glyph[expected_font_bit];
    expected_video_on = (t.pixel_x < 640) && (t.pixel_y < 480);
    
    // Predict expected RGB
    expected_rgb = expected_glyph_pixel && expected_video_on ? 3'b111 : 3'b000;

    // 3) Log and check only when RGB changes (cuts noise a lot)
    if (!last_valid || (t.rgb !== last_rgb) || (t.pixel_x != last_x) || (t.pixel_y != last_y)) begin
      if (t.rgb !== expected_rgb) begin
        `uvm_error("SCO", $sformatf(
          "RGB MISMATCH @ (%0d,%0d): got=%03b exp=%03b | char=0x%02h col=%0d row=%0d row_idx=%0d bit=%0d glyph=0x%02h",
          t.pixel_x, t.pixel_y, t.rgb, expected_rgb, expected_char, col, row, expected_row_index, expected_font_bit, expected_glyph))
      end
      else begin
        `uvm_info("SCO", $sformatf(
          "RGB OK @ (%0d,%0d): %03b | char=0x%02h row_idx=%0d bit=%0d glyph=0x%02h",
          t.pixel_x, t.pixel_y, t.rgb, expected_char, expected_row_index, expected_font_bit, expected_glyph), UVM_LOW)
      end

      last_rgb   = t.rgb;
      last_x     = t.pixel_x;
      last_y     = t.pixel_y;
      last_valid = 1'b1;
    end
  endfunction
    
    /*
    function void write(transaction t);
        int col, row;
        int expected_addr;
        int expected_row_index, expected_font_bit;
        bit [7:0] expected_char;
        bit [7:0] expected_glyph;
        bit expected_glyph_pixel;
        bit expected_video_on;
        bit [2:0] expected_rgb;
        if (prev == null) begin
            prev = t;
            return;
        end
        
        if (t.rgb !== prev.rgb) begin
            prev.rgb = t.rgb;
            col = t.pixel_x >> 3;  // divide by 8
            row = t.pixel_y >> 3;  // divide by 8
            expected_row_index = t.pixel_y[2:0];
            expected_font_bit = 3'd7 - t.pixel_x[2:0];
            
            expected_addr = row * 80 + col;
            
            if (expected_addr >= 0 && expected_addr < 4800)
                expected_char = t.fb_wr_data;
            else
                expected_char = 8'h20; // default space
                
           expected_glyph = font_mem[{expected_char,expected_row_index}];
           expected_glyph_pixel = expected_glyph[expected_font_bit];
           expected_video_on = (t.pixel_x < 640) && (t.pixel_y < 480);
           expected_rgb = expected_glyph_pixel && expected_video_on ? 3'b111 : 3'b000;
           
            if (t.rgb !== expected_rgb) begin
                `uvm_error("SCO", $sformatf(
                "Mismatch @ (%0d,%0d): Got RGB=%03b | Expected=%03b | Char=%08b | RowIdx=%0d | FontBit=%0d",
                t.pixel_x, t.pixel_y, t.rgb, expected_rgb,
                expected_char, expected_row_index, expected_font_bit
                ));
            end else begin
                `uvm_info("SCO", $sformatf(
                "Test Passed @ (%0d,%0d): Got RGB=%03b | Expected=%03b | Char=%08b | RowIdx=%0d | FontBit=%0d",
                t.pixel_x, t.pixel_y, t.rgb, expected_rgb,
                expected_char, expected_row_index, expected_font_bit
                ), UVM_MEDIUM);
            end 
        end
        prev = t;
    endfunction
    */
endclass


// Agent Class, connects Sequencer with Driver Class with DUT and DUT with Monitor
class agent extends uvm_agent;
    `uvm_component_utils(agent)
 
    function new(input string inst = "AGENT", uvm_component c);
        super.new(inst, c);
    endfunction
 
    monitor m;
    driver d;
    uvm_sequencer #(transaction) seqr;
     
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        m = monitor::type_id::create("m",this);
        d = driver::type_id::create("d",this);
        seqr = uvm_sequencer #(transaction)::type_id::create("seqr",this);
    endfunction  
 
    virtual function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        d.seq_item_port.connect(seqr.seq_item_export);
    endfunction
endclass
    
// Environment Class, connects Scoreboard Class with Monitor Class using Agent Class
class env extends uvm_env;
    `uvm_component_utils(env)
 
    function new(input string inst = "ENV", uvm_component c);
        super.new(inst, c);
    endfunction
     
    scoreboard s;
    agent a;
     
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        s = scoreboard::type_id::create("s",this);
        a = agent::type_id::create("a",this);
    endfunction
    
    virtual function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        a.m.rgb_ap.connect(s.recv);
    endfunction
endclass


// Test Class, connects Generator Class with Environment Class
class test extends uvm_test;
    `uvm_component_utils(test)
 
    function new(input string inst = "TEST", uvm_component c);
        super.new(inst, c);
    endfunction
     
    generator gen;
    env e;
     
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        gen = generator::type_id::create("gen",this);
        e = env::type_id::create("e",this);
    endfunction
     
    virtual task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        gen.start(e.a.seqr);
        #100_000_000;
        phase.drop_objection(this);
    endtask
endclass


// Testbench
module tb;
    vga_if vif();
    
    initial begin
        vif.clk = 0;
        vif.rst = 0;
    end
    
    // Simulating Clock
    always #1 vif.clk = ~vif.clk;
    
    // Connecting to DUT
      top dut (
        .clk(vif.clk),
        .rst(vif.rst),
        .uart_rx(vif.uart_rx),
        .hsync(vif.hsync),
        .vsync(vif.vsync),
        .rgb(vif.rgb),
        .pixel_x(vif.pixel_x),
        .pixel_y(vif.pixel_y),
        .clk_pixel(vif.clk_pixel),
        .fb_we(vif.fb_we),
        .fb_wr_addr(vif.fb_wr_addr),
        .fb_wr_data(vif.fb_wr_data)
      );
    
    // Initializing Reset then unintializing
    initial begin
        vif.rst = 1;
        #10;
        vif.rst = 0;
        vif.uart_rx = 1;
    end
     
    initial begin
        $dumpfile("dump.vcd");
        $dumpvars;
    end
    
    // Main run of simulation, and giving access to all objects and components in testbench
    initial begin  
        uvm_config_db #(virtual vga_if)::set(null, "*", "vif", vif);
        run_test("test");
    end
    
    initial begin
        #100_000_000;
        $finish;
    end

endmodule
