/*
`timescale 1ns / 1ps
`include "uvm_macros.svh"
import uvm_pkg::*;

// TRANSACTION
class transaction extends uvm_sequence_item;
  rand bit [7:0] data;
  
  function new(input string path = "transaction");
    super.new(path);
  endfunction
  
  `uvm_object_utils_begin(transaction)
    `uvm_field_int(data, UVM_DEFAULT)
  `uvm_object_utils_end
endclass

// SEQUENCE/GENERATOR
class generator extends uvm_sequence #(transaction);
  `uvm_object_utils(generator)
  transaction t;

  function new(input string path = "generator");
    super.new(path);
  endfunction

  virtual task body;
  t = transaction::type_id::create("t");
    repeat(8)
      begin
        start_item(t);
            t.randomize();
        finish_item(t);
        `uvm_info("GEN", $sformatf("Data sent to Driver, Data: %0b", t.data),UVM_LOW);
    end
  endtask
endclass


// SEQUENCER
class uart_sequencer extends uvm_sequencer #(transaction);
  `uvm_component_utils(uart_sequencer)
  function new(input string path, uvm_component parent = null);
    super.new(path, parent);
  endfunction
endclass


// DRIVER
class driver extends uvm_driver #(transaction);

  virtual vga_if vif;

  `uvm_component_utils(driver)

  function new(input string path = "driver", uvm_component parent = null);
    super.new(path, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    
    if (!uvm_config_db#(virtual vga_if)::get(this, "", "vif", vif))
      `uvm_fatal("NOVIF", "No interface found")
  endfunction

  task run_phase(uvm_phase phase);
    transaction t;
    forever begin
      seq_item_port.get_next_item(t);
      send_uart_byte(t.data);
      seq_item_port.item_done();
      `uvm_info("DRV", $sformatf("Data sent to DUT: %0b", t.data),UVM_LOW);
    end
  endtask

  task send_uart_byte(bit [7:0] data);
    // UART: 1 start (0), 8 data, 1 stop (1)
    vif.uart_rx <= 1;
    @(posedge vif.clk); // Idle

    vif.uart_rx <= 0; // Start bit
    repeat(868) @(posedge vif.clk); // 115200 baud @ 100 MHz

    for (int i = 0; i < 8; i++) begin
      vif.uart_rx <= data[i];
      repeat(868) @(posedge vif.clk);
    end

    vif.uart_rx <= 1; // Stop bit
    repeat(868) @(posedge vif.clk);
  endtask

endclass


// MONITOR
class monitor extends uvm_component;
  `uvm_component_utils(monitor)

  virtual vga_if vif;

  uvm_analysis_port #(transaction) rgb_ap;

  function new(input string path = "monitor", uvm_component parent = null);
    super.new(path, parent);
    rgb_ap = new("rgb_ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(virtual vga_if)::get(this, "", "vif", vif))
      `uvm_fatal("VGA_IF", "No interface found for VGA monitor")
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      @(posedge vif.clk_pixel);
      if (vif.pixel_x < 640 && vif.pixel_y < 480) begin
        transaction t = transaction::type_id::create("t");
        t.data = vif.rgb;
        rgb_ap.write(t); // collect RGB output
        `uvm_info("MON", $sformatf("Monitor recieved from DUT: %0b",t.data),UVM_LOW)
      end
    end
  endtask
endclass


// SCOREBOARD
class scoreboard extends uvm_component;
  `uvm_component_utils(scoreboard)
  transaction last_rgb;
  uvm_analysis_imp #(transaction, scoreboard) rgb_imp;

  function new(input string path = "scoreboard", uvm_component parent = null);
    super.new(path, parent);
    rgb_imp = new("rgb_imp", this);
  endfunction

  function void write(transaction rgb);
    last_rgb = rgb;
    `uvm_info("SCO", $sformatf("RGB output: %b", rgb), UVM_LOW)
  endfunction
endclass


// AGENT
class agent extends uvm_agent;
  `uvm_component_utils(agent)

  driver    drv;
  uart_sequencer seq;

  function new(input string name = "agent", uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    drv = driver::type_id::create("driver", this);
    seq = uart_sequencer::type_id::create("sequencer", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(seq.seq_item_export);
  endfunction
endclass


// ENVIRONMENT
class env extends uvm_env;
  `uvm_component_utils(env)

  agent     agn;
  monitor    mon;
  scoreboard     sb;

  function new(input string name = "env", uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    agn   = agent::type_id::create("agent", this);
    mon = monitor::type_id::create("monitor", this);
    sb      = scoreboard::type_id::create("sb", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    mon.rgb_ap.connect(sb.rgb_imp);
  endfunction
endclass


// TEST
class test extends uvm_test;
  `uvm_component_utils(test)

  env m_env;
  generator gen;

  function new(input string name = "test", uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    m_env = env::type_id::create("m_env", this);
  endfunction

  task run_phase(uvm_phase phase);
    phase.raise_objection(this);

    gen = generator::type_id::create("seq");
    gen.start(m_env.agn.seq);

    #10000ns;
    phase.drop_objection(this);
  endtask
endclass


// TESTBENCH
module tb;
  // Interface
  vga_if vif();
  
  // Clocks
  initial begin
    vif.clk = 0;
    vif.clk_pixel = 0;
  end
  
  always #5 vif.clk = ~vif.clk;        // 100 MHz
  //always #20 vif.clk_pixel = ~vif.clk_pixel; // 25 MHz

  // DUT
  top dut (
    .clk(vif.clk),
    .rst(vif.rst),
    .uart_rx(vif.uart_rx),
    .hsync(vif.hsync),
    .vsync(vif.vsync),
    .rgb(vif.rgb),
    .pixel_x(vif.pixel_x),
    .pixel_y(vif.pixel_y),
    .clk_pixel(vif.clk_pixel)
  );
  
  initial begin
    vif.rst = 1;
    #20;
    vif.rst = 0;
  end
  
  initial begin
    $dumpfile("dump.vcd");
    $dumpvars;
  end

  // Connect UVM
  initial begin
    uvm_config_db#(virtual vga_if)::set(null, "*", "vif", vif);
    run_test("test");
  end

endmodule
*/