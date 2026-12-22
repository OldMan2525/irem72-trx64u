// SPDX-License-Identifier: GPL-3.0-or-later
// S3: read cache for one machine bus of the irem72 port (cs / addr / ok / dout). Derived from cps_cache.v of cps1-trx64u-dev (rtl/cps_cache.v), itself written for
// that project after cores/neogeo of TRX64U-MultiCore v0.3.6; the tested logic is unchanged. Changes: DW = 64 (a sprite strip: 8 bytes out of the 16 byte line);
// the one-line variant (cps_line) is not carried over (the samples use this cache with two sets).
//
// Machine side (one clock, clk32): the bus holds cs and a BYTE address `addr` (AW bits; the bridge builds it from the bus word address),
// the cache answers with `ok` and `dout` (DW = 8 / 16 / 32 / 64 bits, little-endian cut out of the 16-byte line). `ok` is 0 in the cycle the
// address changes (a_q != addr), 1 from the next cycle on when the line is there (hit latency: 1 clock), and then stays 1 while cs and
// the address stand (HOLD register: an install that blocks the lookup for two cycles does not drop ok or change the data).
// 2 ways, 2^SB sets, 16-byte lines, tags in block RAM (1 RAM per way), data in 4 banks x 32 bit per way, each a simple-dual-port RAM (S15), replacement: not the last hit way of the set (1 bit per set).
// Miss: FILL consecutive 16-byte lines of the aligned group are requested, the demanded one first (rq_*, the bridge arbiter acks one
// per clock); up to NP lines are pending. The answers come back as install operations (op_*): data of one line, 2 clocks in the
// port; an install of a line that is not pending (flushed meanwhile) or was poisoned is dropped.
// Coherence (UPD = 1, the VRAM caches): an update op (op_upd, 16 byte enables) rewrites the bytes of a cached line in place and
// poisons a pending fill of the same line (it may have been read before the write): the poisoned fill is dropped, the demand misses again.
// While rq_hold is high (posted writes not yet in the DDR2) no new line is requested.
// inval: level, clk domain; while high the cache is off (no hit, no request) and all tags are cleared (a sweep of 2^SB clocks, so hold
// it >= 2^SB + 2 clocks). The counters see accesses (a new address with cs): hit = served within 1 clock.
`timescale 1ns / 1ps
module irem_cache #(
    parameter AW   = 23,      // bits of the byte address
    parameter DW   = 32,      // 8, 16, 32, 64
    parameter SB   = 8,       // log2 sets (2 ways x 16 bytes x 2^SB)
    parameter FILL = 4,       // lines of an aligned group requested on a miss (1, 2, 4, 8)
    parameter NP   = 4,       // pending lines (2^SL)
    parameter SL   = 2,       // log2 NP
    parameter UPD  = 0,       // update ops (write-through coherence)
    parameter STATS = 0       // 1: the st_* counters run (bench / debug); 0: they stay 0 and cost nothing
) (
    input  wire              clk,
    input  wire              inval,
    // the bus
    input  wire              cs,
    input  wire [AW-1:0]     addr,
    output wire [DW-1:0]     dout,
    output wire              ok,
    // line requests (to the arbiter)
    output wire              rq_v,
    output wire              rq_dem,       // 1: the demanded line (first of the group), 0: a prefetch of the group
    output wire [AW-5:0]     rq_line,
    output wire [SL-1:0]     rq_slot,
    input  wire              rq_ack,
    input  wire              rq_hold,
    // install / update operations (from the bridge)
    output wire              op_rdy,
    input  wire              op_v,
    input  wire              op_upd,
    input  wire [AW-5:0]     op_line,
    input  wire [SL-1:0]     op_slot,
    input  wire [127:0]      op_data,
    input  wire [15:0]       op_be,
    // counters
    output reg  [31:0]       st_hit = 32'd0,
    output reg  [31:0]       st_miss = 32'd0,
    output reg  [31:0]       st_wait = 32'd0,      // sum of the clocks waited beyond the hit latency
    output reg  [15:0]       st_wmax = 16'd0       // longest access, clocks
);
    localparam SETS = 1 << SB;
    localparam LW   = AW - 4;
    localparam TW   = LW - SB;
    localparam [LW-1:0] FM = FILL - 1;
    localparam IW = (NP > 4) ? 3 : (NP > 2) ? 2 : 1;      // bits that index the NP pending lines (SL = slot field width of the ports, >= IW)

    integer i;
    // ------------------------------------------------------------------ tag sweep
    reg swept = 1'b0;
    reg [SB-1:0] swp = {SB{1'b0}};
    reg inv_d = 1'b0;
    always @(posedge clk) begin
        inv_d <= inval;
        if (inval && !inv_d) begin swept <= 1'b0; swp <= {SB{1'b0}}; end
        else if (!swept) begin
            swp <= swp + 1'b1;
            if (swp == SETS - 1) swept <= 1'b1;
        end
    end
    wire act = swept && !inval;

    // ------------------------------------------------------------------ operation port: ph 0 idle, 1 probe (read address = op set), 2 decide + write
    reg [1:0]    o_ph = 2'd0;
    reg          o_upd = 1'b0;
    reg [LW-1:0] o_line = {LW{1'b0}};
    reg [SL-1:0] o_slot = {SL{1'b0}};
    reg [127:0]  o_data = 128'd0;
    reg [15:0]   o_be = 16'd0;
    assign op_rdy = (o_ph == 2'd0) || (o_ph == 2'd2);
    wire [SB-1:0] o_set = o_line[SB-1:0];
    wire [TW-1:0] o_tag = o_line[LW-1:SB];
    wire ph1 = (o_ph == 2'd1);
    wire ph2 = (o_ph == 2'd2);

    // ------------------------------------------------------------------ lookup
    wire [SB-1:0] a_set = addr[SB+3:4];
    wire [SB-1:0] rd_set = ph1 ? o_set : a_set;
    reg  [AW-1:0] a_q = {AW{1'b0}};
    reg           aq_ok = 1'b0;
    reg  [TW:0]   t0_q = {(TW+1){1'b0}}, t1_q = {(TW+1){1'b0}};
    wire [127:0]  d0_q, d1_q;
    wire [TW-1:0] q_tag = a_q[AW-1:SB+4];
    wire v0 = t0_q[TW], v1 = t1_q[TW];
    wire h0 = v0 && (t0_q[TW-1:0] == q_tag);
    wire h1 = v1 && (t1_q[TW-1:0] == q_tag);
    wire same = (a_q == addr);
    wire hit_l = aq_ok && act && (h0 || h1);
    wire ok_l = cs && same && hit_l;
    // the word is cut out of each way first, then the hit way is chosen (smaller than a 128-bit way mux)
    wire [31:0] w32_0 = d0_q[32 * a_q[3:2] +: 32];
    wire [31:0] w32_1 = d1_q[32 * a_q[3:2] +: 32];
    wire [31:0] live32_0 = (DW == 32) ? w32_0 : (DW == 16) ? {16'd0, w32_0[16 * a_q[1] +: 16]} : {24'd0, w32_0[8 * a_q[1:0] +: 8]};
    wire [31:0] live32_1 = (DW == 32) ? w32_1 : (DW == 16) ? {16'd0, w32_1[16 * a_q[1] +: 16]} : {24'd0, w32_1[8 * a_q[1:0] +: 8]};
    wire [63:0] w64_0 = d0_q[64 * a_q[3] +: 64];
    wire [63:0] w64_1 = d1_q[64 * a_q[3] +: 64];
    wire [63:0] live_0 = (DW == 64) ? w64_0 : {32'd0, live32_0};
    wire [63:0] live_1 = (DW == 64) ? w64_1 : {32'd0, live32_1};
    wire [DW-1:0] live = h0 ? live_0[DW-1:0] : live_1[DW-1:0];
    always @(posedge clk) begin
        a_q <= addr;
        aq_ok <= !(ph1 || ph2);
    end

    // hold: ok stays up while cs and the address stand
    reg           hv = 1'b0;
    reg [DW-1:0]  hd = {DW{1'b0}};
    always @(posedge clk) begin
        if (ok_l) begin hv <= 1'b1; hd <= live; end
        else if (!cs || !same || !act) hv <= 1'b0;
    end
    // `same` (address of the last clock = address now) stands in for a held copy of the address: hv is cleared in the clock the address changes
    assign ok = ok_l || (hv && cs && same && act);
    assign dout = ok_l ? live : hd;

    // ------------------------------------------------------------------ pending lines, request sequence
    reg [NP-1:0]  pv = {NP{1'b0}};
    reg [NP-1:0]  pp = {NP{1'b0}};
    reg [LW-1:0]  pl [0:NP-1];
    // synthesis translate_off
    initial for (i = 0; i < NP; i = i + 1) pl[i] = {LW{1'b0}};
    // synthesis translate_on
    reg           sq_on = 1'b0;
    reg [LW-1:0]  sq_base = {LW{1'b0}}, sq_dem = {LW{1'b0}};
    reg [3:0]     sq_j = 4'd0;
    wire upd_cmp = (UPD != 0) && ph2 && o_upd;
    wire [LW-1:0] iline = sq_base | ((sq_dem + {{(LW-4){1'b0}}, sq_j}) & FM);
    wire [LW-1:0] cmp_line = upd_cmp ? o_line : (sq_on ? iline : addr[AW-1:4]);
    wire [NP-1:0] pm;
    genvar gi;
    generate for (gi = 0; gi < NP; gi = gi + 1) begin : g_pm
        assign pm[gi] = pv[gi] && (pl[gi] == cmp_line);
    end endgenerate
    wire pm_any = |pm;
    wire have_free = ~&pv;
    function [SL-1:0] ffs; input [NP-1:0] v; integer j; begin
        ffs = {SL{1'b0}};
        for (j = NP - 1; j >= 0; j = j - 1) if (!v[j]) ffs = j[SL-1:0];
    end endfunction
    wire [SL-1:0] fs = ffs(pv);
    wire [IW-1:0] fs_i = fs[IW-1:0];
    wire [IW-1:0] o_si = o_slot[IW-1:0];
    wire seq_step = sq_on && act && !upd_cmp;
    assign rq_v = seq_step && !pm_any && have_free && !rq_hold;
    assign rq_line = iline;
    assign rq_dem = (sq_j == 4'd0);
    assign rq_slot = fs;
    wire skip = seq_step && pm_any;
    wire adv = (rq_v && rq_ack) || skip;
    wire miss_det = cs && same && aq_ok && act && !(h0 || h1);
    // a new demand miss starts a sequence; during the prefetch part of a sequence it replaces it (the group left over is dropped), unless its line is the one already asked for
    reg dem_v = 1'b0;
    reg [LW-1:0] dem_line = {LW{1'b0}};
    wire addr_is_dem = dem_v && (dem_line == addr[AW-1:4]);
    wire start = miss_det && !upd_cmp && have_free && !rq_hold && ((!sq_on && !pm_any) || (sq_on && sq_j != 4'd0 && !addr_is_dem));

    // ------------------------------------------------------------------ decide (ph2): install / update
    wire m0 = v0 && (t0_q[TW-1:0] == o_tag);
    wire m1 = v1 && (t1_q[TW-1:0] == o_tag);
    reg lru [0:SETS-1];
    // synthesis translate_off
    initial for (i = 0; i < SETS; i = i + 1) lru[i] = 1'b0;
    // synthesis translate_on
    wire way_i = m0 ? 1'b0 : m1 ? 1'b1 : !v0 ? 1'b0 : !v1 ? 1'b1 : ~lru[o_set];
    // lru: one write port (a hit and an install never fall in the same clock: aq_ok is 0 while the op port works), so it is a distributed RAM
    wire        lru_we = ins_go || (ok_l && !upd_cmp);
    wire [SB-1:0] lru_wa = ins_go ? o_set : a_q[SB+3:4];
    wire        lru_wd = ins_go ? way_i : (h1 && !h0);
    wire slot_ok = pv[o_si] && (pl[o_si] == o_line);
    wire ins_go = ph2 && !o_upd && slot_ok && !pp[o_si] && act;
    wire upd_go = (UPD != 0) && ph2 && o_upd && (m0 || m1) && act;
    wire way = o_upd ? !m0 : way_i;
    wire go = ins_go || upd_go;
    wire dw0 = go && !way, dw1 = go && way;
    wire [15:0] wbe = o_upd ? o_be : 16'hFFFF;
    wire sweep_w = !swept;
    wire tw0 = (ins_go && !way_i) || sweep_w;
    wire tw1 = (ins_go &&  way_i) || sweep_w;
    wire [SB-1:0] tw_set = sweep_w ? swp : o_set;
    wire [TW:0]   tw_d = sweep_w ? {(TW+1){1'b0}} : {1'b1, o_tag};
    wire [SB-1:0] ta0 = tw0 ? tw_set : rd_set;
    wire [SB-1:0] ta1 = tw1 ? tw_set : rd_set;

    reg [TW:0] tm0 [0:SETS-1];
    reg [TW:0] tm1 [0:SETS-1];
    always @(posedge clk) begin
        if (tw0) tm0[ta0] <= tw_d;
        t0_q <= tm0[ta0];
    end
    always @(posedge clk) begin
        if (tw1) tm1[ta1] <= tw_d;
        t1_q <= tm1[ta1];
    end

    // S15: one memory per way and bank, each with one write port (installs / updates, address o_set) and one read port (rd_set): the plain simple-dual-port form. Up to S14 both ways sat in one
    // array with two read / write ports and the way as the constant top address bit; that form simulates correctly, how Vivado built it is not proven (docs/S15-reads.md).
    // A read of the set being written (ph2) is never used (aq_ok is 0 in the clock after), so its value does not matter: IREM_RAM_COLLIDE (simulation) returns garbage there.
    genvar k;
    generate for (k = 0; k < 4; k = k + 1) begin : g_bank
        reg [31:0] dm0 [0:SETS-1];
        reg [31:0] dm1 [0:SETS-1];
        reg [31:0] r0 = 32'd0, r1 = 32'd0;
        integer b0, b1;
        always @(posedge clk) begin
            if (UPD == 0) begin
                if (dw0) dm0[o_set] <= o_data[32*k +: 32];
            end else
                for (b0 = 0; b0 < 4; b0 = b0 + 1) if (dw0 && wbe[4*k+b0]) dm0[o_set][8*b0 +: 8] <= o_data[32*k+8*b0 +: 8];
`ifdef IREM_RAM_COLLIDE
            r0 <= (dw0 && o_set == rd_set) ? ~dm0[rd_set] : dm0[rd_set];
