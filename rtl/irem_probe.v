// SPDX-License-Identifier: GPL-3.0-or-later
// S13: read-only observation of the running core for the app's "Save debug dump" (docs/S13-debug.md). Nothing here feeds back into the machine.
// Counters and latches live in the clock of what they watch (clk32, clk96, ui_clk). A snapshot (write of PROBE_CTL, cpu_clk) makes every domain copy its values into hold registers
// (irem_snap: toggle there, toggle back); the register block then reads the hold registers, which do not change until the next snapshot. A clock that does not run never answers: its bit in
// `done` stays 0 and its words keep the older values. The clock groups of the host and of irem_timing.tcl make all these crossings asynchronous.
// Word map (32 bit, little endian, byte address 4 i in the probe window; scripts/s13.py decodes it):
//  clk32   0 {releases[3:0], 4'd0, flags, 4'd0, alive32[11:0]}  flags: 0 rst32, 1 bridge ready, 2 machine in reset, 3 pause_rq, 4 m72 paused, 5 Z80 out of reset, 6 V30 READY, 7 CPU ROM access running
//          1 {sys_flags, board_cfg seen, dip_sw seen}           2 {int ack[7:0], V30 bus cycles[23:0]}     3 {IO writes[15:0], 4'd0, memory writes[11:0]}
//          4 {io_wr, io_rd, mem_wr, mem_rd, be, int_req, int_ack, 4'd0, last address[19:0]}                5 {last dout, last din}      6 {CS, IP}
//          7 lowest  8 highest CS:IP linear address (below FFFF0)          9 {din0, din1} 10 {din2, din3} 11-14 address of memory reads 0-3 after the release
//          15 Z80 bus cycles[23:0]   16 Z80 last address   17 {vblanks, frames written}   18 {lines written, BG requests}   19 {samples answered, sample requests}
//          20 loader bytes of chip selects 0-3 (4 bit each)   21 sound ROM bytes[16:0]   22 sum of the sound ROM bytes[15:0]
//          23/24 V30 bus cycles at the start / end of the last full 131 ms window without pause   25 {Z80 cycles start, end (16 bit)}   26 {vblank start, end, int ack start, end (8 bit)}
//  clk96  27 {CPU answered, CPU requests}   28 {sprite answered, requests}   29 {BG answered, alive96}   30 {5'd0, BG / sprite / CPU pending, 5'd0, last CPU ROM address[18:0]}
//  ui_clk 31 {c_ reads answered, issued}    32 {e_ reads answered, issued}   33 {e_ writes, alive_ui}
//  cpu_clk 34 {PLL lock losses[3:0], core reset edges[3:0], halt_req, reset_req, rst, locked} (live)         35 "PRB1"
//  All the 12 bit counters sit in the low / high half of a word as {4'd0, high[11:0], 4'd0, low[11:0]}. alive = clock cycles / 1024.
`timescale 1ns / 1ps

// one domain's snapshot: req_clk asks, src_clk copies d into q and answers
module irem_snap #(parameter integer W = 32) (
    input  wire         req_clk,
    input  wire         snap,            // one req_clk pulse; ignored while the last one is unanswered
    output wire         done,
    input  wire         src_clk,
    input  wire [W-1:0] d,
    output reg  [W-1:0] q = {W{1'b0}}
);
    reg rt = 1'b0;
    reg ack = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ack_s = 2'b00;
    (* ASYNC_REG = "TRUE" *) reg [2:0] req_s = 3'b000;
    always @(posedge req_clk) begin
        ack_s <= {ack_s[0], ack};
        if (snap && done) rt <= ~rt;
    end
    assign done = (ack_s[1] == rt);
    always @(posedge src_clk) begin
        req_s <= {req_s[1:0], rt};
        if (req_s[2] != req_s[1]) begin q <= d; ack <= req_s[1]; end
    end
endmodule

module irem_probe #(parameter integer WIN_BITS = 22) (        // unpaused clk32 window of words 23-26
    input  wire        cpu_clk,
    input  wire        snap,
    output wire [2:0]  done,              // {ui, clk96, clk32}
    input  wire [7:0]  rd_addr,           // byte 0..143
    output wire [7:0]  rd_data,
    input  wire        locked,
    input  wire        rst_m,
    input  wire        reset_req,
    input  wire        halt_req,
    // ---- clk32
    input  wire        clk32,
    input  wire        rst32,
    input  wire        mr,
    input  wire        rst_game,
    input  wire        pause_rq,
    input  wire [90:0] tap,               // irem_machine dbg_tap (prep_src.py --ddr)
    input  wire [31:0] csip,              // {CS, IP}
    input  wire [7:0]  cfg,
    input  wire [15:0] dip,
    input  wire        bg_req,
    input  wire [17:0] smp_addr,
    input  wire        smp_busy,
    input  wire        vblank,
    input  wire        line_tgl,
    input  wire        frame_tgl,
    input  wire        bram_wr,
    input  wire [19:0] bram_addr,
    input  wire [7:0]  bram_data,
    input  wire [4:0]  bram_cs,
    // ---- clk96
    input  wire        clk96,
    input  wire        cpu_req,
    input  wire        cpu_rdy,
    input  wire [18:0] cpu_addr,
    input  wire        spr_req,
    input  wire        spr_rdy,
    input  wire        bg_rdy,
    // ---- ui_clk
    input  wire        ui_clk,
    input  wire        c_acc,
    input  wire        c_rdv,
    input  wire        e_rd_acc,
    input  wire        e_rdv,
    input  wire        e_wr_acc
);
    // ================================================================ clk32
    reg [90:0] t = 91'd0;                 // one register stage: the taps do not lengthen the machine's paths
    reg [31:0] ci = 32'd0;
    reg        rg = 1'b1, rg_d = 1'b1;
    always @(posedge clk32) begin t <= tap; ci <= csip; rg <= rst_game; rg_d <= rg; end
    wire release_now = rg_d & ~rg;

    wire [15:0] t_din = t[15:0], t_dout = t[31:16];
    wire [19:0] t_addr = t[51:32];
    wire [1:0]  t_be = t[53:52];
    wire        t_mrd = t[54], t_mwr = t[55], t_ird = t[56], t_iwr = t[57], t_irq = t[58], t_iack = t[59];
    wire [15:0] t_zaddr = t[75:60];
    wire        t_zmreq_n = t[76], t_ziorq_n = t[77], t_zrun = t[78], t_paused = t[79], t_ready = t[81], t_memrq = t[82];
    wire [7:0]  t_sysf = t[90:83];

    reg        p_mrd = 1'b0, p_mwr = 1'b0, p_ird = 1'b0, p_iwr = 1'b0, p_iack = 1'b0, p_z = 1'b0, p_vb = 1'b0, p_ln = 1'b0, p_fr = 1'b0, p_bg = 1'b0, p_busy = 1'b0;
    wire       zact = ~t_zmreq_n | ~t_ziorq_n;
    wire       r_mrd = t_mrd & ~p_mrd, r_mwr = t_mwr & ~p_mwr, r_ird = t_ird & ~p_ird, r_iwr = t_iwr & ~p_iwr;
    wire       r_bus = r_mrd | r_mwr | r_ird | r_iwr;

    reg [9:0]  pre32 = 10'd0;
    reg [11:0] alive32 = 12'd0;
    reg [3:0]  rel = 4'd0;
    reg [23:0] bus_cnt = 24'd0, z_cnt = 24'd0;
    reg [7:0]  iack_cnt = 8'd0;
    reg [15:0] iow_cnt = 16'd0;
    reg [11:0] memwr_cnt = 12'd0, vbl_cnt = 12'd0, frm_cnt = 12'd0, line_cnt = 12'd0, bgq_cnt = 12'd0, smq_cnt = 12'd0, smd_cnt = 12'd0;
    reg [27:0] last_bus = 28'd0;          // {kind[3:0], be, irq, ack, addr}
    reg [15:0] last_dout = 16'd0, din_q = 16'd0, last_din = 16'd0, z_addr = 16'd0;
    reg [19:0] pc = 20'd0, pc_lo = 20'hFFFFF, pc_hi = 20'd0;
    reg [2:0]  nrd = 3'd0;
    reg [19:0] ra0 = 20'd0, ra1 = 20'd0, ra2 = 20'd0, ra3 = 20'd0;
    reg [15:0] rd0 = 16'd0, rd1 = 16'd0, rd2 = 16'd0, rd3 = 16'd0;
    reg [17:0] smp_q = 18'd0;
    reg [3:0]  ld0 = 4'd0, ld1 = 4'd0, ld2 = 4'd0, ld3 = 4'd0;
    reg [16:0] snd_cnt = 17'd0;
    reg [15:0] snd_sum = 16'd0;
    reg [WIN_BITS-1:0] win = {WIN_BITS{1'b0}};
    reg [23:0] w_bus0 = 24'd0, w_bus1 = 24'd0;
    reg [15:0] w_z0 = 16'd0, w_z1 = 16'd0;
    reg [7:0]  w_v0 = 8'd0, w_v1 = 8'd0, w_i0 = 8'd0, w_i1 = 8'd0;
    wire       rd_fall = p_mrd & ~t_mrd;

    always @(posedge clk32) begin
        p_mrd <= t_mrd; p_mwr <= t_mwr; p_ird <= t_ird; p_iwr <= t_iwr; p_iack <= t_iack; p_z <= zact;
        p_vb <= vblank; p_ln <= line_tgl; p_fr <= frame_tgl; p_bg <= bg_req; p_busy <= smp_busy; smp_q <= smp_addr;
        pre32 <= pre32 + 10'd1;
        if (&pre32) alive32 <= alive32 + 12'd1;
        pc <= {ci[31:16], 4'd0} + {4'd0, ci[15:0]};
        if (t_mrd | t_ird) din_q <= t_din;

        // free running (memory channels and video: they move in reset too)
        if (vblank & ~p_vb) vbl_cnt <= vbl_cnt + 12'd1;
        if (line_tgl != p_ln) line_cnt <= line_cnt + 12'd1;
        if (frame_tgl != p_fr) frm_cnt <= frm_cnt + 12'd1;
        if (bg_req & ~p_bg) bgq_cnt <= bgq_cnt + 12'd1;
        if (smp_addr != smp_q) smq_cnt <= smq_cnt + 12'd1;
        if (p_busy & ~smp_busy) smd_cnt <= smd_cnt + 12'd1;

        // since the last release of the machine (kept while it is held again)
        if (release_now) begin
            rel <= rel + 4'd1;
            bus_cnt <= 24'd0; z_cnt <= 24'd0; iack_cnt <= 8'd0; iow_cnt <= 16'd0; memwr_cnt <= 12'd0;
            pc_lo <= 20'hFFFFF; pc_hi <= 20'd0; nrd <= 3'd0; win <= {WIN_BITS{1'b0}};
            w_bus0 <= 24'd0; w_bus1 <= 24'd0; w_z0 <= 16'd0; w_z1 <= 16'd0; w_v0 <= 8'd0; w_v1 <= 8'd0; w_i0 <= 8'd0; w_i1 <= 8'd0;
        end else if (!rg) begin
            if (r_bus) begin
                bus_cnt <= bus_cnt + 24'd1;
                last_bus <= {r_iwr, r_ird, r_mwr, r_mrd, t_be, t_irq, t_iack, t_addr};
                if (pc < 20'hFFFF0) begin
                    if (pc < pc_lo) pc_lo <= pc;
                    if (pc > pc_hi) pc_hi <= pc;
                end
            end
            if (r_mwr | r_iwr) last_dout <= t_dout;
            if (p_mrd & ~t_mrd || p_ird & ~t_ird) last_din <= din_q;
            if (r_mwr) memwr_cnt <= memwr_cnt + 12'd1;
            if (r_iwr) iow_cnt <= iow_cnt + 16'd1;
            if (t_iack & ~p_iack) iack_cnt <= iack_cnt + 8'd1;
            if (zact & ~p_z) begin z_cnt <= z_cnt + 24'd1; z_addr <= t_zaddr; end
            if (rd_fall && !nrd[2]) begin
                nrd <= nrd + 3'd1;
                case (nrd[1:0])
                    2'd0: begin ra0 <= last_bus[19:0]; rd0 <= din_q; end
                    2'd1: begin ra1 <= last_bus[19:0]; rd1 <= din_q; end
                    2'd2: begin ra2 <= last_bus[19:0]; rd2 <= din_q; end
                    default: begin ra3 <= last_bus[19:0]; rd3 <= din_q; end
                endcase
            end
            if (!pause_rq && !t_paused) begin
                win <= win + 1'b1;
                if (&win) begin
                    w_bus0 <= w_bus1; w_bus1 <= bus_cnt; w_z0 <= w_z1; w_z1 <= z_cnt[15:0];
                    w_v0 <= w_v1; w_v1 <= vbl_cnt[7:0]; w_i0 <= w_i1; w_i1 <= iack_cnt;
                end
            end
        end

        // the block RAM loader writes while the machine is held: a count restarts with a byte at address 0
        if (bram_wr) begin
            if (bram_cs[0]) ld0 <= (bram_addr == 20'd0) ? 4'd1 : ld0 + 4'd1;
            if (bram_cs[1]) ld1 <= (bram_addr == 20'd0) ? 4'd1 : ld1 + 4'd1;
            if (bram_cs[2]) ld2 <= (bram_addr == 20'd0) ? 4'd1 : ld2 + 4'd1;
            if (bram_cs[3]) ld3 <= (bram_addr == 20'd0) ? 4'd1 : ld3 + 4'd1;
            if (bram_cs[4]) begin
                snd_cnt <= (bram_addr == 20'd0) ? 17'd1 : snd_cnt + 17'd1;
                snd_sum <= ((bram_addr == 20'd0) ? 16'd0 : snd_sum) + {8'd0, bram_data};
            end
        end
    end

    wire [7:0] flags = {t_memrq, t_ready, t_zrun, t_paused, pause_rq, rst_game, mr, rst32};
    localparam integer MW = 27 * 32;
    wire [MW-1:0] m_d = {
        w_v0, w_v1, w_i0, w_i1,                                    // 26
        w_z0, w_z1,                                                // 25
        8'd0, w_bus1,                                              // 24
        8'd0, w_bus0,                                              // 23
        16'd0, snd_sum,                                            // 22
        15'd0, snd_cnt,                                            // 21
        16'd0, ld3, ld2, ld1, ld0,                                 // 20
        4'd0, smd_cnt, 4'd0, smq_cnt,                              // 19
        4'd0, line_cnt, 4'd0, bgq_cnt,                             // 18
        4'd0, vbl_cnt, 4'd0, frm_cnt,                              // 17
        16'd0, z_addr,                                             // 16
        8'd0, z_cnt,                                               // 15
        12'd0, ra3, 12'd0, ra2, 12'd0, ra1, 12'd0, ra0,            // 14..11
        rd2, rd3, rd0, rd1,                                        // 10, 9
        12'd0, pc_hi,                                              // 8
        12'd0, pc_lo,                                              // 7
        ci,                                                        // 6
        last_dout, last_din,                                       // 5
        last_bus[27:20], 4'd0, last_bus[19:0],                     // 4
        iow_cnt, 4'd0, memwr_cnt,                                  // 3
        iack_cnt, bus_cnt,                                         // 2
        t_sysf, cfg, dip,                                          // 1
        rel, 4'd0, flags, 4'd0, alive32 };                         // 0
    wire [MW-1:0] m_q;
    irem_snap #(.W(MW)) sn32 (.req_clk(cpu_clk), .snap(snap), .done(done[0]), .src_clk(clk32), .d(m_d), .q(m_q));

    // ================================================================ clk96
    reg [9:0]  pre96 = 10'd0;
    reg [11:0] alive96 = 12'd0, cpq = 12'd0, cpd = 12'd0, spq = 12'd0, spd = 12'd0, bgd = 12'd0;
    reg        p_cq = 1'b0, p_cr = 1'b0, p_sq = 1'b0, p_sr = 1'b0, p_br = 1'b0, p_bq = 1'b0;
    reg        cp_p = 1'b0, sp_p = 1'b0, bg_p = 1'b0;
    reg [18:0] ca = 19'd0;
    always @(posedge clk96) begin
        pre96 <= pre96 + 10'd1;
        if (&pre96) alive96 <= alive96 + 12'd1;
        p_cq <= cpu_req; p_cr <= cpu_rdy; p_sq <= spr_req; p_sr <= spr_rdy; p_br <= bg_rdy; p_bq <= bg_req;
        if (cpu_rdy & ~p_cr) begin cpd <= cpd + 12'd1; cp_p <= 1'b0; end
        if (cpu_req & ~p_cq) begin cpq <= cpq + 12'd1; cp_p <= 1'b1; ca <= cpu_addr; end
        if (spr_rdy & ~p_sr) begin spd <= spd + 12'd1; sp_p <= 1'b0; end
        if (spr_req & ~p_sq) begin spq <= spq + 12'd1; sp_p <= 1'b1; end
        if (bg_rdy & ~p_br) begin bgd <= bgd + 12'd1; bg_p <= 1'b0; end
        if (bg_req & ~p_bq) bg_p <= 1'b1;
    end
    wire [127:0] x_d = {
        5'd0, bg_p, sp_p, cp_p, 5'd0, ca,
        4'd0, bgd, 4'd0, alive96,
        4'd0, spd, 4'd0, spq,
        4'd0, cpd, 4'd0, cpq };
    wire [127:0] x_q;
    irem_snap #(.W(128)) sn96 (.req_clk(cpu_clk), .snap(snap), .done(done[1]), .src_clk(clk96), .d(x_d), .q(x_q));

    // ================================================================ ui_clk
    reg [9:0]  preu = 10'd0;
    reg [11:0] aliveu = 12'd0, cq_n = 12'd0, ca_n = 12'd0, eq_n = 12'd0, ea_n = 12'd0, ew_n = 12'd0;
    always @(posedge ui_clk) begin
        preu <= preu + 10'd1;
        if (&preu) aliveu <= aliveu + 12'd1;
        if (c_acc) cq_n <= cq_n + 12'd1;
        if (c_rdv) ca_n <= ca_n + 12'd1;
        if (e_rd_acc) eq_n <= eq_n + 12'd1;
        if (e_rdv) ea_n <= ea_n + 12'd1;
        if (e_wr_acc) ew_n <= ew_n + 12'd1;
    end
    wire [95:0] u_d = { 4'd0, ew_n, 4'd0, aliveu, 4'd0, ea_n, 4'd0, eq_n, 4'd0, ca_n, 4'd0, cq_n };
    wire [95:0] u_q;
    irem_snap #(.W(96)) snui (.req_clk(cpu_clk), .snap(snap), .done(done[2]), .src_clk(ui_clk), .d(u_d), .q(u_q));

    // ================================================================ cpu_clk
    (* ASYNC_REG = "TRUE" *) reg [1:0] lk = 2'b00, rq = 2'b00, hl = 2'b00;
    reg       lk_d = 1'b0, rm_d = 1'b0;
    reg [3:0] lost = 4'd0, redges = 4'd0;
    always @(posedge cpu_clk) begin
        lk <= {lk[0], locked}; rq <= {rq[0], reset_req}; hl <= {hl[0], halt_req};
        lk_d <= lk[1]; rm_d <= rst_m;
        if (lk_d & ~lk[1]) lost <= lost + 4'd1;
        if (rst_m & ~rm_d) redges <= redges + 4'd1;
    end
    wire [63:0] c_d = { 32'h31425250, 20'd0, lost, redges, hl[1], rq[1], rst_m, lk[1] };

    wire [36*32-1:0] all = {c_d, u_q, x_q, m_q};
    assign rd_data = all[{rd_addr, 3'd0} +: 8];    // one indexed part select: the cheapest read mux of the forms tried (yosys)
endmodule
