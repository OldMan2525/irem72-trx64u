// S9 lint only (scripts/s9.sh check without ghdl): the port list of the former VHDL V30 (entity cpu, upstream 06fcfaf) as ghdl --synth prints it, outputs tied to 0. Never synthesised.
`timescale 1ns / 1ps
module cpu
  (input  clk,
   input  ce,
   input  ce_4x,
   input  reset,
   input  turbo,
   input  SLOWTIMING,
   input  [15:0] bus_dataread,
   input  irqrequest_in,
   input  [9:0] irqvector_in,
   input  load_savestate,
   input  [7:0] RegBus_Dout,
   input  sleep_savestate,
   input  [63:0] SSBUS_Din,
   input  [6:0] SSBUS_Adr,
   input  SSBUS_wren,
   input  SSBUS_rst,
   output cpu_idle,
   output cpu_halt,
   output cpu_irqrequest,
   output cpu_prefix,
   output bus_read,
   output bus_write,
   output [1:0] bus_be,
   output [19:0] bus_addr,
   output [15:0] bus_datawrite,
   output irqrequest_ack,
   output cpu_done,
   output [7:0] cpu_export_opcode,
   output [15:0] cpu_export_reg_cs,
   output [15:0] cpu_export_reg_ip,
   output [7:0] RegBus_Din,
   output [7:0] RegBus_Adr,
   output RegBus_wren,
   output RegBus_rden,
   output [63:0] SSBUS_Dout);
  assign cpu_idle = 0;
  assign cpu_halt = 0;
  assign cpu_irqrequest = 0;
  assign cpu_prefix = 0;
  assign bus_read = 0;
  assign bus_write = 0;
  assign bus_be = 0;
  assign bus_addr = 0;
  assign bus_datawrite = 0;
  assign irqrequest_ack = 0;
  assign cpu_done = 0;
  assign cpu_export_opcode = 0;
  assign cpu_export_reg_cs = 0;
  assign cpu_export_reg_ip = 0;
  assign RegBus_Din = 0;
  assign RegBus_Adr = 0;
  assign RegBus_wren = 0;
  assign RegBus_rden = 0;
  assign SSBUS_Dout = 0;
endmodule