`else
            r0 <= dm0[rd_set];
`endif
        end
        always @(posedge clk) begin
            if (UPD == 0) begin
                if (dw1) dm1[o_set] <= o_data[32*k +: 32];
            end else
                for (b1 = 0; b1 < 4; b1 = b1 + 1) if (dw1 && wbe[4*k+b1]) dm1[o_set][8*b1 +: 8] <= o_data[32*k+8*b1 +: 8];
`ifdef IREM_RAM_COLLIDE
            r1 <= (dw1 && o_set == rd_set) ? ~dm1[rd_set] : dm1[rd_set];
`else
            r1 <= dm1[rd_set];
`endif
        end
        assign d0_q[32*k +: 32] = r0;
        assign d1_q[32*k +: 32] = r1;
    end endgenerate

    // ------------------------------------------------------------------ state updates
    always @(posedge clk) begin
        if (op_v && op_rdy) begin
            o_upd <= op_upd; o_line <= op_line; o_slot <= op_slot; o_data <= op_data; o_be <= op_be; o_ph <= 2'd1;
        end else if (ph1) o_ph <= 2'd2;
        else o_ph <= 2'd0;
        if (op_v && op_rdy) o_ph <= 2'd1;

        if (lru_we) lru[lru_wa] <= lru_wd;

        if (inval) begin
            pv <= {NP{1'b0}}; pp <= {NP{1'b0}}; sq_on <= 1'b0; dem_v <= 1'b0;
        end else begin
            if (ph2 && !o_upd && slot_ok) pv[o_si] <= 1'b0;
            if (upd_cmp) pp <= pp | pm;
            if (rq_v && rq_ack) begin pv[fs_i] <= 1'b1; pp[fs_i] <= 1'b0; pl[fs_i] <= iline; end
            if (ph2 && !o_upd && o_line == dem_line) dem_v <= 1'b0;
            if (start) begin
                sq_on <= 1'b1; sq_j <= 4'd0; dem_v <= 1'b1; dem_line <= addr[AW-1:4];
                sq_base <= addr[AW-1:4] & ~FM;
                sq_dem  <= addr[AW-1:4] & FM;
            end else if (sq_on && adv) begin
                if (sq_j == FILL - 1) sq_on <= 1'b0; else sq_j <= sq_j + 1'b1;
            end
        end
    end

    // ------------------------------------------------------------------ counters: an access = a new address with cs (STATS = 1)
    generate if (STATS != 0) begin : g_stats
    reg cs_d = 1'b0;
    reg [AW-1:0] ad_d = {AW{1'b0}};
    reg [15:0] wc = 16'd0;
    reg dn = 1'b1;
    reg act_d = 1'b0;
    wire new_acc = cs && act && (!cs_d || ad_d != addr || !act_d);
    wire [15:0] lat = new_acc ? 16'd0 : wc;
    always @(posedge clk) begin
        cs_d <= cs; ad_d <= addr; act_d <= act;
        if (!act) dn <= 1'b1;
        if (new_acc) begin wc <= 16'd1; dn <= 1'b0; end
        else if (cs && !dn && wc != 16'hFFFF) wc <= wc + 1'b1;
        if (cs && ok && (new_acc || !dn)) begin
            dn <= 1'b1;
            if (lat <= 16'd1) st_hit <= st_hit + 1'd1; else st_miss <= st_miss + 1'd1;
            if (lat > 16'd1) st_wait <= st_wait + {16'd0, lat - 16'd1};
            if (lat > st_wmax) st_wmax <= lat;
        end
    end
    end endgenerate
endmodule

