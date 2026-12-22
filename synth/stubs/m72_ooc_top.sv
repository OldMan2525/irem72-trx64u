// OOC top for the irem72 S0 feasibility synth, and the first draft of the machine boundary of the TRX core (S1 refines it).
// WHY a wrapper and not `-top m72`: m72 has an interface port (ddr_if.to_host ddr, the savestate DDR window) and two packed-struct / enum ports
// (board_cfg_t, video_timing_t). Vivado does not take interfaces on a top-level port; flat vectors are also what the TRX glue wants.
// Tied off here, as the decisions say: savestates (ss_*, ddr), hiscore (hs_*), the sim-only debug taps (dbg_v30_regs, sdr_cpu_code), the service button.
`timescale 1ns / 1ps
import m72_pkg::*;
module m72_ooc_top (
    input  wire         CLK_32M,
    input  wire         CLK_96M,
    input  wire         reset_n,
    output wire         ce_pix,
    input  wire [7:0]   board_cfg,        // {3'b0, m84, main_mculatch, memory_map[2:0]}
    input  wire [1:0]   video_timing,     // 0 55 Hz (native), 1 50 Hz, 2 57 Hz, 3 60 Hz  (m72_pkg video_timing_t)
    output wire [7:0]   R, G, B,
    output wire         HSync, VSync, HBlank, VBlank,
    output wire [15:0]  AUDIO_L, AUDIO_R,
    input  wire [1:0]   coin,             // active LOW
    input  wire [1:0]   start_buttons,    // active LOW
    input  wire [3:0]   p1_joystick,      // active LOW {up, down, left, right}
    input  wire [3:0]   p2_joystick,
    input  wire [3:0]   p1_buttons,       // active LOW {a, b, x, y} (button 1, 2, 3, 4)
    input  wire [3:0]   p2_buttons,
    input  wire [15:0]  dip_sw,           // {dip1, dip0}, 1 = switch off (the emu passes ~dip_sw)
    input  wire         pause_rq,
    // SDRAM channels (the DDR2 bridge replaces them)
    output wire [24:0]  sdr_sprite_addr,
    input  wire [63:0]  sdr_sprite_dout,
    output wire         sdr_sprite_req,
    input  wire         sdr_sprite_rdy,
    output wire [24:0]  sdr_bg_addr,
    input  wire [31:0]  sdr_bg_dout,
    output wire         sdr_bg_req,
    input  wire         sdr_bg_rdy,
    output wire [24:0]  sdr_cpu_addr,
    input  wire [15:0]  sdr_cpu_dout,
    output wire [15:0]  sdr_cpu_din,
    output wire         sdr_cpu_req,
    output wire         sdr_cpu_mem_rq,
    input  wire         sdr_cpu_rdy,
    output wire [1:0]   sdr_cpu_wr_sel,
    // BRAM-region loader bus (MCU program, samples, offsets, protection, sound ROM)
    input  wire         clk_bram,
    input  wire         bram_wr,
    input  wire [7:0]   bram_data,
    input  wire [19:0]  bram_addr,
    input  wire [4:0]   bram_cs,
    // debug / layer switches
    input  wire         en_layer_a, en_layer_b, en_sprites, en_layer_palette, en_sprite_palette, en_audio_filters,
    input  wire         sprite_freeze
);
    ddr_if ddr();                        // savestate DDR window: tied idle inside save_state_data (synth/stubs/ssbus_stub.sv)
    wire [223:0] dbg_v30_regs_nc;
    wire         sdr_cpu_code_nc, hs_ready_nc;
    wire [7:0]   hs_out_nc;
    wire [3:0]   ss_state_nc;

    m72 m72 (
        .CLK_32M(CLK_32M), .CLK_96M(CLK_96M), .reset_n(reset_n), .ce_pix(ce_pix),
        .board_cfg(board_cfg_t'(board_cfg)), .z80_reset_n(1'b1),
        .R(R), .G(G), .B(B), .HSync(HSync), .VSync(VSync), .HBlank(HBlank), .VBlank(VBlank),
        .AUDIO_L(AUDIO_L), .AUDIO_R(AUDIO_R),
        .coin(coin), .start_buttons(start_buttons),
        .p1_joystick(p1_joystick), .p2_joystick(p2_joystick), .p1_buttons(p1_buttons), .p2_buttons(p2_buttons),
        .service_button(1'b0), .dip_sw(dip_sw), .pause_rq(pause_rq),
        .ddr(ddr), .ss_index(2'd0), .ss_do_save(1'b0), .ss_do_restore(1'b0), .ss_state_out(ss_state_nc),
        .sdr_sprite_addr(sdr_sprite_addr), .sdr_sprite_dout(sdr_sprite_dout), .sdr_sprite_req(sdr_sprite_req), .sdr_sprite_rdy(sdr_sprite_rdy),
        .sdr_bg_addr(sdr_bg_addr), .sdr_bg_dout(sdr_bg_dout), .sdr_bg_req(sdr_bg_req), .sdr_bg_rdy(sdr_bg_rdy),
        .sdr_cpu_addr(sdr_cpu_addr), .sdr_cpu_dout(sdr_cpu_dout), .sdr_cpu_din(sdr_cpu_din), .sdr_cpu_req(sdr_cpu_req),
        .sdr_cpu_mem_rq(sdr_cpu_mem_rq), .sdr_cpu_rdy(sdr_cpu_rdy), .sdr_cpu_wr_sel(sdr_cpu_wr_sel),
        .hs_address(17'd0), .hs_data_out(hs_out_nc), .hs_data_ready(hs_ready_nc), .hs_data_in(8'd0), .hs_read_enable(1'b0), .hs_write_enable(1'b0),
        .clk_bram(clk_bram), .bram_wr(bram_wr), .bram_data(bram_data), .bram_addr(bram_addr), .bram_cs(bram_cs),
        .en_layer_a(en_layer_a), .en_layer_b(en_layer_b), .en_sprites(en_sprites), .en_layer_palette(en_layer_palette),
        .en_sprite_palette(en_sprite_palette), .en_audio_filters(en_audio_filters),
        .sprite_freeze(sprite_freeze), .video_timing(video_timing_t'(video_timing)),
        .dbg_v30_regs(dbg_v30_regs_nc), .sdr_cpu_code(sdr_cpu_code_nc)
    );
endmodule
