// SPDX-License-Identifier: GPL-3.0-or-later
// S3c: the BG tile-row store of the DDR2 bridge. Replaces the BG cache + touch path of S3 (docs/S3-mem.md section 3).
// A small fully associative store, FIFO replacement, NE entries of {key[19:0], data[31:0]} (key = {B region, tile row byte offset [20:2]}; the ROM is static, so an entry is never stale).
//  - hint (one per layer, from the layer's look-ahead, LEAD tiles = 32 x LEAD clk32 before the demand): allocate the next entry, fetch the 16 byte line from DDR2 (c_ port), keep the wanted word.
//    Duplicates are NOT merged: every hint gets its own entry, so its lifetime is NE / 2 tiles, longer than the look-ahead. A hint waits in a one-deep latch per layer while the next
//    entry is still in flight or the c_ queue has no room for a prefetch; a newer hint of the same layer overwrites it (counted as dropped).
//  - demand (the board's sdr_bg_req): the key is compared with all entries at once. A hit with data answers in two clocks, a match still in flight waits for its data, no match fetches the row
//    through the dedicated demand entry (late by the DDR2 latency: only tiles nobody hinted: the blanking, a scroll change in mid line).
// Written for this project; the request / answer protocol is that of irem_cache (the c_ queue in irem_mem.v).
`timescale 1ns / 1ps
module irem_rows #(
    parameter NE = 16                            // power of two, <= 32
) (
    input  wire         clk,
    input  wire         inval,
    input  wire         d_req,                   // one clk32 pulse: sdr_bg_req
    input  wire [19:0]  d_key,
    output reg  [31:0]  d_dq = 32'd0,
    output reg          d_tgl = 1'b0,            // toggles with every answer
    input  wire [1:0]   h_v,                     // hint pulses, layer A / B
    input  wire [39:0]  h_key,                   // {B key, A key}
    output wire         rq_v,                    // a request to the c_ queue, held until rq_ack
    output wire [17:0]  rq_line,                 // {B, off[20:4]}
    output wire [5:0]   rq_tag,                  // {demand entry, index}
    output wire         rq_dm,
    input  wire         rq_ack,
    input  wire         op_v,                    // an answer: tag + the 16 byte line
    input  wire [5:0]   op_tag,
    input  wire [127:0] op_data,
    output reg  [31:0]  st_hit = 32'd0,          // demands answered from the store
    output reg  [31:0]  st_miss = 32'd0,         // demands that fetched on their own (late)
    output reg  [31:0]  st_drop = 32'd0,         // hints lost
    output reg  [31:0]  st_hint = 32'd0          // hints allocated
);
    localparam IW = $clog2(NE);
    reg  [19:0]   et [0:NE-1];
    reg  [NE-1:0] ev = {NE{1'b0}}, evd = {NE{1'b0}};
    (* ram_style = "distributed" *) reg [31:0] dat [0:NE-1];
    reg  [IW-1:0] wp = {IW{1'b0}};
    reg  [19:0]   dmk = 20'd0;
    reg           dm_d = 1'b0, dm_rq = 1'b0;
    reg  [31:0]   dm_dat = 32'd0;
    integer i;
    initial for (i = 0; i < NE; i = i + 1) begin et[i] = 20'd0; dat[i] = 32'd0; end

    // ------------------------------------------------------------ hint latches, layer A first
    reg  [1:0]  hl_v = 2'b00;
    reg  [39:0] hl_k = 40'd0;
    wire        hsel_b = !hl_v[0];
    wire [19:0] hk = hsel_b ? hl_k[39:20] : hl_k[19:0];
    wire        hpend = ev[wp] && !evd[wp];
    wire        h_offer = (|hl_v) && !hpend && !dm_rq;
    assign rq_v    = dm_rq || h_offer;
    assign rq_dm   = dm_rq;
    assign rq_line = dm_rq ? dmk[19:2] : hk[19:2];
    assign rq_tag  = dm_rq ? 6'b100000 : {{(6 - IW){1'b0}}, wp};
    wire h_take = h_offer && rq_ack;

    // ------------------------------------------------------------ demand lookup
    localparam D_IDLE = 2'd0, D_LK = 2'd1, D_MISS = 2'd3;
    reg  [1:0]    ds = D_IDLE;
    reg  [19:0]   dk = 20'd0;
    wire [NE-1:0] mv;
    genvar g;
    generate for (g = 0; g < NE; g = g + 1) begin : g_m
        assign mv[g] = ev[g] && (et[g] == dk);
    end endgenerate
    wire [NE-1:0] mvd = mv & evd;                 // a match whose data is in (a duplicate still in flight must not make the demand wait)
    reg  [IW-1:0] seld;
    always @* begin
        seld = {IW{1'b0}};
        for (i = NE - 1; i >= 0; i = i - 1) if (mvd[i]) seld = i[IW-1:0];
    end
    wire [31:0] dat_d = dat[seld];

    wire [31:0] op_w_h = op_data[32 * et[op_tag[IW-1:0]][1:0] +: 32];
    wire [31:0] op_w_d = op_data[32 * dmk[1:0] +: 32];

    always @(posedge clk) begin
        if (op_v && !op_tag[5]) dat[op_tag[IW-1:0]] <= op_w_h;
    end

    always @(posedge clk) begin
        if (inval) begin
            // EVERY demand is answered, also in reset: the board's BG fetch arbiter (board_b_d_sdram) has no reset and waits for each rdy for ever
            if (d_req || ds != D_IDLE) begin d_dq <= 32'd0; d_tgl <= ~d_tgl; end
            ev <= {NE{1'b0}}; evd <= {NE{1'b0}}; wp <= {IW{1'b0}}; hl_v <= 2'b00; ds <= D_IDLE; dm_rq <= 1'b0; dm_d <= 1'b0;
        end else begin
            // hints in
            if (h_v[0]) begin if (hl_v[0] && !(h_take && !hsel_b)) st_drop <= st_drop + 1'd1; hl_v[0] <= 1'b1; hl_k[19:0] <= h_key[19:0]; end
            if (h_v[1]) begin if (hl_v[1] && !(h_take &&  hsel_b)) st_drop <= st_drop + 1'd1; hl_v[1] <= 1'b1; hl_k[39:20] <= h_key[39:20]; end
            if (h_take) begin
                if (!(hsel_b ? h_v[1] : h_v[0])) hl_v[hsel_b] <= 1'b0;
                et[wp] <= hk; ev[wp] <= 1'b1; evd[wp] <= 1'b0; wp <= wp + 1'd1; st_hint <= st_hint + 1'd1;
            end
            // answers in
            if (op_v) begin
                if (op_tag[5]) begin dm_dat <= op_w_d; dm_d <= 1'b1; end
                else evd[op_tag[IW-1:0]] <= 1'b1;
            end
            if (dm_rq && rq_ack) dm_rq <= 1'b0;
            // demand
            case (ds)
            D_IDLE: if (d_req) begin dk <= d_key; ds <= D_LK; end
            D_LK: begin                                   // every clock: a hit with data answers, a match in flight waits here, no match fetches
                if (|mvd) begin d_dq <= dat_d; d_tgl <= ~d_tgl; st_hit <= st_hit + 1'd1; ds <= D_IDLE; end
                else if (!(|mv)) begin dmk <= dk; dm_rq <= 1'b1; dm_d <= 1'b0; st_miss <= st_miss + 1'd1; ds <= D_MISS; end
            end
            D_MISS: if (dm_d && !dm_rq) begin d_dq <= dm_dat; d_tgl <= ~d_tgl; ds <= D_IDLE; end
            default: ds <= D_IDLE;
            endcase
            if (d_req && ds != D_IDLE) begin dk <= d_key; ds <= D_LK; dm_rq <= 1'b0; end   // never happens with the board (one request at a time)
        end
    end
endmodule
