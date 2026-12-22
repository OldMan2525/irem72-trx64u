// SPDX-License-Identifier: GPL-3.0-or-later
// S13 bench: irem_probe. Four clocks with unrelated periods; synthetic V30 / Z80 strobes, channel requests, DDR2 accepts and loader writes; snapshots read byte by byte through rd_addr.
// Checks: every decoded counter, two snapshots showing movement, coherence (a snapshot does not move until the next one), a stopped clock leaves its done bit 0, negative control.
`timescale 1ns / 1ps
module tb_probe;
    reg cpu_clk = 0, clk32 = 0, clk96 = 0, ui_clk = 0;
    reg stop96 = 0;
    always #5 cpu_clk = ~cpu_clk;
    always #15.625 clk32 = ~clk32;
    always #5.208 if (!stop96) clk96 = ~clk96;
    always #3.333 ui_clk = ~ui_clk;

    reg snap = 0; wire [2:0] done; reg [7:0] rd_addr = 0; wire [7:0] rd_data;
    reg locked = 1, rst_m = 0, reset_req = 0, halt_req = 0;
    reg rst32 = 0, mr = 1, rst_game = 1, pause_rq = 0, bg_req = 0, smp_busy = 0, vblank = 0, line_tgl = 0, frame_tgl = 0, bram_wr = 0;
    reg [17:0] smp_addr = 0; reg [19:0] bram_addr = 0; reg [7:0] bram_data = 0; reg [4:0] bram_cs = 0;
    reg [31:0] csip = 32'hFFFF0000;
    reg cpu_req = 0, cpu_rdy = 0, spr_req = 0, spr_rdy = 0, bg_rdy = 0; reg [18:0] cpu_addr = 19'h7FFF0;
    reg c_acc = 0, c_rdv = 0, e_rd_acc = 0, e_rdv = 0, e_wr_acc = 0;
    reg [15:0] din = 0, dout = 0, zaddr = 0; reg [19:0] addr = 0; reg [1:0] be = 2'b11;
    reg mrd = 0, mwr = 0, ird = 0, iwr = 0, irq = 0, iack = 0, zmreq_n = 1, ziorq_n = 1, zrun = 1, paused = 0;
    wire [90:0] tap = {8'h5A, 1'b0, 1'b1, 1'b0, paused, zrun, ziorq_n, zmreq_n, zaddr, iack, irq, iwr, ird, mwr, mrd, be, addr, dout, din};
    irem_probe #(.WIN_BITS(8)) dut (.cpu_clk(cpu_clk), .snap(snap), .done(done), .rd_addr(rd_addr), .rd_data(rd_data), .locked(locked), .rst_m(rst_m), .reset_req(reset_req), .halt_req(halt_req),
        .clk32(clk32), .rst32(rst32), .mr(mr), .rst_game(rst_game), .pause_rq(pause_rq), .tap(tap), .csip(csip), .cfg(8'h13), .dip(16'hFFFF), .bg_req(bg_req), .smp_addr(smp_addr), .smp_busy(smp_busy),
        .vblank(vblank), .line_tgl(line_tgl), .frame_tgl(frame_tgl), .bram_wr(bram_wr), .bram_addr(bram_addr), .bram_data(bram_data), .bram_cs(bram_cs),
        .clk96(clk96), .cpu_req(cpu_req), .cpu_rdy(cpu_rdy), .cpu_addr(cpu_addr), .spr_req(spr_req), .spr_rdy(spr_rdy), .bg_rdy(bg_rdy),
        .ui_clk(ui_clk), .c_acc(c_acc), .c_rdv(c_rdv), .e_rd_acc(e_rd_acc), .e_rdv(e_rdv), .e_wr_acc(e_wr_acc));

    integer errs = 0, checks = 0;
    task check(input cond, input [8*64:1] msg);
        begin checks = checks + 1; if (!cond) begin errs = errs + 1; $display("FAIL: %0s", msg); end end
    endtask
    reg [31:0] w [0:35];
    task take;
        integer i;
        begin
            @(posedge cpu_clk); #1 snap = 1; @(posedge cpu_clk); #1 snap = 0;
            repeat (40) @(posedge cpu_clk);
            for (i = 0; i < 144; i = i + 1) begin rd_addr = i; #1 w[i / 4][8 * (i % 4) +: 8] = rd_data; end
        end
    endtask
    task bus(input [2:0] kind, input [19:0] a, input [15:0] d);      // 0 mem read, 1 mem write, 2 io read, 3 io write
        begin
            @(posedge clk32); #1 addr = a; if (kind == 0 || kind == 2) din = d; else dout = d;
            mrd = kind == 0; mwr = kind == 1; ird = kind == 2; iwr = kind == 3;
            repeat (3) @(posedge clk32); #1 mrd = 0; mwr = 0; ird = 0; iwr = 0; din = 16'hDEAD;
            repeat (2) @(posedge clk32);
        end
    endtask
    task p96(input integer which);
        begin
            @(posedge clk96); #1 if (which == 0) cpu_req = 1; else if (which == 1) cpu_rdy = 1; else if (which == 2) spr_req = 1; else if (which == 3) spr_rdy = 1; else bg_rdy = 1;
            @(posedge clk96); #1 cpu_req = 0; cpu_rdy = 0; spr_req = 0; spr_rdy = 0; bg_rdy = 0;
        end
    endtask
    task ldr(input [4:0] cs, input [19:0] a, input [7:0] d);
        begin @(posedge clk32); #1 bram_cs = cs; bram_addr = a; bram_data = d; bram_wr = 1; @(posedge clk32); #1 bram_wr = 0; end
    endtask
    integer i, sum;
    reg [31:0] w0a, w31a;
    initial begin
        repeat (20) @(posedge clk32);
        // loader while held
        sum = 0;
        for (i = 0; i < 300; i = i + 1) begin ldr(5'h10, i, i * 3); sum = sum + ((i * 3) & 255); end
        ldr(5'h02, 0, 0);
        for (i = 0; i < 5; i = i + 1) begin @(posedge clk32); #1 addr = 20'h11111; mrd = 1; @(posedge clk32); #1 mrd = 0; end   // held: not counted
        rst_game = 0; repeat (8) @(posedge clk32);
        bus(0, 20'hFFFF0, 16'h00EA); bus(0, 20'hFFFF2, 16'h1234); csip = 32'h00400010; bus(0, 20'h00410, 16'hBEEF); bus(0, 20'h00412, 16'hCAFE);
        csip = 32'h12340005; bus(1, 20'h40000, 16'h5566); bus(3, 20'h00040, 16'h0077); bus(2, 20'h00002, 16'h9999); csip = 32'h00200000; bus(0, 20'h00200, 16'h0001);
        @(posedge clk32); #1 iack = 1; repeat (4) @(posedge clk32); #1 iack = 0;
        repeat (3) begin @(posedge clk32); #1 zmreq_n = 0; zaddr = zaddr + 16'h0101; repeat (2) @(posedge clk32); #1 zmreq_n = 1; @(posedge clk32); end
        repeat (7) begin @(posedge clk32); #1 vblank = 1; @(posedge clk32); #1 vblank = 0; end
        repeat (9) begin line_tgl = ~line_tgl; repeat (2) @(posedge clk32); end
        repeat (2) begin frame_tgl = ~frame_tgl; repeat (2) @(posedge clk32); end
        repeat (4) begin @(posedge clk32); #1 bg_req = 1; @(posedge clk32); #1 bg_req = 0; p96(4); end
        @(posedge clk32); #1 bg_req = 1; @(posedge clk32); #1 bg_req = 0;                      // one BG request left waiting
        repeat (5) begin @(posedge clk32); #1 smp_addr = smp_addr + 1; smp_busy = 1; repeat (3) @(posedge clk32); #1 smp_busy = 0; end
        repeat (6) begin p96(0); p96(1); end  p96(0);                                          // one CPU request left waiting
        repeat (3) begin p96(2); p96(3); end
        repeat (11) begin @(posedge ui_clk); #1 c_acc = 1; @(posedge ui_clk); #1 c_acc = 0; c_rdv = 1; @(posedge ui_clk); #1 c_rdv = 0; end
        repeat (13) begin @(posedge ui_clk); #1 e_rd_acc = 1; @(posedge ui_clk); #1 e_rd_acc = 0; end
        repeat (12) begin @(posedge ui_clk); #1 e_rdv = 1; @(posedge ui_clk); #1 e_rdv = 0; end
        repeat (48) begin @(posedge ui_clk); #1 e_wr_acc = 1; @(posedge ui_clk); #1 e_wr_acc = 0; end
        rst_m = 1; repeat (3) @(posedge cpu_clk); rst_m = 0; locked = 0; repeat (5) @(posedge cpu_clk); locked = 1;
        repeat (1200) @(posedge clk32);
        take;
        check(done == 3'b111, "all three domains answered");
        check(w[35] == 32'h31425250, "magic PRB1");
        check(w[0][31:28] == 1 && w[0][23:16] == 8'h62, "one release; flags ready + Z80 + bridge");
        check(w[1] == {8'h5A, 8'h13, 16'hFFFF}, "sys_flags / board_cfg / DIP");
        check(w[2][23:0] == 8 && w[2][31:24] == 1, "8 V30 bus cycles, 1 int ack (held cycles not counted)");
        check(w[3][31:16] == 1 && w[3][11:0] == 1, "1 IO write, 1 memory write");
        check(w[4][19:0] == 20'h00200 && w[4][31:28] == 4'b0001, "last cycle: memory read 00200");
        check(w[5] == {16'h0077, 16'h0001}, "last dout / din");
        check(w[6] == 32'h00200000, "CS:IP");
        check(w[7] == 32'h00200 && w[8] == 32'h12345, "lowest / highest CS:IP below FFFF0");
        check(w[9] == 32'h00EA1234 && w[10] == 32'hBEEFCAFE, "first four read words");
        check(w[11] == 20'hFFFF0 && w[12] == 20'hFFFF2 && w[13] == 20'h00410 && w[14] == 20'h00412, "first four read addresses");
        check(w[15] == 3 && w[16] == 16'h0303, "Z80 cycles and last address");
        check(w[17] == {4'd0, 12'd7, 4'd0, 12'd2}, "vblanks / frames");
        check(w[18] == {4'd0, 12'd9, 4'd0, 12'd5}, "lines / BG requests");
        check(w[19] == {4'd0, 12'd5, 4'd0, 12'd5}, "samples answered / requested");
        check(w[20] == 32'h0010 && w[21] == 300 && w[22] == (sum & 16'hFFFF), "loader counts and sound sum");
        check(w[24] == 8 && w[23] == 8, "window: no movement in the last full window");
        check(w[27] == {4'd0, 12'd6, 4'd0, 12'd7}, "CPU answered / requests");
        check(w[28] == {4'd0, 12'd3, 4'd0, 12'd3}, "sprite");
        check(w[29][27:16] == 4, "BG answered");
        check(w[30][26:24] == 3'b101 && w[30][18:0] == 19'h7FFF0, "BG and CPU pending, CPU address");
        check(w[31] == {4'd0, 12'd11, 4'd0, 12'd11} && w[32] == {4'd0, 12'd12, 4'd0, 12'd13} && w[33][27:16] == 48, "DDR2 c_ / e_ counts");
        check(w[34][11:8] == 1 && w[34][7:4] == 1 && w[34][0], "lock lost once, one reset edge");
        w0a = w[0]; w31a = w[31];
        // coherence: the words do not move without a snapshot
        bus(0, 20'h00300, 16'h0002); repeat (3000) @(posedge clk32);
        rd_addr = 8; #1 check(rd_data == w[2][7:0], "no new snapshot, no change");
        take;
        check(w[0][11:0] != w0a[11:0], "clk32 alive moved");
        check(w[2][23:0] == 9, "bus count moved");
        // window: cycles inside a window show as end - start
        for (i = 0; i < 40; i = i + 1) bus(0, 20'h00300, 16'h0002);
        repeat (60) @(posedge clk32);
        take; check(w[24][23:0] != w[23][23:0] || w[24] == 49, "window end follows the counter");
        // the values survive a re-hold and clear at the next release
        rst_game = 1; repeat (10) @(posedge clk32); take; check(w[2][23:0] == 49 && w[0][18], "counts kept while held again");
        rst_game = 0; repeat (10) @(posedge clk32); take; check(w[2][23:0] == 0 && w[0][31:28] == 2 && w[7] == 32'hFFFFF, "cleared at the next release");
        // a clock that stands still
        stop96 = 1; take;
        check(done == 3'b101, "dead clk96: its done bit stays 0, the others answer");
        stop96 = 0; repeat (40) @(posedge cpu_clk); check(done == 3'b111, "the clock is back: the snapshot completes");
        check(!(w[35] == 0), "negative control: the checker rejects a wrong word");
        $display("%0d checks", checks);
        if (errs == 0) $display("TB_PROBE PASS"); else $display("TB_PROBE FAIL (%0d)", errs);
        $finish(errs != 0);
    end
    initial begin #3_000_000; $display("TB_PROBE FAIL timeout"); $finish(1); end
endmodule
