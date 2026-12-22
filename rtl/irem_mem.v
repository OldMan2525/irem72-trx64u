// SPDX-License-Identifier: GPL-3.0-or-later
// S3: the DDR2 memory bridge of the irem72 port (Irem M72/M84 on TRX64U-MultiCore). Derived from cps_mem.v of cps1-trx64u-dev (rtl/cps_mem.v), which follows cores/neogeo/trx/neo_mem.v of
// TRX64U-MultiCore v0.3.6 (Alex/Jondalar): the host's two ports c_* (real-time) and e_* (general), 128 bit lines, request queues with gray-pointer pointers (machine clock -> ui_clk),
// answers in order, a tag queue naming the owner of each answer, one command at a time on e_*, up to four open reads on c_*. Changes: the machine's own memory channels (below) instead
// of the CPS-1's nine slot buses, no write queue (every ROM is read only; the app writes them), the touch multiplexer (irem_touch.v) in front of three caches, request / answer crossing
// between the 96 MHz and the 32 MHz side.
//
// The machine's channels (rtl/m72.v of Arcade-IremM72_MiSTer e54dee5; they are the three SDRAM channels of its emu level, same ports):
//   cpu    ch3  V30 program ROM, 16 bit, byte address A[18:0] (+ region base 0). `sdr_cpu_req` = 1 clk96 pulse, answer = `sdr_cpu_rdy` = 1 clk96 pulse, `sdr_cpu_dout` held until the next request.
//   sprite ch2  64 bit strip row, byte address (region base 0x100000 + {code[12:0], row[3:0], 3'b000}); req / rdy as above, on clk96 (the walker); the walker waits for rdy.
//   bg     ch1  32 bit tile row, byte address (BG_A 0x1000000 | {COD, RV, 2'b00}, or BG_B 0x200000 | ... on M72), req on clk32, rdy sampled on clk96 (board_b_d_sdram); the HARD DEADLINE:
//               the data is used 6 pixels (24 clk32, 22 at 60 Hz timing) after the request, layer B queued behind A in board_b_d_sdram.
//   hint   (new) the look-ahead of board_b_d_layer: per layer, the byte address of the tile row two tiles ahead, one clk32 pulse each: a "touch" of the BG cache (the line comes in
//               before the demand: docs/S3-mem.md).
//   smp    the sample ROM pointer (18 bit byte address, level) and the byte at it (`smp_data`, registered; valid `smp_busy` = 0): the BRAM's `sample_rom` replaced.
// Caches (irem_cache.v, 2 ways, 16 byte lines, FILL lines of an aligned group per miss): bg 22 bit address {B, off21} 2^SB_BG sets, spr 20 bit, cpu 19 bit, smp 18 bit (2 sets).
// DDR2: region bases (static, any clock) are byte addresses of the regions as the app wrote them, 16 byte aligned: cpu_base, spr_base (permutation applied by the app), bga_base, bgb_base, smp_base.
// c_* port: bg only (the hard deadline: no other client may sit in its queue); e_* port: smp (id 1), spr (id 2), cpu (id 0), in that order of priority, then the picture writer pw_*.
// Clock crossings (S14): only here, clk32 <-> ui_clk: the pointers c_rwpg / e_rwpg (request data c_rqd / e_rqd) and c_swpg / e_swpg (answer data c_rs / e_rs), each through CDC_EXTRA; the data
// paths are bounded by rtl/irem_timing.tcl. clk32 <-> clk96 are related clocks of one PLL (timed, not a crossing). irem_cache / irem_rows / irem_touch are clk32 only.
// Order assumption on the host as in cps_mem: reads of ROM regions only, no write is read back.
`timescale 1ns / 1ps
module irem_mem #(
    parameter NE_BG    = 16,    // entries of the BG row store (irem_rows)
    parameter FILL_SP  = 2,
    parameter FILL_CPU = 2,
    parameter FILL_SMP = 2,
    parameter AGE      = 40,    // clocks a cpu demand may wait behind the smp / spr demands
    parameter PF_MAX   = 2,     // a prefetch line is asked only while at most PF_MAX of the 4 reads of the port are open
    parameter SB_SP    = 8,
    parameter SB_CPU   = 7,
    parameter CPU_TOUCH = 1,    // 1: after a code read the next line is touched
    parameter CDC_EXTRA = 1,    // S14: 1: a gray pointer that says "stored data is there" passes a third flip-flop before the other clock reads the data; 0: the two of the builds up to S13
                                // (only for the negative control of sim/mem/tb_irem_cpu.v)
    parameter STATS    = 0      // 1: the st_* counters run (bench, debug); 0: they read 0 and cost no logic
) (
    input  wire         clk32,
    input  wire         clk96,
    input  wire         ui_clk,
    input  wire         ui_rst,
    input  wire         inval,                  // machine in reset (any clock, 2-flop synchronised here): caches off and cleared; hold >= 2^SB_BG + 8 clk32
    input  wire [31:0]  cpu_base,
    input  wire [31:0]  spr_base,
    input  wire [31:0]  bga_base,
    input  wire [31:0]  bgb_base,
    input  wire [31:0]  smp_base,

    // ---- the machine's channels
    input  wire [24:0]  sdr_cpu_addr,   input wire sdr_cpu_req,    output wire [15:0] sdr_cpu_dout,    output wire sdr_cpu_rdy,        // clk96
    input  wire [24:0]  sdr_sprite_addr, input wire sdr_sprite_req, output wire [63:0] sdr_sprite_dout, output wire sdr_sprite_rdy,   // clk96
    input  wire [24:0]  sdr_bg_addr,    input wire sdr_bg_req,     output wire [31:0] sdr_bg_dout,     output wire sdr_bg_rdy,         // req clk32, rdy clk96
    input  wire [1:0]   bg_hint_v,                                                                                                        // clk32, [0] layer A, [1] layer B
    input  wire [24:0]  bg_hint_a0,
    input  wire [24:0]  bg_hint_a1,
    input  wire [17:0]  smp_addr,                                                                  output wire [7:0]  smp_data,   output wire smp_busy,   // clk32

    // ---- the picture writer (irem_pixw.v): a 128 bit write on e_*; pw_en stays until pw_rdy
    input  wire         pw_en,
    input  wire [26:0]  pw_addr,                // 16 bit word address
    input  wire [127:0] pw_data,
    output reg          pw_rdy = 1'b0,

    // ---- the host's ports (as neo_mem)
    output reg  [26:0]  c_addr_o = 27'd0,
    output reg  [2:0]   c_cmd = 3'd0,
    output reg          c_en = 1'b0,
    input  wire         c_rdy,
    output wire [127:0] c_wdf_data,
    output wire [15:0]  c_wdf_mask,
    output wire         c_wdf_wren,
    input  wire [127:0] c_rd_data,
    input  wire         c_rd_valid,
    output reg  [26:0]  e_addr = 27'd0,
    output reg  [2:0]   e_cmd = 3'd0,
    output reg          e_en = 1'b0,
    input  wire         e_rdy,
    output reg  [127:0] e_wdf_data = 128'd0,
    output reg  [15:0]  e_wdf_mask = 16'h0000,
    output wire         e_wdf_wren,
    input  wire         e_rd_valid,

    output wire         quiet,                  // clk32: no DDR2 read of the caches is on its way (S15b: the machine leaves reset only then)

    // ---- counters (clk32 domain, free running): cache 0 bg, 1 spr, 2 cpu, 3 smp
    output wire [4*32-1:0] st_hit,
    output wire [4*32-1:0] st_miss,
    output wire [4*32-1:0] st_wait,
    output wire [4*16-1:0] st_wmax,
    output wire [3*32-1:0] st_touch,          // bg, cpu, smp: touches presented
    output reg  [31:0]  st_c_cmds = 32'd0,    // ui_clk domain
    output reg  [31:0]  st_e_cmds = 32'd0,
    output reg  [7:0]   st_c_lat_max = 8'd0   // longest c_* read, command to data (queue wait included), ui_clk cycles, saturating at 255
);
    localparam ST = (STATS != 0);
    assign c_wdf_data = 128'd0;
    assign c_wdf_mask = 16'hFFFF;
    assign c_wdf_wren = 1'b0;
    assign e_wdf_wren = e_en && (e_cmd == 3'b000);

    function [2:0] b2g; input [2:0] b; b2g = b ^ (b >> 1); endfunction
    function [2:0] g2b; input [2:0] g; g2b = {g[2], g[2] ^ g[1], g[2] ^ g[1] ^ g[0]}; endfunction

    // ================================================================ clk32 domain
    (* ASYNC_REG = "TRUE" *) reg [1:0] inv_s = 2'b11;
    always @(posedge clk32) inv_s <= {inv_s[0], inval};
    wire inv = inv_s[1];

    // region bases as line addresses (static inputs: registered, no synchroniser)
    reg [22:0] bl_cpu = 23'd0, bl_spr = 23'd0, bl_bga = 23'd0, bl_bgb = 23'd0, bl_smp = 23'd0;
    always @(posedge clk32) begin
        bl_cpu <= cpu_base[26:4]; bl_spr <= spr_base[26:4]; bl_bga <= bga_base[26:4]; bl_bgb <= bgb_base[26:4]; bl_smp <= smp_base[26:4];
    end

    wire [4*32-1:0] h_hit, h_miss, h_wait;
    wire [4*16-1:0] h_wmax;
    wire [2:0] c_swpg_u, e_swpg_u;
    // c_ port: bg    e_ port: cpu (0), smp (1), spr (2)
    wire bg_rq_v, sp_rq_v, cp_rq_v, sm_rq_v, bg_ack, sp_ack, cp_ack, sm_ack, sp_dem, cp_dem, sm_dem;
    wire [17:0] bg_rq_line;  wire [15:0] sp_rq_line;  wire [14:0] cp_rq_line;  wire [13:0] sm_rq_line;
    wire [1:0] sp_rq_slot, cp_rq_slot, sm_rq_slot;
    wire sp_rdy_c, cp_rdy_c, sm_rdy_c;
    wire bg_op_v, sp_op_v, cp_op_v, sm_op_v;
    wire [23:0]  c_mh;  wire [127:0] c_rsd;  wire [5:0] c_tag;      // head of the c_ tag queue / answer ring
    wire [19:0]  e_mh;  wire [127:0] e_rsd;  wire [1:0] e_slot;

    // ---------------------------------------------------------------- BG channel: irem_rows (hinted row store, S3c) in front of the c_ port
    wire [31:0] n_t_bg, n_t_cp, n_t_sm;
    wire [31:0] bg_dq;  wire bg_tgl;  wire bg_rq_dm;  wire [5:0] bg_rq_tag;
    wire [31:0] rw_hit, rw_miss, rw_drop, rw_hint;
    // keys: {B region, tile row byte offset [20:2]}; the region of an address is BG_A (bit 24) or BG_B (bit 21); on M84 the machine puts layer B into BG_A too
    wire [39:0] bg_hk = {~bg_hint_a1[24], bg_hint_a1[20:2], ~bg_hint_a0[24], bg_hint_a0[20:2]};
    irem_rows #(.NE(NE_BG)) u_bg (
        .clk(clk32), .inval(inv), .d_req(sdr_bg_req), .d_key({~sdr_bg_addr[24], sdr_bg_addr[20:2]}), .d_dq(bg_dq), .d_tgl(bg_tgl),
        .h_v(bg_hint_v), .h_key(bg_hk),
        .rq_v(bg_rq_v), .rq_line(bg_rq_line), .rq_tag(bg_rq_tag), .rq_dm(bg_rq_dm), .rq_ack(bg_ack),
        .op_v(bg_op_v), .op_tag(c_tag), .op_data(c_rsd),
        .st_hit(rw_hit), .st_miss(rw_miss), .st_drop(rw_drop), .st_hint(rw_hint));
    assign h_hit[0*32 +: 32] = rw_hit; assign h_miss[0*32 +: 32] = rw_miss; assign h_wait[0*32 +: 32] = rw_drop; assign h_wmax[0*16 +: 16] = 16'd0;
    assign n_t_bg = rw_hint;
    // rdy to the 96 MHz side (board_b_d_sdram samples it on clk96): a one-clock pulse from the toggle
    (* ASYNC_REG = "TRUE" *) reg [1:0] bg_ts = 2'b00;
    reg bg_ts2 = 1'b0, bg_rdy_r = 1'b0;
    always @(posedge clk96) begin bg_ts <= {bg_ts[0], bg_tgl}; bg_ts2 <= bg_ts[1]; bg_rdy_r <= bg_ts[1] ^ bg_ts2; end
    assign sdr_bg_rdy = bg_rdy_r;
    assign sdr_bg_dout = bg_dq;

    // ---------------------------------------------------------------- sprite channel: request toggle clk96 -> clk32, answer toggle back
    reg         sq_t = 1'b0;  reg [19:0] sq_a = 20'd0;
    always @(posedge clk96) if (sdr_sprite_req) begin sq_a <= sdr_sprite_addr[19:0]; sq_t <= ~sq_t; end
    (* ASYNC_REG = "TRUE" *) reg [1:0] sq_s = 2'b00;
    reg sq_s2 = 1'b0;
    always @(posedge clk32) begin sq_s <= {sq_s[0], sq_t}; sq_s2 <= sq_s[1]; end
    wire sq_new = (sq_s[1] != sq_s2);
    reg         sp_dc = 1'b0, sp_tgl = 1'b0;
    reg  [19:0] sp_da = 20'd0;
    reg  [63:0] sp_dq = 64'd0;
    wire [63:0] sp_dout;  wire sp_ok;
    always @(posedge clk32) begin
        // in reset every request is still answered (zeros), also one that reset cut off: the requester may not be reset and would wait for ever
        if (inv) begin sp_dc <= 1'b0; if (sp_dc || sq_new) begin sp_dq <= 64'd0; sp_tgl <= ~sp_tgl; end end
        else if (sq_new) begin sp_dc <= 1'b1; sp_da <= sq_a; end
        else if (sp_dc && sp_ok) begin sp_dc <= 1'b0; sp_dq <= sp_dout; sp_tgl <= ~sp_tgl; end
    end
    irem_cache #(.AW(20), .DW(64), .SB(SB_SP), .FILL(FILL_SP), .STATS(STATS)) u_sp (
        .clk(clk32), .inval(inv), .cs(sp_dc), .addr(sp_da), .dout(sp_dout), .ok(sp_ok),
        .rq_v(sp_rq_v), .rq_dem(sp_dem), .rq_line(sp_rq_line), .rq_slot(sp_rq_slot), .rq_ack(sp_ack), .rq_hold(1'b0),
        .op_rdy(sp_rdy_c), .op_v(sp_op_v), .op_upd(1'b0), .op_line(e_mh[15:0]), .op_slot(e_slot), .op_data(e_rsd), .op_be(16'hFFFF),
        .st_hit(h_hit[1*32 +: 32]), .st_miss(h_miss[1*32 +: 32]), .st_wait(h_wait[1*32 +: 32]), .st_wmax(h_wmax[1*16 +: 16]));
    (* ASYNC_REG = "TRUE" *) reg [1:0] sp_ts = 2'b00;
    reg sp_ts2 = 1'b0, sp_rdy_r = 1'b0;
    always @(posedge clk96) begin sp_ts <= {sp_ts[0], sp_tgl}; sp_ts2 <= sp_ts[1]; sp_rdy_r <= sp_ts[1] ^ sp_ts2; end
    assign sdr_sprite_rdy = sp_rdy_r;
    assign sdr_sprite_dout = sp_dq;

    // ---------------------------------------------------------------- CPU channel
    reg         cq_t = 1'b0;  reg [18:0] cq_a = 19'd0;
    always @(posedge clk96) if (sdr_cpu_req) begin cq_a <= sdr_cpu_addr[18:0]; cq_t <= ~cq_t; end
    (* ASYNC_REG = "TRUE" *) reg [1:0] cq_s = 2'b00;
    reg cq_s2 = 1'b0;
    always @(posedge clk32) begin cq_s <= {cq_s[0], cq_t}; cq_s2 <= cq_s[1]; end
    wire cq_new = (cq_s[1] != cq_s2);
    reg         cp_dc = 1'b0, cp_tgl = 1'b0, cp_done = 1'b0;
    reg  [18:0] cp_da = 19'd0;
    reg  [15:0] cp_dq = 16'd0;
    wire [15:0] cp_dout;  wire cp_ok;  wire cp_cs, cp_dsel;  wire [18:0] cp_ad;
    always @(posedge clk32) begin
        cp_done <= 1'b0;
        if (inv) begin cp_dc <= 1'b0; if (cp_dc || cq_new) begin cp_dq <= 16'd0; cp_tgl <= ~cp_tgl; end end
        else if (cq_new) begin cp_dc <= 1'b1; cp_da <= cq_a; end
        else if (cp_dc && cp_ok && cp_dsel) begin cp_dc <= 1'b0; cp_dq <= cp_dout; cp_tgl <= ~cp_tgl; cp_done <= (CPU_TOUCH != 0); end
    end
    irem_touch #(.AW(19), .NS(1), .HOLD(6)) u_tcp (.clk(clk32), .inval(inv), .dem_cs(cp_dc), .dem_a(cp_da), .t_v(cp_done), .t_a(cp_da + 19'd16), .cs(cp_cs), .a(cp_ad), .dsel(cp_dsel), .n_touch(n_t_cp));
    irem_cache #(.AW(19), .DW(16), .SB(SB_CPU), .FILL(FILL_CPU), .STATS(STATS)) u_cp (
        .clk(clk32), .inval(inv), .cs(cp_cs), .addr(cp_ad), .dout(cp_dout), .ok(cp_ok),
        .rq_v(cp_rq_v), .rq_dem(cp_dem), .rq_line(cp_rq_line), .rq_slot(cp_rq_slot), .rq_ack(cp_ack), .rq_hold(1'b0),
        .op_rdy(cp_rdy_c), .op_v(cp_op_v), .op_upd(1'b0), .op_line(e_mh[14:0]), .op_slot(e_slot), .op_data(e_rsd), .op_be(16'hFFFF),
        .st_hit(h_hit[2*32 +: 32]), .st_miss(h_miss[2*32 +: 32]), .st_wait(h_wait[2*32 +: 32]), .st_wmax(h_wmax[2*16 +: 16]));
    (* ASYNC_REG = "TRUE" *) reg [1:0] cp_ts = 2'b00;
    reg cp_ts2 = 1'b0, cp_rdy_r = 1'b0;
    always @(posedge clk96) begin cp_ts <= {cp_ts[0], cp_tgl}; cp_ts2 <= cp_ts[1]; cp_rdy_r <= cp_ts[1] ^ cp_ts2; end
    assign sdr_cpu_rdy = cp_rdy_r;
    assign sdr_cpu_dout = cp_dq;

    // ---------------------------------------------------------------- sample channel: the pointer is a level; a new pointer is a demand, every answered byte touches the line 16 bytes on
    reg  [17:0] sm_ad = 18'd0;
    reg         sm_dc = 1'b1, sm_done = 1'b0;
    reg  [7:0]  sm_q = 8'd0;
    wire [7:0]  sm_dout;  wire sm_ok;  wire sm_cs, sm_dsel;  wire [17:0] sm_ca;
    always @(posedge clk32) begin
        sm_done <= 1'b0;
        if (inv) begin sm_dc <= 1'b1; sm_ad <= smp_addr; end
        else if (smp_addr != sm_ad) begin sm_ad <= smp_addr; sm_dc <= 1'b1; end
        else if (sm_dc && sm_ok && sm_dsel) begin sm_dc <= 1'b0; sm_q <= sm_dout; sm_done <= 1'b1; end
    end
    assign smp_data = sm_q;
    assign smp_busy = sm_dc;
    irem_touch #(.AW(18), .NS(1), .HOLD(6)) u_tsm (.clk(clk32), .inval(inv), .dem_cs(sm_dc), .dem_a(sm_ad), .t_v(sm_done), .t_a(sm_ad + 18'd16), .cs(sm_cs), .a(sm_ca), .dsel(sm_dsel), .n_touch(n_t_sm));
    irem_cache #(.AW(18), .DW(8), .SB(1), .FILL(FILL_SMP), .STATS(STATS)) u_sm (
        .clk(clk32), .inval(inv), .cs(sm_cs), .addr(sm_ca), .dout(sm_dout), .ok(sm_ok),
        .rq_v(sm_rq_v), .rq_dem(sm_dem), .rq_line(sm_rq_line), .rq_slot(sm_rq_slot), .rq_ack(sm_ack), .rq_hold(1'b0),
        .op_rdy(sm_rdy_c), .op_v(sm_op_v), .op_upd(1'b0), .op_line(e_mh[13:0]), .op_slot(e_slot), .op_data(e_rsd), .op_be(16'hFFFF),
        .st_hit(h_hit[3*32 +: 32]), .st_miss(h_miss[3*32 +: 32]), .st_wait(h_wait[3*32 +: 32]), .st_wmax(h_wmax[3*16 +: 16]));
    assign st_hit = h_hit; assign st_miss = h_miss; assign st_wait = h_wait; assign st_wmax = h_wmax;
    assign st_touch = {n_t_sm, n_t_cp, n_t_bg};

    // ================================================================ C port plumbing (clk32 side): request queue, tag queue, answer ring (bg only)
    reg [22:0] c_rqd [0:3];
    reg [2:0]  c_rwp = 3'd0, c_rwpg = 3'd0;
    reg [23:0] c_mt [0:3];
    reg [2:0]  c_mw = 3'd0, c_sr = 3'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] c_swp_s0 = 3'd0, c_swp_s1 = 3'd0;
    reg [2:0]  c_swp_s2 = 3'd0;                                 // CDC_EXTRA: one stage more before the answer data (c_rs) is read
    wire [2:0] c_swp_c = g2b((CDC_EXTRA != 0) ? c_swp_s2 : c_swp_s1);
    reg [127:0] c_rs [0:3];
    wire [2:0] c_mn = c_mw - c_sr;
    wire c_can = (c_mn < 3'd4);
    // demands first; prefetch lines of a group only while two slots of the four stay free for a demand
    wire c_push = (bg_rq_dm ? c_can : (c_mn <= PF_MAX)) && bg_rq_v && !inv;
    assign bg_ack = c_push;
    wire        c_bsel = bg_rq_line[17];                   // the B region of the bg line address {B, off[20:4]}
    wire [22:0] c_base = c_bsel ? bl_bgb : bl_bga;
    always @(posedge clk32) begin
        c_swp_s0 <= c_swpg_u; c_swp_s1 <= c_swp_s0; c_swp_s2 <= c_swp_s1;
        if (c_push) begin
            c_rqd[c_rwp[1:0]] <= c_base + {6'd0, bg_rq_line[16:0]};
            c_mt[c_mw[1:0]] <= {bg_rq_tag, bg_rq_line};
            c_rwp <= c_rwp + 1'd1; c_rwpg <= b2g(c_rwp + 1'd1);
            c_mw <= c_mw + 1'd1;
        end
        if (c_issue) c_sr <= c_sr + 1'd1;
    end
    wire c_rhave = (c_swp_c != c_sr);
    assign c_mh = c_mt[c_sr[1:0]];
    assign c_rsd = c_rs[c_sr[1:0]];
    assign c_tag = c_mh[23:18];
    wire c_issue = c_rhave;
    assign bg_op_v = c_issue;

    // ================================================================ E port plumbing
    reg [22:0] e_rqd [0:3];
    reg [2:0]  e_rwp = 3'd0, e_rwpg = 3'd0;
    reg [19:0] e_mt [0:3];
    reg [2:0]  e_mw = 3'd0, e_sr = 3'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] e_swp_s0 = 3'd0, e_swp_s1 = 3'd0;
    reg [2:0]  e_swp_s2 = 3'd0;                                 // CDC_EXTRA: one stage more before the answer data (e_rs) is read
    wire [2:0] e_swp_c = g2b((CDC_EXTRA != 0) ? e_swp_s2 : e_swp_s1);
    reg [127:0] e_rs [0:3];
    wire [2:0] e_mn = e_mw - e_sr;
    wire e_can = (e_mn < 3'd4);
    wire [2:0] e_rqv = {sp_rq_v, sm_rq_v, cp_rq_v};      // bit 0 cpu, 1 smp, 2 spr
    wire [2:0] e_dv = e_rqv & {sp_dem, sm_dem, cp_dem};
    wire [2:0] e_pv = e_rqv & ~{sp_dem, sm_dem, cp_dem};
    reg [6:0] e_age = 7'd0;                               // a cpu demand that waited AGE clocks goes first (no starvation by the sprite walker)
    wire e_force = e_dv[0] && (e_age >= AGE);
    wire [2:0] e_sv = e_force ? 3'b001 : (|e_dv) ? e_dv : e_pv;
    wire [1:0] e_pick = e_sv[1] ? 2'd1 : e_sv[2] ? 2'd2 : 2'd0;     // smp > spr > cpu
    wire e_push = ((|e_dv) ? e_can : ((|e_pv) && e_mn <= PF_MAX)) && !inv;
    assign cp_ack = e_push && e_pick == 2'd0;
    assign sm_ack = e_push && e_pick == 2'd1;
    assign sp_ack = e_push && e_pick == 2'd2;
    wire [22:0] e_base = (e_pick == 2'd1) ? bl_smp : (e_pick == 2'd2) ? bl_spr : bl_cpu;
    wire [15:0] e_lsel = (e_pick == 2'd1) ? {2'b00, sm_rq_line} : (e_pick == 2'd2) ? sp_rq_line : {1'b0, cp_rq_line};
    wire [1:0]  e_ssel = (e_pick == 2'd1) ? sm_rq_slot : (e_pick == 2'd2) ? sp_rq_slot : cp_rq_slot;
    always @(posedge clk32) begin
        e_swp_s0 <= e_swpg_u; e_swp_s1 <= e_swp_s0; e_swp_s2 <= e_swp_s1;
        if (!e_dv[0] || (e_push && e_pick == 2'd0)) e_age <= 7'd0; else if (e_age != 7'h7F) e_age <= e_age + 1'd1;
        if (e_push) begin
            e_rqd[e_rwp[1:0]] <= e_base + {7'd0, e_lsel};
            e_mt[e_mw[1:0]] <= {e_pick, e_ssel, e_lsel};
            e_rwp <= e_rwp + 1'd1; e_rwpg <= b2g(e_rwp + 1'd1);
            e_mw <= e_mw + 1'd1;
        end
        if (e_issue) e_sr <= e_sr + 1'd1;
    end
    wire e_rhave = (e_swp_c != e_sr);
    assign quiet = (c_mn == 3'd0) && (e_mn == 3'd0);
    assign e_mh = e_mt[e_sr[1:0]];
    assign e_rsd = e_rs[e_sr[1:0]];
    wire [1:0] e_id = e_mh[19:18];
    assign e_slot = e_mh[17:16];
    wire e_tgt_rdy = (e_id == 2'd1) ? sm_rdy_c : (e_id == 2'd2) ? sp_rdy_c : cp_rdy_c;
    wire e_issue = e_rhave && e_tgt_rdy;
    assign cp_op_v = e_issue && e_id == 2'd0;
    assign sm_op_v = e_issue && e_id == 2'd1;
    assign sp_op_v = e_issue && e_id == 2'd2;

    // ================================================================ ui_clk domain
    // ---- C port
    (* ASYNC_REG = "TRUE" *) reg [2:0] c_rwp_s0 = 3'd0, c_rwp_s1 = 3'd0;
    reg [2:0] c_rrp = 3'd0;
    reg [2:0] c_swp = 3'd0, c_swpg = 3'd0;
    assign c_swpg_u = c_swpg;
    reg [2:0] c_rwp_s2 = 3'd0;                                  // CDC_EXTRA: the request c_rqd is read one ui clock later
    wire c_have = (g2b((CDC_EXTRA != 0) ? c_rwp_s2 : c_rwp_s1) != c_rrp);
    wire c_go = c_have && (!c_en || c_rdy) && !ui_rst;
    reg [2:0] c_open = 3'd0;
    reg [15:0] ui_cyc = 16'd0;
    reg [15:0] c_ts [0:3];
    reg [2:0]  c_tw = 3'd0, c_tr = 3'd0;
    wire [15:0] c_lat16 = ui_cyc - c_ts[c_tr[1:0]];
    always @(posedge ui_clk) begin
        c_rwp_s0 <= c_rwpg; c_rwp_s1 <= c_rwp_s0; c_rwp_s2 <= c_rwp_s1;
        if (ST) ui_cyc <= ui_cyc + 1'd1;
        if (ui_rst) begin
            c_en <= 1'b0; c_tw <= 3'd0; c_tr <= 3'd0;
        end else begin
            if (c_en && c_rdy) c_en <= 1'b0;
            if (c_go) begin
                c_en <= 1'b1; c_cmd <= 3'b001; c_addr_o <= {1'b0, c_rqd[c_rrp[1:0]], 3'b000};
                c_rrp <= c_rrp + 1'd1; if (ST) st_c_cmds <= st_c_cmds + 1'd1;
                if (ST) c_ts[c_tw[1:0]] <= ui_cyc;
                c_tw <= c_tw + 1'd1;
            end
            if (c_rd_valid) begin
                c_rs[c_swp[1:0]] <= c_rd_data;
                c_swp <= c_swp + 1'd1; c_swpg <= b2g(c_swp + 1'd1);
                c_tr <= c_tr + 1'd1;
                if (ST && c_lat16 > {8'd0, st_c_lat_max}) st_c_lat_max <= (c_lat16 > 16'd255) ? 8'd255 : c_lat16[7:0];
            end
            c_open <= c_open + (c_go ? 3'd1 : 3'd0) - (c_rd_valid ? 3'd1 : 3'd0);
        end
    end

    // ---- E port: reads of the caches, then the picture writer; one command at a time
    (* ASYNC_REG = "TRUE" *) reg [2:0] e_rwp_s0 = 3'd0, e_rwp_s1 = 3'd0;
    reg [2:0] e_rrp = 3'd0;
    reg [2:0] e_swp = 3'd0, e_swpg = 3'd0;
    assign e_swpg_u = e_swpg;
    reg [2:0] e_rwp_s2 = 3'd0;                                  // CDC_EXTRA: the request e_rqd is read one ui clock later
    wire e_have = (g2b((CDC_EXTRA != 0) ? e_rwp_s2 : e_rwp_s1) != e_rrp);
    localparam [1:0] E_IDLE = 2'd0, E_RD = 2'd1, E_WR = 2'd2;
    reg [1:0] es = E_IDLE;
    always @(posedge ui_clk) begin
        e_rwp_s0 <= e_rwpg; e_rwp_s1 <= e_rwp_s0; e_rwp_s2 <= e_rwp_s1;
        pw_rdy <= 1'b0;
        if (ui_rst) begin
            es <= E_IDLE; e_en <= 1'b0;
        end else begin
            if (e_en && e_rdy) begin e_en <= 1'b0; if (ST) st_e_cmds <= st_e_cmds + 1'd1; end
            case (es)
            E_IDLE: begin
                if (e_have) begin
                    e_addr <= {1'b0, e_rqd[e_rrp[1:0]], 3'b000}; e_cmd <= 3'b001; e_en <= 1'b1; es <= E_RD;
                    e_rrp <= e_rrp + 1'd1;
                end else if (pw_en && !pw_rdy) begin
                    e_wdf_mask <= 16'h0000; e_addr <= pw_addr; e_wdf_data <= pw_data;
                    e_cmd <= 3'b000; e_en <= 1'b1; es <= E_WR;
                end
            end
            E_WR: if (e_en && e_rdy) begin
                es <= E_IDLE; pw_rdy <= 1'b1;
            end
            E_RD: if (e_rd_valid) begin
                e_rs[e_swp[1:0]] <= c_rd_data;
                e_swp <= e_swp + 1'd1; e_swpg <= b2g(e_swp + 1'd1);
                es <= E_IDLE;
            end
            default: es <= E_IDLE;
            endcase
        end
    end
endmodule
