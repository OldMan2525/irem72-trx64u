// SPDX-License-Identifier: GPL-3.0-or-later
// S9: the Irem M72/M84 core's top, what cores/neogeo/layer2_neogeo.v wraps as `neo_top`: the M72 board (module m72 of MiSTer-devel/Arcade-IremM72_MiSTer e54dee5, prepared by synth/prep_src.py --ddr,
// behind rtl/irem_machine.sv) with its DDR2 bridge, frame writer, audio, pads, register block and BRAM loader, behind the host's layer-2 socket. It has the ports of neo_top (so layer2_irem72.v is
// layer2_neogeo.v with this module in its place: tools/gen_layer2.py) and no C64 part. The port list and the reset / hold / status plumbing follow cores/neogeo/trx/neo_top.v of TRX64U-MultiCore
// v0.3.6 (Alex/Jondalar) through cps_core.v of cps1-trx64u-dev; every sub-module is one of rtl/irem_*.
//
// Clocks: irem_clk (PLLE2 from cpu_clk) makes clk32 (the machine, the glue) and clk96 (the sprite walker, the board's request side). The register block and the controls are cpu_clk (the app's bus),
// the DDR2 sides of irem_mem and irem_pixw are ui_clk, the idle raster and the 60 Hz bit are sys_clk.
// Reset: ctrl[0] (reset 1: the app holds the machine while it writes DDR2, the BRAM regions, board_cfg, DIPs and the region bases), the app's machine reset and sys_rst put cps-style rst32 up (irem_clk);
// after it falls the bridge's caches sweep their tags (inval, 1024 clk32: mem_ready) and only then the machine leaves reset. So mem_ready (STATUS b4) comes up only AFTER the app released ctrl[0]:
// the app must release first and then wait (the CPS-1 port's first board run deadlocked the other way round).
// Pause (ctrl[1] or the host's halt): m72's pause_rq; the video keeps scanning, the audio is muted, `halted` follows after 256 clk32.
`timescale 1ns / 1ps
module irem_core (
    input  wire        sys_clk,                     // the host's C64 clock: only the answers and the idle raster
    input  wire        sys_rst,
    input  wire        cpu_clk,                     // the app's bus and the register block (100 MHz)
    input  wire        mclk,                        // audio
    input  wire        ui_clk,                      // the host's DDR2 user clock
    input  wire        ui_rst,
    input  wire        reset_req,                   // the app's machine reset (sys_clk)
    input  wire        halt_req,                    // the app's pause (sys_clk)
    output wire        halted,                      // sys_clk
    output wire        running,                     // out of reset, sys_clk

    input  wire        dma_req_tgl,                 // the host's window into a machine's ROM space: not used here, answered at once with nothing
    output wire        dma_done_tgl,
    output wire [7:0]  dma_rdata,
    output wire        win_port_use,
    output wire [15:0] win_port_addr,
    output wire        win_port_rom,
    output wire        win_port_we,
    output wire [7:0]  win_port_wdata,
    output wire [3:0]  pix_color,
    output wire [9:0]  pix_x,
    output wire [8:0]  pix_y,

    input  wire [4:0]  c64_joy1,
    input  wire [4:0]  c64_joy2,
    input  wire [63:0] c64_keys,

    output wire signed [23:0] audio_l,
    output wire signed [23:0] audio_r,

    input  wire        cw_we,
    input  wire        cw_re,
    input  wire [16:0] cw_addr,
    input  wire [7:0]  cw_wdata,
    output wire [7:0]  cw_rdata,
    output wire        cw_ack,
    output wire        cw_irq,
    output wire        px_we,
    output wire        px_re,
    input  wire [7:0]  px_rdata,
    input  wire        px_ev_vsync,
    input  wire        px_ev_flip,
    input  wire [31:0] build,
    input  wire [63:0] ddr_cal,
    input  wire        dbg_re,
    input  wire [11:0] dbg_addr,
    output wire [31:0] j_rdata,
    output wire        j_rvalid,

    // the host's general DDR2 port e_* (ui_clk)
    output wire [26:0] e_addr,
    output wire [2:0]  e_cmd,
    output wire        e_en,
    input  wire        e_rdy,
    output wire [127:0] e_wdf_data,
    output wire [15:0] e_wdf_mask,
    output wire        e_wdf_wren,
    input  wire        e_rd_valid,
    // the host's real-time DDR2 port c_* (ui_clk)
    output wire [26:0] c_addr,
    output wire [2:0]  c_cmd,
    output wire        c_en,
    input  wire        c_rdy,
    output wire [127:0] c_wdf_data,
    output wire [15:0] c_wdf_mask,
    output wire        c_wdf_wren,
    input  wire [127:0] c_rd_data,
    input  wire        c_rd_valid,
    // the 60 Hz bit for the A/V port's scan-out (notes/large-core-60hz-menu-recipe.md): the register VMODE through two flip-flops in sys_clk, the same bit the idle raster uses; top.v takes it into cpu_clk
    output wire        av_v60
);
    // ---------------------------------------------------------------- registers (cpu_clk)
    wire [7:0]  ctrl, board_cfg, aud_gain;
    wire [1:0]  video_timing;
    wire [15:0] dip_sw, app_pad1, app_pad2;
    wire [5:0]  gfx_en;
    wire        pad_swap, vmode60;
    wire [31:0] fb_base, fb_stride, cpu_base, spr_base, bga_base, bgb_base, smp_base;
    wire [9:0]  x0, y0;
    wire [7:0]  fb_latest, fb_seq;
    wire [15:0] fb_over, seen_cols, seen_lines;
    wire [511:0] st_cnt;
    wire        ldr_tgl;
    wire [19:0] ldr_saddr;
    wire [4:0]  ldr_scs;
    wire [7:0]  ldr_sdata;
    wire        ldr_idle, frame_tgl, pw_quiet, locked, rst32, clk32, clk96;
    wire        probe_snap, pw_line_tgl;
    wire [7:0]  probe_ra, probe_q;
    wire [2:0]  probe_done;

    (* ASYNC_REG = "TRUE" *) reg [1:0] rq_s = 2'b00, hl_s = 2'b00;
    always @(posedge cpu_clk) begin
        rq_s <= {rq_s[0], reset_req | sys_rst};
        hl_s <= {hl_s[0], halt_req};
    end
    wire rst_m = rq_s[1] | ctrl[0];
    reg  hold_q = 1'b0;
    always @(posedge cpu_clk) hold_q <= (hl_s[1] | ctrl[1]) & ~rst_m;       // a reset takes the hold away (the menu's Reset works while paused)

    // answers from the other clocks, in cpu_clk
    reg  mr = 1'b0;                                             // clk32: the bridge's tag sweep is over
    reg  hlt = 1'b0;                                            // clk32: the pause has been on for 256 clocks
    wire running32;
    (* ASYNC_REG = "TRUE" *) reg [2:0] fr_s = 3'b000;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ru_c = 2'b00, h32_c = 2'b00, lk_c = 2'b00, mr_c = 2'b00, pq_c = 2'b00, li_c = 2'b00;
    always @(posedge cpu_clk) begin
        fr_s <= {fr_s[1:0], frame_tgl};
        ru_c <= {ru_c[0], running32};
        h32_c <= {h32_c[0], hlt};
        lk_c <= {lk_c[0], locked};
        mr_c <= {mr_c[0], mr};
        pq_c <= {pq_c[0], pw_quiet};
        li_c <= {li_c[0], ldr_idle};
    end
    // docs/regs.md STATUS: b0 in reset, b1 held, b2 running, b3 PLL locked, b4 DDR2 bridge ready, b5 loader idle
    wire [7:0] status = {2'b00, li_c[1], mr_c[1], lk_c[1], ru_c[1], hold_q & h32_c[1], rst_m | ~ru_c[1]};

    irem_regs regs (
        .clk(cpu_clk), .we(cw_we), .re(cw_re), .addr(cw_addr), .wdata(cw_wdata), .rdata(cw_rdata), .ack(cw_ack), .irq(cw_irq),
        .build(build), .ddr_cal(ddr_cal),
        .px_we(px_we), .px_re(px_re), .px_rdata(px_rdata),
        .ev_vsync(px_ev_vsync), .ev_flip(px_ev_flip), .ev_frame(fr_s[2] ^ fr_s[1]),
        .ctrl(ctrl), .pad_swap(pad_swap), .vmode60(vmode60), .board_cfg(board_cfg), .video_timing(video_timing), .dip_sw(dip_sw), .aud_gain(aud_gain), .gfx_en(gfx_en),
        .pad1(app_pad1), .pad2(app_pad2), .fb_base(fb_base), .fb_stride(fb_stride),
        .cpu_base(cpu_base), .spr_base(spr_base), .bga_base(bga_base), .bgb_base(bgb_base), .smp_base(smp_base), .x0(x0), .y0(y0),
        .status(status), .fb_latest(fb_latest), .fb_seq(fb_seq), .fb_over(fb_over), .seen_cols(seen_cols), .seen_lines(seen_lines), .st_cnt(st_cnt),
        .probe_snap(probe_snap), .probe_ra(probe_ra), .probe_q(probe_q), .probe_done(probe_done),
        .ldr_tgl(ldr_tgl), .ldr_saddr(ldr_saddr), .ldr_scs(ldr_scs), .ldr_sdata(ldr_sdata)
    );

    // ---------------------------------------------------------------- the machine's clocks and reset
    irem_clk clkgen (.cpu_clk(cpu_clk), .ext_rst(rst_m), .clk32(clk32), .clk96(clk96), .locked(locked), .rst32(rst32), .rst96());

    // the bridge's tag sweep needs `inval` high for >= 2^SB (256 sprite sets) clocks, and the machine must stay in reset until it is over: rst32 plus 1024 clocks
    reg [10:0] mrc = 11'd0;
    wire       mem_quiet;
    always @(posedge clk32) begin
        if (rst32) begin mrc <= 11'd0; mr <= 1'b0; end
        else if (!mr) begin
            if (mrc != 11'd1023) mrc <= mrc + 11'd1;
            else if (mem_quiet) mr <= 1'b1;                     // S15b: and no read from before the reset is still on its way
        end
    end
    wire rst_req = rst32 | ~mr;                                 // the machine is being held
    reg  rst_game = 1'b1;
    always @(posedge clk32) rst_game <= rst_req;
    assign running32 = ~rst_game;

    // Pause: hold_q into clk32 -> m72 pause_rq; `hlt` after 256 clocks (a V30 bus cycle is far shorter), clears with the hold
    (* ASYNC_REG = "TRUE" *) reg [1:0] hd32 = 2'b00;
    reg [7:0] hcnt = 8'd0;
    always @(posedge clk32) begin
        hd32 <= {hd32[0], hold_q};
        if (!hd32[1]) begin hcnt <= 8'd0; hlt <= 1'b0; end
        else if (hcnt == 8'd255) hlt <= 1'b1;
        else hcnt <= hcnt + 8'd1;
    end

    // quasi static cpu_clk settings into clk32 (two samples agree)
    localparam [41:0] CFG_INIT = {8'h00, 2'd0, 16'hFFFF, 8'h10, 6'h3F, 2'b00};
    wire [7:0]  cfg_m, gain_m;
    wire [1:0]  vt_m, spare_m;
    wire [15:0] dip_m;
    wire [5:0]  gfx_m;
    irem_cfgsync #(.W(42), .INIT(CFG_INIT)) cfg (
        .clk(clk32), .d({board_cfg, video_timing, dip_sw, aud_gain, gfx_en, 2'b00}),
        .q({cfg_m, vt_m, dip_m, gain_m, gfx_m, spare_m})
    );
    wire [19:0] win_m;
    irem_cfgsync #(.W(20)) win (.clk(clk32), .d({x0, y0}), .q(win_m));

    // ---------------------------------------------------------------- the BRAM-region loader (sound ROM; samples_present; clk_bram = clk32)
    wire        bram_wr;
    wire [7:0]  bram_data;
    wire [19:0] bram_addr;
    wire [4:0]  bram_cs;
    irem_ldr ldr (.clk(clk32), .tgl(ldr_tgl), .s_addr(ldr_saddr), .s_cs(ldr_scs), .s_data(ldr_sdata),
                  .bram_wr(bram_wr), .bram_data(bram_data), .bram_addr(bram_addr), .bram_cs(bram_cs), .idle(ldr_idle));

    // ---------------------------------------------------------------- pads
    wire [3:0] p1_joy, p2_joy, p1_btn, p2_btn;
    wire [1:0] start_b, coin_b;
    wire       service;
    irem_pad pad (.clk(clk32), .joy1(c64_joy1), .joy2(c64_joy2), .keys(c64_keys), .swap(pad_swap), .app1(app_pad1), .app2(app_pad2),
                  .p1_joystick(p1_joy), .p2_joystick(p2_joy), .p1_buttons(p1_btn), .p2_buttons(p2_btn), .start_buttons(start_b), .coin(coin_b), .service(service));

    // ---------------------------------------------------------------- the machine
    wire        ce_pix, hblank, vblank;
    wire [7:0]  red, green, blue;
    wire [15:0] snd_l, snd_r;
    wire [24:0] s_cpu_addr, s_spr_addr, s_bg_addr, bg_hint_a0, bg_hint_a1;
    wire        s_cpu_req, s_cpu_rdy, s_spr_req, s_spr_rdy, s_bg_req, s_bg_rdy;
    wire [15:0] s_cpu_dout;
    wire [63:0] s_spr_dout;
    wire [31:0] s_bg_dout;
    wire [1:0]  bg_hint_v;
    wire [17:0] smp_addr;
    wire [7:0]  smp_data;
    wire        smp_busy;
    wire [90:0] dbg_tap;
    wire [31:0] dbg_csip;
    irem_machine machine (
        .dbg_tap(dbg_tap), .dbg_csip(dbg_csip),
        .clk32(clk32), .clk96(clk96), .reset_n(~rst_game), .ce_pix(ce_pix), .board_cfg(cfg_m), .video_timing(vt_m),
        .r(red), .g(green), .b(blue), .hblank(hblank), .vblank(vblank), .audio_l(snd_l), .audio_r(snd_r),
        .coin(coin_b), .start_buttons(start_b), .p1_joystick(p1_joy), .p2_joystick(p2_joy), .p1_buttons(p1_btn), .p2_buttons(p2_btn), .service(service),
        .dip_sw(dip_m), .pause_rq(hd32[1]),
        .sdr_sprite_addr(s_spr_addr), .sdr_sprite_dout(s_spr_dout), .sdr_sprite_req(s_spr_req), .sdr_sprite_rdy(s_spr_rdy),
        .sdr_bg_addr(s_bg_addr), .sdr_bg_dout(s_bg_dout), .sdr_bg_req(s_bg_req), .sdr_bg_rdy(s_bg_rdy),
        .sdr_bg_hint_v(bg_hint_v), .sdr_bg_hint_a0(bg_hint_a0), .sdr_bg_hint_a1(bg_hint_a1),
        .sdr_cpu_addr(s_cpu_addr), .sdr_cpu_dout(s_cpu_dout), .sdr_cpu_req(s_cpu_req), .sdr_cpu_rdy(s_cpu_rdy),
        .smp_addr(smp_addr), .smp_data(smp_data),
        .clk_bram(clk32), .bram_wr(bram_wr), .bram_data(bram_data), .bram_addr(bram_addr), .bram_cs(bram_cs),
        .en_layer_a(gfx_m[0]), .en_layer_b(gfx_m[1]), .en_sprites(gfx_m[2]), .en_layer_palette(1'b1), .en_sprite_palette(1'b1), .en_audio_filters(gfx_m[5])   // S16: the palettes are always on: GFX_EN b3 / b4 are ignored (the
        // app writes GFX_EN as the OR of its bound menu settings, so it wrote 0 there: a grey picture with m72's `palette off` debug path)
    );

    // ---------------------------------------------------------------- picture (frame buffer through e_*)
    wire         pw_en, pw_rdy;
    wire [26:0]  pw_addr;
    wire [127:0] pw_data;
    irem_pixw pixw (
        .sys_clk(clk32), .sys_rst(rst32), .dotst(ce_pix), .red(red), .green(green), .blue(blue), .lhbl(~hblank), .lvbl(~vblank), .x0(win_m[19:10]), .y0(win_m[9:0]),
        .line_tgl(pw_line_tgl), .quiet(pw_quiet), .frame_tgl(frame_tgl), .latest(fb_latest), .seq(fb_seq), .overruns(fb_over), .seen_cols(seen_cols[9:0]), .seen_lines(seen_lines[9:0]),
        .fb_base(fb_base), .fb_stride(fb_stride),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .pw_en(pw_en), .pw_addr(pw_addr), .pw_data(pw_data), .pw_rdy(pw_rdy)
    );
    assign seen_cols[15:10] = 6'd0;
    assign seen_lines[15:10] = 6'd0;

    // ---------------------------------------------------------------- sound
    irem_audio aud (.clk(clk32), .aud_l(snd_l), .aud_r(snd_r), .gain(gain_m), .mute(hd32[1] | rst_game), .mclk(mclk), .audio_l(audio_l), .audio_r(audio_r));

    // ---------------------------------------------------------------- memory: the machine's channels to the DDR2
    wire [4*32-1:0] st_hit, st_miss, st_wait;
    wire [4*16-1:0] st_wmax;
    wire [3*32-1:0] st_touch;
    wire [31:0] st_c_cmds, st_e_cmds;
    wire [7:0]  st_c_lat_max;
    irem_mem mem (
        .quiet(mem_quiet), .clk32(clk32), .clk96(clk96), .ui_clk(ui_clk), .ui_rst(ui_rst), .inval(rst_req),
        .cpu_base(cpu_base), .spr_base(spr_base), .bga_base(bga_base), .bgb_base(bgb_base), .smp_base(smp_base),
        .sdr_cpu_addr(s_cpu_addr), .sdr_cpu_req(s_cpu_req), .sdr_cpu_dout(s_cpu_dout), .sdr_cpu_rdy(s_cpu_rdy),
        .sdr_sprite_addr(s_spr_addr), .sdr_sprite_req(s_spr_req), .sdr_sprite_dout(s_spr_dout), .sdr_sprite_rdy(s_spr_rdy),
        .sdr_bg_addr(s_bg_addr), .sdr_bg_req(s_bg_req), .sdr_bg_dout(s_bg_dout), .sdr_bg_rdy(s_bg_rdy),
        .bg_hint_v(bg_hint_v), .bg_hint_a0(bg_hint_a0), .bg_hint_a1(bg_hint_a1),
        .smp_addr(smp_addr), .smp_data(smp_data), .smp_busy(smp_busy),
        .pw_en(pw_en), .pw_addr(pw_addr), .pw_data(pw_data), .pw_rdy(pw_rdy),
        .c_addr_o(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren),
        .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_rd_valid),
        .st_hit(st_hit), .st_miss(st_miss), .st_wait(st_wait), .st_wmax(st_wmax), .st_touch(st_touch),
        .st_c_cmds(st_c_cmds), .st_e_cmds(st_e_cmds), .st_c_lat_max(st_c_lat_max)
    );
    // ST_CNT 0x150 + 4 i (all read 0 unless irem_mem is built with STATS = 1; they cross clocks unsynchronised, as neo's st_* do):
    //  0 c_ commands, 1 e_ commands, 2 longest c_ read (ui clocks), 3 zero, 4-7 hits bg / spr / cpu / smp, 8-11 misses, 12-15 wait clocks (bg: dropped)
    assign st_cnt = {st_wait, st_miss, st_hit, 32'd0, 24'd0, st_c_lat_max, st_e_cmds, st_c_cmds};

    // ---------------------------------------------------------------- S13: observation (read only; docs/S13-debug.md)
    irem_probe probe (
        .cpu_clk(cpu_clk), .snap(probe_snap), .done(probe_done), .rd_addr(probe_ra), .rd_data(probe_q),
        .locked(locked), .rst_m(rst_m), .reset_req(reset_req | sys_rst), .halt_req(halt_req),
        .clk32(clk32), .rst32(rst32), .mr(mr), .rst_game(rst_game), .pause_rq(hd32[1]), .tap(dbg_tap), .csip(dbg_csip), .cfg(cfg_m), .dip(dip_m),
        .bg_req(s_bg_req), .smp_addr(smp_addr), .smp_busy(smp_busy), .vblank(vblank), .line_tgl(pw_line_tgl), .frame_tgl(frame_tgl),
        .bram_wr(bram_wr), .bram_addr(bram_addr), .bram_data(bram_data), .bram_cs(bram_cs),
        .clk96(clk96), .cpu_req(s_cpu_req), .cpu_rdy(s_cpu_rdy), .cpu_addr(s_cpu_addr[18:0]), .spr_req(s_spr_req), .spr_rdy(s_spr_rdy), .bg_rdy(s_bg_rdy),
        .ui_clk(ui_clk), .c_acc(c_en & c_rdy), .c_rdv(c_rd_valid), .e_rd_acc(e_en & e_rdy & (e_cmd == 3'b001)), .e_rdv(e_rd_valid), .e_wr_acc(e_en & e_rdy & (e_cmd == 3'b000))
    );

    // ---------------------------------------------------------------- the answers back in sys_clk
    (* ASYNC_REG = "TRUE" *) reg [1:0] ho_s = 2'b00, ru_s = 2'b00;
    always @(posedge sys_clk) begin
        ho_s <= {ho_s[0], hold_q & h32_c[1] & pq_c[1]};
        ru_s <= {ru_s[0], ru_c[1] & ~rst_m};
    end
    assign halted = ho_s[1];
    assign running = ru_s[1];
    // the host's window into a machine's ROM space is not used: a request is answered at once with nothing
    reg dn_q = 1'b0;
    always @(posedge cpu_clk) dn_q <= dma_req_tgl;
    assign dma_done_tgl = dn_q;
    assign dma_rdata = 8'd0;
    assign win_port_use = 1'b0;
    assign win_port_addr = 16'd0;
    assign win_port_rom = 1'b0;
    assign win_port_we = 1'b0;
    assign win_port_wdata = 8'd0;

    // ---------------------------------------------------------------- the idle raster and the A/V port's 60 Hz bit (the recipe's gateware half): not tied to the machine, never stops
    wire av_hs_u, av_vs_u;
    irem_raster raster (.sys_clk(sys_clk), .vmode60(vmode60), .pix_x(pix_x), .pix_y(pix_y), .av_hs(av_hs_u), .av_vs(av_vs_u), .av_v60(av_v60));
    assign pix_color = 4'd0;

    // ---------------------------------------------------------------- JTAG proof of life (trxdbg "trx 0 ..."), words:
    //  0 "IR72"  1 status  2 {fb_latest, fb_seq}  3 {c_lat_max}  4 c_ commands  5 e_ commands
    reg [31:0] jd;
    always @* begin
        case (dbg_addr[3:0])
            4'h0: jd = 32'h32375249;
            4'h1: jd = {24'd0, status};
            4'h2: jd = {16'd0, fb_latest, fb_seq};
            4'h3: jd = {24'd0, st_c_lat_max};
            4'h4: jd = st_c_cmds;
            4'h5: jd = st_e_cmds;
            default: jd = 32'd0;
        endcase
    end
    assign j_rdata = jd;
    assign j_rvalid = 1'b1;
endmodule
