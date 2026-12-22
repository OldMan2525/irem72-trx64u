// SPDX-License-Identifier: GPL-2.0-or-later
// S9: the M72 board (module m72 of Arcade-IremM72_MiSTer e54dee5, the tree of synth/prep_src.py --ddr) behind flat ports, for irem_core.v. SystemVerilog because m72 has an interface port (ddr_if, the
// savestate DDR window: tied idle in synth/stubs/ssbus_stub.sv) and struct / enum ports. Derived from synth/stubs/m72_ooc_top.sv of this repository (the measured boundary) with the --ddr ports
// (look-ahead hints, sample channel). Parameters: HAS_MCU = 0 (no i8751 / HLE: LUT budget, docs/S2-fit.md), LPF_SIMPLE = 1 (one-pole audio filters). Tied off: savestates, hiscore, debug taps,
// sprite_freeze, z80_reset_n (not used by m72).
`timescale 1ns / 1ps
module irem_machine
    import m72_pkg::*;
(
    input  wire        clk32,
    input  wire        clk96,
    input  wire        reset_n,
    output wire        ce_pix,
    input  wire [7:0]  board_cfg,
    input  wire [1:0]  video_timing,      // m72_pkg video_timing_t: 0 native 55 Hz, 1 50 Hz (2 / 3 change only the sound enables without the upstream PLL: not offered)
    output wire [7:0]  r, g, b,
    output wire        hblank, vblank,
    output wire [15:0] audio_l, audio_r,
    input  wire [1:0]  coin,              // active low
    input  wire [1:0]  start_buttons,     // active low
    input  wire [3:0]  p1_joystick, p2_joystick, p1_buttons, p2_buttons,
    input  wire        service,           // active high
    input  wire [15:0] dip_sw,            // active low
    input  wire        pause_rq,
    output wire [24:0] sdr_sprite_addr,  input wire [63:0] sdr_sprite_dout, output wire sdr_sprite_req, input wire sdr_sprite_rdy,
    output wire [24:0] sdr_bg_addr,      input wire [31:0] sdr_bg_dout,     output wire sdr_bg_req,     input wire sdr_bg_rdy,
    output wire [1:0]  sdr_bg_hint_v,
    output wire [24:0] sdr_bg_hint_a0, sdr_bg_hint_a1,
    output wire [24:0] sdr_cpu_addr,     input wire [15:0] sdr_cpu_dout,    output wire sdr_cpu_req,    input wire sdr_cpu_rdy,
    output wire [17:0] smp_addr,         input wire [7:0] smp_data,
    input  wire        clk_bram,
    input  wire        bram_wr,
    input  wire [7:0]  bram_data,
    input  wire [19:0] bram_addr,
    input  wire [4:0]  bram_cs,
    input  wire        en_layer_a, en_layer_b, en_sprites, en_layer_palette, en_sprite_palette, en_audio_filters,
    // S13 observation, clk32 (layout: synth/prep_src.py --ddr, decoded by irem_probe.v)
    output wire [90:0] dbg_tap,
    output wire [31:0] dbg_csip
);
    ddr_if ddr();
    wire [223:0] dbg_v30_regs;                // only {CS, IP} driven (v30_vhdl_bus.sv)
    assign dbg_csip = dbg_v30_regs[31:0];
    wire         sdr_cpu_code_nc, hs_ready_nc, sdr_cpu_mem_rq_nc, hsync_nc, vsync_nc;
    wire [7:0]   hs_out_nc;
    wire [3:0]   ss_state_nc;
    wire [15:0]  sdr_cpu_din_nc;              // ROM space is read only here (irem_mem ignores the write selects)
    wire [1:0]   sdr_cpu_wr_sel_nc;

    m72 #(.HAS_MCU(1'b0), .LPF_SIMPLE(1'b1)) m72 (
        .CLK_32M(clk32), .CLK_96M(clk96), .reset_n(reset_n), .ce_pix(ce_pix),
        .board_cfg(board_cfg_t'(board_cfg)), .z80_reset_n(1'b1),
        .R(r), .G(g), .B(b), .HSync(hsync_nc), .VSync(vsync_nc), .HBlank(hblank), .VBlank(vblank),
        .AUDIO_L(audio_l), .AUDIO_R(audio_r),
        .coin(coin), .start_buttons(start_buttons),
        .p1_joystick(p1_joystick), .p2_joystick(p2_joystick), .p1_buttons(p1_buttons), .p2_buttons(p2_buttons),
        .service_button(service), .dip_sw(dip_sw), .pause_rq(pause_rq),
        .ddr(ddr), .ss_index(2'd0), .ss_do_save(1'b0), .ss_do_restore(1'b0), .ss_state_out(ss_state_nc),
        .sdr_sprite_addr(sdr_sprite_addr), .sdr_sprite_dout(sdr_sprite_dout), .sdr_sprite_req(sdr_sprite_req), .sdr_sprite_rdy(sdr_sprite_rdy),
        .sdr_bg_addr(sdr_bg_addr), .sdr_bg_dout(sdr_bg_dout), .sdr_bg_req(sdr_bg_req), .sdr_bg_rdy(sdr_bg_rdy),
        .sdr_bg_hint_v(sdr_bg_hint_v), .sdr_bg_hint_a0(sdr_bg_hint_a0), .sdr_bg_hint_a1(sdr_bg_hint_a1),
        .smp_addr(smp_addr), .smp_data(smp_data),
        .sdr_cpu_addr(sdr_cpu_addr), .sdr_cpu_dout(sdr_cpu_dout), .sdr_cpu_din(sdr_cpu_din_nc), .sdr_cpu_req(sdr_cpu_req),
        .sdr_cpu_mem_rq(sdr_cpu_mem_rq_nc), .sdr_cpu_rdy(sdr_cpu_rdy), .sdr_cpu_wr_sel(sdr_cpu_wr_sel_nc),
        .hs_address(17'd0), .hs_data_out(hs_out_nc), .hs_data_ready(hs_ready_nc), .hs_data_in(8'd0), .hs_read_enable(1'b0), .hs_write_enable(1'b0),
        .clk_bram(clk_bram), .bram_wr(bram_wr), .bram_data(bram_data), .bram_addr(bram_addr), .bram_cs(bram_cs),
        .en_layer_a(en_layer_a), .en_layer_b(en_layer_b), .en_sprites(en_sprites), .en_layer_palette(en_layer_palette),
        .en_sprite_palette(en_sprite_palette), .en_audio_filters(en_audio_filters),
        .sprite_freeze(1'b0), .video_timing(video_timing_t'(video_timing)),
        .dbg_v30_regs(dbg_v30_regs), .dbg_tap(dbg_tap), .sdr_cpu_code(sdr_cpu_code_nc)
    );
endmodule
