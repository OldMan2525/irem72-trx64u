// SPDX-License-Identifier: GPL-3.0-or-later
// S3 bench: irem_mem against the host's two-port DDR2 model (cores/neogeo/sim/neo_ddr2.v of TRX64U-MultiCore v0.3.6, latency 22..52 ui clocks = 293..693 ns by default, +FAST = ideal),
// with traffic generators that reproduce the bus patterns of the M72 board (docs/S0-analysis.md section c, the code of Arcade-IremM72_MiSTer e54dee5):
//   bg     the REAL board_b_d_sdram.sv of upstream (A before B, one request open, req on clk32, rdy sampled on clk96) driven by two tile engines: per tile (8 pixels = 32 clk32)
//          one request per layer at SH[2:0] == 1, the data is due 6 pixels later (the deadline, DEAD clk32); plus the look-ahead hints for the tile two tiles ahead (HINTS = 1)
//          at the same instant (what board_b_d_layer's look-ahead emits, bench sim/mem/tb_layer_la.sv checks that RTL). 64 tiles x 2 layers per line, scroll per frame,
//          optional per-line scroll of layer B (HPAR), tile pool POOL codes per layer, BLANK % blank tiles, random V flips.
//   spr    the walker of sprite.sv (same states, clk96, one 64 bit request open, wait for rdy, line buffer drain 16 clk96 per strip), 128 slots per line, objects with width 1/2/4/8
//          strips, objects shared art pools, line deadline = the line time (an object not reached is lost; lost slots counted)
//   cpu    the V30 bus: one ROM access per bus cycle (16 clk32, the worst case: every bus cycle is a ROM access), code runs with branches, table reads; m72.v's toggle handshake
//          copied; speed = ideal time / (ideal time + stall time)
//   smp    the sample pointer: a byte read every SPGAP us (random), +1 per read, a seek every 64 reads followed by a read SEEKGAP us later; the byte must be there (smp_busy = 0)
//   pw     the frame writer: 48 writes of 128 bit per line to the frame buffer region, checked in the DDR2 after the run
// Every read is checked against the backing image (pseudo-random words, no game data). Parameters (-G): FILL_*, SB_*, HINTS, M84, LINE, STATS; plusargs: FRAMES WARM POOL OBJN BIG SPGAP SEEKGAP
// HPAR BLANK FAST LATMIN LATRND.
`timescale 1ns / 1ps
module tb_irem_mem;
    parameter FILL_SP = 2, FILL_CPU = 2, FILL_SMP = 2;
    parameter SB_SP = 8, SB_CPU = 7, CPU_TOUCH = 1, PF_MAX = 2, NE_BG = 16;
    parameter HINTS = 1;
    parameter HLEAD = 4;                        // the look-ahead distance in tiles
    parameter M84 = 0;
    parameter LINE = 2048;                      // clk32 per line (2048 = 55 Hz native, 1878 = 60 Hz by enables)
    parameter STATS = 1;
    parameter REAL = 0;                         // 1: the two BG layers are the real board_b_d_layer (prep_src --ddr tree, hints and demands) instead of the tile engines
    // bg deadline: clk32 from the layer's request pulse (CE_PIX of SH[2:0] == 1 plus 2) to the rdy pulse: the shifter loads 6 pixels after that CE_PIX, rom_data is latched one clock after rdy
    localparam DEAD = (6 * LINE) / 512 - 3;     // 21 at 2048 clk32 per line (4 per pixel), 19 at 1878 (3.67 per pixel)
    localparam NLINES = 284;
    localparam [31:0] B = 32'h0100_0000;        // DDR2 model base
    localparam [31:0] CPU_O = 32'h000000, SPR_O = 32'h100000, BGA_O = 32'h200000, BGB_O = 32'h400000, SMP_O = 32'h600000, FB_O = 32'h700000;
    integer FRAMES = 3, WARM = 1, POOL = 512, OBJN = 100, BIG = 0, SPGAP = 20, SEEKGAP = 4, HPAR = 0, BLANK = 30, SCROLL = 0;

    // ---- clocks: clk32 and clk96 from the same instants (a PLL: 96 MHz = 3 x 32 MHz, edges aligned), ui_clk 75 MHz asynchronous
    reg clk32 = 1'b0, clk96 = 1'b0, ui = 1'b0, ui_rst = 1'b1, inval = 1'b1;
    initial forever begin
        clk32 = 1; clk96 = 1; #5.208; clk96 = 0; #5.209; clk96 = 1; #5.208; clk32 = 0; clk96 = 0; #5.209; clk96 = 1; #5.208; clk96 = 0; #5.209;
    end
    always #6.6667 ui = ~ui;

    // ---- DDR2
    wire [26:0] c_addr, e_addr; wire [2:0] c_cmd, e_cmd; wire c_en, e_en, c_rdy, e_rdy;
    wire [127:0] c_wdf_data, e_wdf_data, rd_data; wire [15:0] c_wdf_mask, e_wdf_mask; wire c_wdf_wren, e_wdf_wren, c_rd_valid, e_rd_valid;
    neo_ddr2 #(.BASE(B)) ddr (.ui_clk(ui), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data),
        .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_rd_valid(c_rd_valid), .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy),
        .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_rd_valid), .rd_data(rd_data));

    // ---- the image: word i of the backing store is h32(i)
    function [31:0] h32; input [31:0] x; reg [31:0] y; begin y = x * 32'h9E3779B1; y = y ^ (y >> 16); y = y * 32'h85EBCA6B; y = y ^ (y >> 13); h32 = y; end endfunction
    function [31:0] w32f; input [31:0] pa; begin w32f = h32({2'b00, pa[31:2]}); end endfunction
    function [15:0] w16f; input [31:0] pa; reg [31:0] w; begin w = w32f(pa); w16f = pa[1] ? w[31:16] : w[15:0]; end endfunction
    function [7:0]  w8f;  input [31:0] pa; reg [31:0] w; begin w = w32f(pa); w8f = w >> (8 * pa[1:0]); end endfunction
    function [127:0] w128f; input [31:0] pa; begin w128f = {w32f(pa + 12), w32f(pa + 8), w32f(pa + 4), w32f(pa)}; end endfunction

    // ---- the DUT
    wire [24:0] sdr_cpu_addr_w; wire sdr_cpu_req_w; wire [15:0] sdr_cpu_dout; wire sdr_cpu_rdy;
    wire [24:0] sdr_sprite_addr; wire sdr_sprite_req; wire [63:0] sdr_sprite_dout; wire sdr_sprite_rdy;
    wire [24:0] sdr_bg_addr; wire sdr_bg_req; wire [31:0] sdr_bg_dout; wire sdr_bg_rdy;
    reg [1:0] hint_g = 2'b00; reg [24:0] hint_a0_g = 25'd0, hint_a1_g = 25'd0;
    wire [1:0] hint_v = REAL ? {lay_hv_b, lay_hv_a} : hint_g;
    wire [24:0] hint_a0 = REAL ? (25'h1000000 | lay_ha_a) : hint_a0_g;
    wire [24:0] hint_a1 = REAL ? ((M84[0] ? 25'h1000000 : 25'h200000) | lay_ha_b) : hint_a1_g;
    reg [17:0] smp_addr = 18'd0; wire [7:0] smp_data; wire smp_busy;
    reg pw_en = 1'b0; reg [26:0] pw_addr = 27'd0; reg [127:0] pw_data = 128'd0; wire pw_rdy;
    wire [4*32-1:0] st_hit, st_miss, st_wait; wire [4*16-1:0] st_wmax; wire [3*32-1:0] st_touch;
    wire [31:0] st_c_cmds, st_e_cmds; wire [7:0] st_c_lat_max;
    irem_mem #(.FILL_SP(FILL_SP), .FILL_CPU(FILL_CPU), .FILL_SMP(FILL_SMP), .PF_MAX(PF_MAX), .NE_BG(NE_BG), .SB_SP(SB_SP), .SB_CPU(SB_CPU),
               .CPU_TOUCH(CPU_TOUCH), .STATS(STATS)) dut (
        .clk32(clk32), .clk96(clk96), .ui_clk(ui), .ui_rst(ui_rst), .inval(inval),
        .cpu_base(B + CPU_O), .spr_base(B + SPR_O), .bga_base(B + BGA_O), .bgb_base(B + BGB_O), .smp_base(B + SMP_O),
        .sdr_cpu_addr(sdr_cpu_addr_w), .sdr_cpu_req(sdr_cpu_req_w), .sdr_cpu_dout(sdr_cpu_dout), .sdr_cpu_rdy(sdr_cpu_rdy),
        .sdr_sprite_addr(sdr_sprite_addr), .sdr_sprite_req(sdr_sprite_req), .sdr_sprite_dout(sdr_sprite_dout), .sdr_sprite_rdy(sdr_sprite_rdy),
        .sdr_bg_addr(sdr_bg_addr), .sdr_bg_req(sdr_bg_req), .sdr_bg_dout(sdr_bg_dout), .sdr_bg_rdy(sdr_bg_rdy),
        .bg_hint_v(hint_v), .bg_hint_a0(hint_a0), .bg_hint_a1(hint_a1),
        .smp_addr(smp_addr), .smp_data(smp_data), .smp_busy(smp_busy),
        .pw_en(pw_en), .pw_addr(pw_addr), .pw_data(pw_data), .pw_rdy(pw_rdy),
        .c_addr_o(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren),
        .c_rd_data(rd_data), .c_rd_valid(c_rd_valid),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_rd_valid),
        .st_hit(st_hit), .st_miss(st_miss), .st_wait(st_wait), .st_wmax(st_wmax), .st_touch(st_touch),
        .st_c_cmds(st_c_cmds), .st_e_cmds(st_e_cmds), .st_c_lat_max(st_c_lat_max));

    // ---- frame / line clock
    reg run = 1'b0, meas = 1'b0;
    integer lclk = 0, line = 0, frame = 0;
    always @(posedge clk32) if (run) begin
        lclk <= lclk + 1;
        if (lclk == LINE - 1) begin
            lclk <= 0; line <= (line == NLINES - 1) ? 0 : line + 1;
            if (line == NLINES - 1) frame <= frame + 1;
        end
    end
    integer errs = 0;
    integer seed = 4711;
    function integer rnd; input integer m; begin rnd = {$random(seed)} % m; end endfunction

    // ================================================================ BG engines + the real board_b_d_sdram
    wire [20:0] addr_a_w, addr_b_w; wire req_a_w, req_b_w;
    reg  [20:0] addr_a_g = 21'd0, addr_b_g = 21'd0; reg req_a_g = 1'b0, req_b_g = 1'b0;
    wire [20:0] lay_addr_a, lay_addr_b; wire lay_req_a, lay_req_b, lay_hv_a, lay_hv_b; wire [20:0] lay_ha_a, lay_ha_b;
    wire [20:0] addr_a = REAL ? lay_addr_a : addr_a_g, addr_b = REAL ? lay_addr_b : addr_b_g;
    wire req_a = REAL ? lay_req_a : req_a_g, req_b = REAL ? lay_req_b : req_b_g;
    wire [31:0] data_a, data_b; wire rdy_a, rdy_b;
    board_b_d_sdram u_bgs (.clk(clk32), .clk_ram(clk96), .m84(M84[0]), .addr_a(addr_a), .data_a(data_a), .req_a(req_a), .rdy_a(rdy_a), .addr_b(addr_b), .data_b(data_b), .req_b(req_b), .rdy_b(rdy_b),
                           .sdr_addr(sdr_bg_addr), .sdr_data(sdr_bg_dout), .sdr_req(sdr_bg_req), .sdr_rdy(sdr_bg_rdy));
    // the tile maps
    function [15:0] tcode; input integer l; input integer r; input integer c; reg [31:0] h; begin
        h = h32(l * 7919 + r * 131 + c * 977 + 12345);
        if ((h % 100) < BLANK) tcode = 16'd0; else tcode = (l ? 16'd2048 : 16'd0) + (h32(h) % POOL);
    end endfunction
    function integer hscr; input integer l; input integer fr; input integer ln; begin hscr = fr * (l + 2) * 3 + ((l == 1) ? (ln * HPAR) / 16 : 0); end endfunction
    function integer vscr; input integer l; input integer fr; begin vscr = fr * (l + 1) * 2; end endfunction
    // the byte address the layer asks for (relative to the region) of tile slot t (0..63) on `ln`
    function [20:0] toff; input integer l; input integer t; input integer ln; input integer fr; input integer hln; integer sv, r, c; reg [31:0] h; reg [2:0] rv; reg vflip; begin
        sv = ln + vscr(l, fr); r = (sv >> 3) & 63; c = (t + (hscr(l, fr, hln) >> 3)) & 63;   // hln: the line whose horizontal scroll the layer has at hand
        h = h32(l * 7919 + r * 131 + c * 977 + 12345);
        vflip = (h32(h + 5) & 7) == 0;
        rv = sv[2:0] ^ {3{vflip}};
        toff = {tcode(l, r, c), rv, 2'b00};
    end endfunction
    function [24:0] bgaddr; input integer l; input [20:0] off; begin
        bgaddr = (l == 0 || M84) ? (25'h1000000 | off) : (25'h200000 | off);
    end endfunction
    function [31:0] bgpa; input integer l; input [20:0] off; begin bgpa = ((l == 0 || M84) ? BGA_O : BGB_O) + off; end endfunction


    integer loads = 0, stale = 0;
    integer px = 0;
    integer hint_seen [bit [24:0]]; integer lt_nohint = 0, lt_hint = 0, lt_hint_age = 0, lt_h_a = 0;
    always @(posedge clk32) begin if (hint_v[0]) hint_seen[hint_a0 & ~25'hF] = bg_now; end
    reg ce = 1'b0;
    reg [1:0] do_rom = 2'b00;
    integer ta, tb;
    reg [20:0] off_a, off_b;
    integer bg_now = 0;
    integer bg_reads = 0, bg_late = 0, bg_latemax = 0, bg_lat_sum = 0, bg_late_lines = 0;
    reg late_line = 1'b0;
    // requests in flight per layer: board_b_d_sdram serves one and holds one more (req_x_2); a third is dropped by the board (counted: `drops`, a hardware failure of the picture)
    reg [20:0] exp_a [0:1], exp_b [0:1];  integer t0_a [0:1], t0_b [0:1], sl_a [0:1], sl_b [0:1];  integer na = 0, nb = 0;
    integer slot_a = 0, slot_b = 0, line_a = 0, bg_late_blank = 0, cur_slot = 0;
    integer drops_vis = 0, drops = 0, lat_h [0:63], late_ln [0:511], late_t [0:63];
    initial for (k = 0; k < 512; k = k + 1) late_ln[k] = 0;
    initial for (k = 0; k < 64; k = k + 1) late_t[k] = 0;
    initial for (k = 0; k < 64; k = k + 1) lat_h[k] = 0;
    always @(posedge clk32) begin
        bg_now <= bg_now + 1;
        req_a_g <= 1'b0; req_b_g <= 1'b0; hint_g <= 2'b00;
        ce <= 1'b0;
        if (run) begin
            // the pixel enable: pixel k = (lclk * 512) / LINE, 512 per line, evenly spread (3 or 4 clk32 apart)
            px <= (lclk * 512) / LINE;
            if ((lclk * 512) / LINE != px || lclk == 0) ce <= 1'b1;
            if (ce && (px & 7) == 1) do_rom <= 2'b01; else do_rom <= {do_rom[0], 1'b0};
            // request: two clocks after the CE_PIX with SH[2:0] == 1 (COD latched, then sdr_addr / sdr_req registered)
            if (do_rom[0]) begin
                ta = (px >> 3);
                off_a = toff(0, ta, line, frame, line); off_b = toff(1, ta, line, frame, line);
                addr_a_g <= off_a; req_a_g <= 1'b1; addr_b_g <= off_b; req_b_g <= 1'b1;
                if (!REAL) cur_slot <= ta & 63;
                if (HINTS) begin
                    off_a = toff(0, (ta + HLEAD) & 63, line + ((ta + HLEAD) >= 64), frame, line); off_b = toff(1, (ta + HLEAD) & 63, line + ((ta + HLEAD) >= 64), frame, line);   // the last tiles of a line hint the first tiles of the next (row + 1), as the layer does
                    hint_g <= 2'b11; hint_a0_g <= bgaddr(0, off_a); hint_a1_g <= bgaddr(1, off_b);
                end
            end
        end
        // the board takes a request only while its holding flag req_x_2 is free (upstream: `if (req_a & ~req_a_2)`): mirror that
        if (req_a) begin
            if (u_bgs.req_a_2) begin if (meas) begin drops = drops + 1; if (cur_slot >= 8 && cur_slot < 56) drops_vis = drops_vis + 1; if (dbg == -7 && cur_slot >= 8 && cur_slot < 56) $display("VDROP A slot %0d line %0d t=%0d", cur_slot, line, bg_now); end end
            else begin exp_a[na] = addr_a; t0_a[na] = bg_now; sl_a[na] = cur_slot; na = na + 1; end
        end
        if (req_b) begin
            if (u_bgs.req_b_2) begin if (meas) begin drops = drops + 1; if (cur_slot >= 8 && cur_slot < 56) begin drops_vis = drops_vis + 1; if (dbg == -7) $display("VDROP B slot %0d line %0d t=%0d", cur_slot, line, bg_now); end end end
            else begin exp_b[nb] = addr_b; t0_b[nb] = bg_now; sl_b[nb] = cur_slot; nb = nb + 1; end
        end
        // answers
        if (rdy_a && na > 0) begin
            slot_a = sl_a[0];
            if (data_a !== w32f(bgpa(0, exp_a[0]))) begin errs = errs + 1; if (errs < 10) $display("ERR bg A %h got %h want %h", exp_a[0], data_a, w32f(bgpa(0, exp_a[0]))); end
            if (meas) begin bg_reads <= bg_reads + 1; bg_lat_sum <= bg_lat_sum + (bg_now - t0_a[0]); if (bg_now - t0_a[0] > bg_latemax) bg_latemax <= bg_now - t0_a[0];
                            lat_h[(bg_now - t0_a[0] > 63) ? 63 : bg_now - t0_a[0]] <= lat_h[(bg_now - t0_a[0] > 63) ? 63 : bg_now - t0_a[0]] + 1;
                            if (bg_now - t0_a[0] > DEAD) begin if (sl_a[0] >= 8 && sl_a[0] < 56) begin if (hint_seen.exists(bgaddr(0, exp_a[0]) & ~25'hF)) begin lt_hint = lt_hint + 1; lt_hint_age = lt_hint_age + (t0_a[0] - hint_seen[bgaddr(0, exp_a[0]) & ~25'hF]); end else lt_nohint = lt_nohint + 1; if (dbg == -5 && bg_late < 60) $display("LATEA t=%0d lat %0d slot %0d line %0d addr %h hinted %0d", bg_now, bg_now - t0_a[0], sl_a[0], line, exp_a[0], hint_seen.exists(bgaddr(0, exp_a[0]) & ~25'hF)); bg_late <= bg_late + 1; late_line <= 1'b1; late_ln[line] <= late_ln[line] + 1; late_t[sl_a[0]] <= late_t[sl_a[0]] + 1; end else bg_late_blank <= bg_late_blank + 1; end end
            exp_a[0] = exp_a[1]; t0_a[0] = t0_a[1]; sl_a[0] = sl_a[1]; na = na - 1;
        end
        if (rdy_b && nb > 0) begin
            slot_b = sl_b[0];
            if (data_b !== w32f(bgpa(1, exp_b[0]))) begin errs = errs + 1; if (errs < 10) $display("ERR bg B %h got %h want %h", exp_b[0], data_b, w32f(bgpa(1, exp_b[0]))); end
            if (meas) begin bg_reads <= bg_reads + 1; bg_lat_sum <= bg_lat_sum + (bg_now - t0_b[0]); if (bg_now - t0_b[0] > bg_latemax) bg_latemax <= bg_now - t0_b[0];
                            lat_h[(bg_now - t0_b[0] > 63) ? 63 : bg_now - t0_b[0]] <= lat_h[(bg_now - t0_b[0] > 63) ? 63 : bg_now - t0_b[0]] + 1;
                            if (bg_now - t0_b[0] > DEAD) begin if (sl_b[0] >= 8 && sl_b[0] < 56) begin bg_late <= bg_late + 1; late_line <= 1'b1; late_ln[line] <= late_ln[line] + 1; late_t[sl_b[0]] <= late_t[sl_b[0]] + 1; end else bg_late_blank <= bg_late_blank + 1; end end
            exp_b[0] = exp_b[1]; t0_b[0] = t0_b[1]; sl_b[0] = sl_b[1]; nb = nb - 1;
        end
        if (run && lclk == LINE - 1) begin late_line <= 1'b0; if (late_line && meas) bg_late_lines <= bg_late_lines + 1; end
    end


    // ---- REAL = 1: the real layers (static scroll, hashed tile RAM) drive the same nets
    ssbus_if ssa0(), ssa1(), ssa2(), ssa3(), ssa4(), ssb0(), ssb1(), ssb2(), ssb3(), ssb4();
    reg ly_vsck = 1'b0, ly_hsck_a = 1'b0, ly_hsck_b = 1'b0, ly_vsck_b = 1'b0, ly_hsck = 1'b0; reg [15:0] ly_io = 16'd0; reg [1:0] ly_be = 2'b00;
    wire [8:0] ly_he = px[8:0], ly_ve = line[8:0];
    wire [3:0] ly_biA, ly_biB, ly_coA, ly_coB; wire ly_c15a, ly_c8a, ly_c15b, ly_c8b; wire [15:0] ly_doA, ly_doB; wire ly_wrA, ly_wrB;
    generate if (REAL) begin : g_real
        board_b_d_layer #(.SS_IDX_RAM0(0), .LOOKAHEAD(1'b1), .LEAD(HLEAD)) lay_a (.CLK_32M(clk32), .CE_PIX(ce), .DIN(16'd0), .DOUT(ly_doA), .A(20'd0), .RD(1'b0), .WR(1'b0), .WR_WAIT(1'b0), .wr_ready(ly_wrA),
            .IO_DIN(ly_io), .IO_BE(ly_be), .VSCK(ly_vsck), .HSCK(ly_hsck_a), .NL(1'b0), .VE(ly_ve), .HE(ly_he), .BIT(ly_biA), .COL(ly_coA), .CP15(ly_c15a), .CP8(ly_c8a),
            .sdr_data(data_a), .sdr_addr(lay_addr_a), .sdr_req(lay_req_a), .sdr_rdy(rdy_a), .enabled(1'b1), .paused(1'b0), .m84(M84[0]), .hint_v(lay_hv_a), .hint_addr(lay_ha_a),
            .ssbus_ram0(ssa0), .ssbus_ram1(ssa1), .ssbus_ram2(ssa2), .ssbus_ram3(ssa3), .ssbus_regs(ssa4), .ss_restore(1'b0));
        board_b_d_layer #(.SS_IDX_RAM0(0), .LOOKAHEAD(1'b1), .LEAD(HLEAD)) lay_b (.CLK_32M(clk32), .CE_PIX(ce), .DIN(16'd0), .DOUT(ly_doB), .A(20'd0), .RD(1'b0), .WR(1'b0), .WR_WAIT(1'b0), .wr_ready(ly_wrB),
            .IO_DIN(ly_io), .IO_BE(ly_be), .VSCK(ly_vsck_b), .HSCK(ly_hsck_b), .NL(1'b0), .VE(ly_ve), .HE(ly_he), .BIT(ly_biB), .COL(ly_coB), .CP15(ly_c15b), .CP8(ly_c8b),
            .sdr_data(data_b), .sdr_addr(lay_addr_b), .sdr_req(lay_req_b), .sdr_rdy(rdy_b), .enabled(1'b1), .paused(1'b0), .m84(M84[0]), .hint_v(lay_hv_b), .hint_addr(lay_ha_b),
            .ssbus_ram0(ssb0), .ssbus_ram1(ssb1), .ssbus_ram2(ssb2), .ssbus_ram3(ssb3), .ssbus_regs(ssb4), .ss_restore(1'b0));
        // S16: +SCROLL=1 both layers move every frame (written in line 270, the blanking); +SCROLL=2 also a horizontal split per layer mid-picture (lines 80 and 170, as a raster interrupt does).
        // The check: at every LOAD of a visible tile the layer holds the ROM row of the address it last asked for (else it shows another tile: a ghost block).
        integer sc_fr = 0;
        always @(posedge clk32) begin
            ly_vsck <= 1'b0; ly_vsck_b <= 1'b0; ly_hsck_a <= 1'b0; ly_hsck_b <= 1'b0; ly_be <= 2'b11;
            if (run && SCROLL != 0) begin
                if (line == 270 && lclk == 100) begin ly_io <= 16'(frame * 6 + 3); ly_hsck_a <= 1'b1; end
                if (line == 270 && lclk == 104) begin ly_io <= 16'(frame * 9 + 1); ly_hsck_b <= 1'b1; end
                if (line == 270 && lclk == 108) begin ly_io <= 16'(frame * 2); ly_vsck <= 1'b1; end
                if (line == 270 && lclk == 112) begin ly_io <= 16'(frame * 5); ly_vsck_b <= 1'b1; end
                if (SCROLL > 1 && line == 80 && lclk == 1700) begin ly_io <= 16'(frame * 13 + 200); ly_hsck_a <= 1'b1; end
                if (SCROLL > 1 && line == 170 && lclk == 1700) begin ly_io <= 16'(511 - frame * 7); ly_hsck_b <= 1'b1; end
            end
            if (meas && line < 256 && ce && px >= 72 && px < 456) begin
                if (lay_a.SH[2:0] == 3'b111) begin loads = loads + 1; if (lay_a.rom_data !== w32f(bgpa(0, lay_a.sdr_addr))) begin stale = stale + 1; if (stale < 12) $display("STALE A line %0d px %0d SH %0d addr %h hsc %0d", line, px, lay_a.SH, lay_a.sdr_addr, lay_a.adj_h); end end
                if (lay_b.SH[2:0] == 3'b111) begin loads = loads + 1; if (lay_b.rom_data !== w32f(bgpa(1, lay_b.sdr_addr))) begin stale = stale + 1; if (stale < 12) $display("STALE B line %0d px %0d SH %0d addr %h hsc %0d", line, px, lay_b.SH, lay_b.sdr_addr, lay_b.adj_h); end end
            end
        end
        initial begin : init_tiles
            integer r, c, t; reg [15:0] a0, a1; reg [31:0] h; reg vf, hf;
            for (r = 0; r < 64; r = r + 1) for (c = 0; c < 64; c = c + 1) begin
                for (t = 0; t < 2; t = t + 1) begin
                    h = h32((t ? 7919 : 0) + r * 131 + c * 977 + 12345); vf = (h32(h + 5) & 7) == 0; hf = (h32(h + 6) & 7) == 0;
                    a0 = tcode(t, r, c); a1 = {8'h00, 4'h0, h[3:0]};
                    if (M84[0]) begin a1[6] = vf; a1[5] = hf; end else begin a0 = {vf, hf, a0[13:0]}; end
                    if (t == 0) begin lay_a.ram_00.ram[r * 64 + c] = a0[7:0]; lay_a.ram_01.ram[r * 64 + c] = a0[15:8]; lay_a.ram_10.ram[r * 64 + c] = a1[7:0]; lay_a.ram_11.ram[r * 64 + c] = a1[15:8]; end
                    else begin lay_b.ram_00.ram[r * 64 + c] = a0[7:0]; lay_b.ram_01.ram[r * 64 + c] = a0[15:8]; lay_b.ram_10.ram[r * 64 + c] = a1[7:0]; lay_b.ram_11.ram[r * 64 + c] = a1[15:8]; end
                end
            end
        end
        initial begin
            ly_be = 2'b11;
            repeat (50) @(posedge clk32);
            ly_io = 16'd37; @(posedge clk32); ly_hsck_a <= 1; @(posedge clk32); ly_hsck_a <= 0;
            ly_io = 16'd101; @(posedge clk32); ly_hsck_b <= 1; @(posedge clk32); ly_hsck_b <= 0;
            ly_io = 16'd5; @(posedge clk32); ly_vsck <= 1; @(posedge clk32); ly_vsck <= 0;
            ly_io = 16'd77; @(posedge clk32); ly_vsck_b <= 1; @(posedge clk32); ly_vsck_b <= 0;
            ly_be = 2'b00;
        end
        always @(posedge clk32) if (lay_req_a) cur_slot <= (px >> 3) & 63;
    end endgenerate

    // ================================================================ sprite walker (sprite.sv states, clk96)
    reg [8:0]  o_y [0:127];  reg [1:0] o_h [0:127];  reg [1:0] o_w [0:127];  reg [12:0] o_code [0:127];  reg o_fx [0:127], o_fy [0:127];
    integer k;
    task new_objects; integer art; begin
        for (k = 0; k < 128; k = k + 1) begin
            if (k < OBJN || BIG) begin
                art = (rnd(100) < 60) ? rnd(24) * 64 : rnd(128) * 64;                           // 60 % of the objects use one of 24 shared sheets (bullets, enemies)
                o_code[k] = art + rnd(8) * 8 % 64; o_fx[k] = rnd(2); o_fy[k] = rnd(2);
                o_w[k] = BIG ? 2'd2 : (rnd(8) == 0 ? 2'd2 : rnd(3) == 0 ? 2'd1 : 2'd0);       // mostly 16 px, some 32, few 64
                o_h[k] = BIG ? 2'd2 : o_w[k];
                o_y[k] = BIG ? 9'd8 : rnd(284 + 64);                                            // visible when 0 <= V - y < height
            end else begin o_h[k] = 0; o_w[k] = 0; o_code[k] = 0; o_fx[k] = 0; o_fy[k] = 0; o_y[k] = 9'h1FF; end
        end
    end endtask
    integer s_ptr = 0, s_st = 0, s_V = 0, s_span = 0, s_rel = 0, s_row = 0, s_wait = 0, s_lb = 0, s_nw = 0, s_nh = 0, s_h = 0;
    reg s_sw = 1'b0;
    reg [12:0] s_code;
    reg [24:0] s_exp_a;
    integer sp_t0 = 0, sp_now = 0, sp_reads = 0, sp_lat_sum = 0, sp_latmax = 0, sp_lost = 0, sp_lostlines = 0, sp_strips = 0;
    reg sp_req = 1'b0; reg [24:0] sp_addr = 25'd0;
    assign sdr_sprite_req = sp_req; assign sdr_sprite_addr = sp_addr;
    integer lprev = -1;
    always @(posedge clk96) begin
        sp_now <= sp_now + 1;
        sp_req <= 1'b0;
        if (s_lb > 0) s_lb <= s_lb - 1;
        if (run) begin
            if (lclk == 0 && lprev != line + 1000 * frame) begin
                lprev <= line + 1000 * frame;
                // end of the previous line: a walker that has not reached slot 128 lost objects
                if (s_ptr < 128 && meas && frame * NLINES + line > 0) begin sp_lost <= sp_lost + (128 - s_ptr); sp_lostlines <= sp_lostlines + 1; end
                if (line == 0) new_objects;
                s_ptr <= 0; s_st <= 0; s_V <= (line + 1) % NLINES; s_sw <= 1'b0;
            end else if (s_ptr >= 128) begin
            end else if (s_sw && !sdr_sprite_rdy) begin
            end else begin
                s_sw <= 1'b0;
                s_st <= s_st + 1;
                case (s_st)
                0: begin end
                1: begin s_nw <= 1 << o_w[s_ptr]; s_nh <= 16 << o_h[s_ptr]; s_h <= 16 << o_h[s_ptr]; s_span <= 0; s_rel <= s_V - o_y[s_ptr]; end
                2: begin
                    if (s_rel < 0 || s_rel >= s_nh) begin s_st <= 0; s_ptr <= s_ptr + s_nw; end
                    s_row = o_fy[s_ptr] ? (s_nh - s_rel - 1) : s_rel;
                    s_code = o_code[s_ptr] + (s_row >> 4) + (o_fx[s_ptr] ? (s_nw - s_span - 1) : s_span) * 8;
                end
                3: begin
                    sp_addr <= 25'h100000 + {s_code, s_row[3:0], 3'b000}; sp_req <= 1'b1; s_sw <= 1'b1; sp_t0 <= sp_now;
                    s_exp_a <= 25'h100000 + {s_code, s_row[3:0], 3'b000};
                end
                4: begin
                    if (s_lb != 0) s_st <= s_st;              // the line buffer still drains the previous strip
                    else begin
                        if (sdr_sprite_dout !== {w32f(SPR_O + s_exp_a[19:0] + 4), w32f(SPR_O + s_exp_a[19:0])}) begin errs = errs + 1; if (errs < 10) $display("ERR spr %h got %h want %h  sp_da %h sp_dq %h dc %b t96=%0d", s_exp_a, sdr_sprite_dout, {w32f(SPR_O + s_exp_a[19:0] + 4), w32f(SPR_O + s_exp_a[19:0])}, dut.sp_da, dut.sp_dq, dut.sp_dc, sp_now); end
                        if (meas) begin sp_strips <= sp_strips + 1; sp_reads <= sp_reads + 1; sp_lat_sum <= sp_lat_sum + (sp_now - sp_t0); if (sp_now - sp_t0 > sp_latmax) sp_latmax <= sp_now - sp_t0; end
                        s_lb <= 16;
                    end
                end
                5: begin
                    if (s_span == s_nw - 1) begin s_st <= 0; s_ptr <= s_ptr + s_nw; end
                    else begin s_st <= 2; s_span <= s_span + 1; end
                end
                default: s_st <= 0;
                endcase
            end
        end
    end

    // ================================================================ V30 bus (m72.v's toggle handshake, clk32 / clk96)
    reg  sdr_cpu_rq = 1'b0, sdr_cpu_ack = 1'b0, sdr_cpu_rq2 = 1'b0, cpu_req = 1'b0;
    reg [24:0] cpu_a = 25'd0;
    assign sdr_cpu_req_w = cpu_req; assign sdr_cpu_addr_w = cpu_a;
    always @(posedge clk96) begin
        cpu_req <= 1'b0;
        if (sdr_cpu_rdy) sdr_cpu_ack <= sdr_cpu_rq;
        if (sdr_cpu_rq != sdr_cpu_rq2) begin cpu_req <= 1'b1; sdr_cpu_rq2 <= sdr_cpu_rq; end
    end
    integer cp_gap = 0, cp_pc = 0, cp_tab = 0, cp_wait = 0, cp_acc = 0, cp_stall = 0, cp_wmax = 0;
    reg cp_act = 1'b0;
    reg [18:0] cp_ea;
    always @(posedge clk32) begin
        if (run) begin
            if (!cp_act) begin
                if (cp_gap > 0) cp_gap <= cp_gap - 1;
                else begin
                    // 85 % code (sequential, a branch every 12 words on average, mostly near), 15 % table reads in a 64 KB window that wanders
                    if (rnd(100) < 85) begin
                        if (rnd(12) == 0) cp_pc <= (rnd(4) == 0) ? rnd(262144) : (cp_pc + rnd(256) - 128 + 262144) % 262144; else cp_pc <= (cp_pc + 1) % 262144;
                        cp_ea = {cp_pc[17:0], 1'b0};
                    end else begin
                        if (rnd(64) == 0) cp_tab <= rnd(65536);
                        cp_ea = (19'h40000 + (cp_tab % 65536) * 2 + rnd(32) * 2) & 19'h7FFFE;
                    end
                    cpu_a <= {6'd0, cp_ea}; sdr_cpu_rq <= ~sdr_cpu_rq; cp_act <= 1'b1; cp_wait <= 0;
                end
            end else begin
                cp_wait <= cp_wait + 1;
                if (sdr_cpu_rq == sdr_cpu_ack) begin
                    if (sdr_cpu_dout !== w16f(CPU_O + cpu_a[18:0])) begin errs = errs + 1; if (errs < 10) $display("ERR cpu %h got %h", cpu_a[18:0], sdr_cpu_dout); end
                    cp_act <= 1'b0; cp_gap <= 15;
                    if (meas) begin cp_acc <= cp_acc + 1; cp_stall <= cp_stall + cp_wait; if (cp_wait > cp_wmax) cp_wmax <= cp_wait; end
                end
            end
        end
    end

    // ================================================================ samples
    integer sm_nx = 0, sm_ptr = 0, sm_gap = 0, sm_cnt = 0, sm_reads = 0, sm_busy = 0, sm_seek_busy = 0;
    reg sm_seek = 1'b0;
    always @(posedge clk32) begin
        if (run) begin
            if (sm_gap > 0) sm_gap <= sm_gap - 1;
            else begin
                // read the byte at the pointer now, then advance (sample_inc), or seek
                if (!inval) begin
                    if (smp_busy) begin if (meas) begin sm_busy <= sm_busy + 1; if (sm_seek) sm_seek_busy <= sm_seek_busy + 1; end end
                    else if (smp_data !== w8f(SMP_O + sm_ptr)) begin errs = errs + 1; if (errs < 10) $display("ERR smp %h got %h want %h  addr %h busy %b dc %b ad %h t=%0d seek %b", sm_ptr, smp_data, w8f(SMP_O + sm_ptr), smp_addr, smp_busy, dut.sm_dc, dut.sm_ad, bg_now, sm_seek); end
                    if (meas) sm_reads <= sm_reads + 1;
                end
                sm_cnt <= sm_cnt + 1;
                if (sm_cnt % 64 == 63) begin sm_nx = rnd(131072); sm_ptr <= sm_nx; smp_addr <= sm_nx; sm_seek <= 1'b1; sm_gap <= SEEKGAP * 32; end
                else begin sm_ptr <= (sm_ptr + 1) % 131072; smp_addr <= (sm_ptr + 1) % 131072; sm_seek <= 1'b0; sm_gap <= SPGAP * 16 + rnd(SPGAP * 32); end
            end
        end
    end
    // the seek pointer is applied with the address register above; keep the expected pointer in step (sm_ptr is the pointer the next read checks)
    // (smp_addr and sm_ptr are assigned together)

    // ================================================================ frame writer
    integer pw_k = 0, pw_line = 0, pw_n = 0, pw_state = 0;
    reg [127:0] pw_ref [0:12287];
    integer pw_idx;
    always @(posedge clk32) begin
        if (run) begin
            case (pw_state)
            0: if (lclk == 200 && line < 256) begin pw_k <= 0; pw_state <= 1; end
            1: begin
                pw_idx = (line % 256) * 48 + pw_k;
                pw_data <= {h32(pw_idx * 4 + 3 + frame), h32(pw_idx * 4 + 2 + frame), h32(pw_idx * 4 + 1 + frame), h32(pw_idx * 4 + frame)};
                pw_ref[pw_idx] <= {h32(pw_idx * 4 + 3 + frame), h32(pw_idx * 4 + 2 + frame), h32(pw_idx * 4 + 1 + frame), h32(pw_idx * 4 + frame)};
                pw_addr <= ((B + FB_O) >> 1) + pw_idx * 8;
                pw_en <= 1'b1; pw_state <= 2;
            end
            2: if (pw_rdy) begin pw_en <= 1'b0; pw_n <= pw_n + 1; pw_state <= (pw_k == 47) ? 0 : 3; pw_k <= pw_k + 1; end
            3: pw_state <= 1;
            default: pw_state <= 0;
            endcase
        end
    end

    // ================================================================ debug trace (+DBG=<bg_now limit>)
    integer dbg = 0;
    initial if ($value$plusargs("DBG=%d", dbg)) ;
    always @(posedge clk32) if (dbg != 0 && bg_now < dbg && run) begin
        if (sdr_bg_req) $display("%0d REQ bg addr %h", bg_now, sdr_bg_addr);
        if (sdr_bg_rdy) $display("%0d   rdy96 data %h", bg_now, sdr_bg_dout);
        if (rdy_a) $display("%0d   rdy_a data_a %h", bg_now, data_a);
        if (rdy_b) $display("%0d   rdy_b data_b %h", bg_now, data_b);
    end

    // DBGSP
    always @(posedge clk32) if (dbg == -4 && run && bg_now < 100000) begin
        if (dut.sp_rq_v && dut.sp_ack) $display("%0d SP rq line %h pick push  e_mn %0d", bg_now, dut.sp_rq_line, dut.e_mn);
        if (dut.sp_op_v) $display("%0d SP op line %h data %h", bg_now, dut.e_mh[15:0], dut.e_rsd);
        if (dut.sp_dc && dut.sp_ok) $display("%0d SP ok dsel dout %h da %h", bg_now, dut.sp_dout, dut.sp_da);
    end
    // ================================================================ run
    integer i2, s_hit0 [0:3], s_miss0 [0:3], s_wait0 [0:3];
    reg [31:0] x_hit, x_miss;
    integer bad;
    reg [127:0] ln128;
    integer ideal_clk;
    initial begin
        if ($value$plusargs("FRAMES=%d", FRAMES)) ;
        if ($value$plusargs("WARM=%d", WARM)) ;
        if ($value$plusargs("POOL=%d", POOL)) ;
        if ($value$plusargs("OBJN=%d", OBJN)) ;
        if ($value$plusargs("BIG=%d", BIG)) ;
        if ($value$plusargs("SPGAP=%d", SPGAP)) ;
        if ($value$plusargs("SEEKGAP=%d", SEEKGAP)) ;
        if ($value$plusargs("HPAR=%d", HPAR)) ;
        if ($value$plusargs("SCROLL=%d", SCROLL)) ;
        if ($value$plusargs("BLANK=%d", BLANK)) ;
        for (i2 = 0; i2 < 32'h80000 / 16; i2 = i2 + 1) ddr.mem[((CPU_O) >> 4) + i2] = w128f(CPU_O + i2 * 16);
        for (i2 = 0; i2 < 32'h100000 / 16; i2 = i2 + 1) ddr.mem[((SPR_O) >> 4) + i2] = w128f(SPR_O + i2 * 16);
        for (i2 = 0; i2 < 32'h200000 / 16; i2 = i2 + 1) ddr.mem[((BGA_O) >> 4) + i2] = w128f(BGA_O + i2 * 16);
        for (i2 = 0; i2 < 32'h200000 / 16; i2 = i2 + 1) ddr.mem[((BGB_O) >> 4) + i2] = w128f(BGB_O + i2 * 16);
        for (i2 = 0; i2 < 32'h20000 / 16; i2 = i2 + 1) ddr.mem[((SMP_O) >> 4) + i2] = w128f(SMP_O + i2 * 16);
        repeat (30) @(posedge ui); ui_rst = 1'b0;
        repeat (700) @(posedge clk32); inval = 1'b0;
        repeat (40) @(posedge clk32); run = 1'b1;
        wait (frame == WARM);
        meas = 1'b1;
        for (i2 = 0; i2 < 4; i2 = i2 + 1) begin s_hit0[i2] = st_hit[32*i2 +: 32]; s_miss0[i2] = st_miss[32*i2 +: 32]; s_wait0[i2] = st_wait[32*i2 +: 32]; end
        wait (frame == WARM + FRAMES);
        meas = 1'b0;
        wait (lclk == 1000); run = 1'b0;
        repeat (3000) @(posedge clk32);
        bad = 0;
        for (i2 = 0; i2 < 256 * 48; i2 = i2 + 1) begin
            ln128 = ddr.mem[(FB_O >> 4) + i2];
            if (ln128 !== pw_ref[i2]) bad = bad + 1;
        end
        $display("RESULT cfg NE_BG %0d FILL sp/cpu/smp %0d/%0d/%0d  SB sp/cpu %0d/%0d  hints=%0d lead=%0d m84=%0d line=%0d lat=%0d+%0d fast=%0d frames=%0d pool=%0d objn=%0d big=%0d", NE_BG, FILL_SP, FILL_CPU, FILL_SMP, SB_SP, SB_CPU,
                 HINTS, HLEAD, M84, LINE, ddr.LAT_MIN, ddr.LAT_RND, ddr.FAST, FRAMES, POOL, OBJN, BIG);
        $display("RESULT bg   reads/frame %0d  late/frame %0d  late lines/frame %0d  avg %0d max %0d clk32 (deadline %0d)  dropped %0d/frame  dropped-visible %0d/frame  (late in the blanking slots: %0d/frame)", bg_reads / FRAMES, bg_late / FRAMES, bg_late_lines / FRAMES,
                 bg_reads ? bg_lat_sum / bg_reads : 0, bg_latemax, DEAD, drops / FRAMES, drops_vis / FRAMES, bg_late_blank / FRAMES);
        if (dbg == -2) begin for (i2 = 0; i2 < 284; i2 = i2 + 1) if (late_ln[i2] != 0) $display("  late line %0d: %0d", i2, late_ln[i2]); for (i2 = 0; i2 < 64; i2 = i2 + 1) $display("  late tile %0d: %0d", i2, late_t[i2]); end
        if (dbg == -1) for (i2 = 0; i2 < 64; i2 = i2 + 1) if (lat_h[i2] != 0) $display("  bg latency %0d: %0d", i2, lat_h[i2]);
        $display("RESULT spr  strips/frame %0d  lost slots/frame %0d  lost lines/frame %0d  avg %0d max %0d clk96", sp_strips / FRAMES, sp_lost / FRAMES, sp_lostlines / FRAMES,
                 sp_reads ? sp_lat_sum / sp_reads : 0, sp_latmax);
        ideal_clk = cp_acc * 16;
        $display("RESULT cpu  acc/frame %0d  avg wait %0d clk32  max %0d  speed %0d %%", cp_acc / FRAMES, cp_acc ? cp_stall / cp_acc : 0, cp_wmax, ideal_clk ? (100 * ideal_clk) / (ideal_clk + cp_stall) : 0);
        $display("RESULT smp  reads %0d  not ready at the read %0d  (after a seek %0d)", sm_reads, sm_busy, sm_seek_busy);
        $display("RESULT ddr  c cmds %0d e cmds %0d  c lat max %0d ui  touches bg %0d cpu %0d smp %0d  pixw writes %0d", st_c_cmds, st_e_cmds, st_c_lat_max, st_touch[31:0], st_touch[63:32], st_touch[95:64], pw_n);
        for (i2 = 0; i2 < 4; i2 = i2 + 1) begin
            x_hit = st_hit[32*i2 +: 32] - s_hit0[i2]; x_miss = st_miss[32*i2 +: 32] - s_miss0[i2];
            $display("RESULT cache %0d %s hit %0d miss %0d  hit-rate %0d.%0d %%  wait/miss %0d clk32  max %0d clk32", i2, (i2 == 0) ? "bg " : (i2 == 1) ? "spr" : (i2 == 2) ? "cpu" : "smp",
                     x_hit, x_miss, (x_hit + x_miss) ? (1000 * x_hit / (x_hit + x_miss)) / 10 : 0, (x_hit + x_miss) ? (1000 * x_hit / (x_hit + x_miss)) % 10 : 0,
                     x_miss ? (st_wait[32*i2 +: 32] - s_wait0[i2]) / x_miss : 0, st_wmax[16*i2 +: 16]);
        end
        if (REAL) $display("RESULT load visible tile loads %0d  stale (another row than the one asked for) %0d", loads, stale);
        $display("RESULT check data errors %0d  frame buffer mismatches %0d", errs, bad);
        if (errs == 0 && bad == 0) $display("RESULT PASS"); else $display("RESULT FAIL");
        $finish;
    end
    initial begin #3000000000; $display("RESULT TIMEOUT"); $finish; end
endmodule
