// S18 bench: the A/V port's scan-out of the M72's picture. dut = cores/irem72/mono/host/av_rgb.v as tools/gen_mono.py makes it, av_rgb_ref = the unchanged file (cores/snes/mono/host/av_rgb.v, module
// renamed). Form of cores/ti99/sim/tb_avscan.v (ti99-trx64u, f18a-av-240p). SPDX-License-Identifier: GPL-3.0-or-later
//   384 x 256 at 60 Hz: (a) random pixels: every sample of the 224 rows equals the area average computed here (row r covers the source from 8r/7 to 8(r + 1)/7), no request outside the picture;
//                       (b) one lit pixel per line, line n in column n: the answer to each of the 256 lines alone: how much of it is on the screen, and how bright its brightest row is.
//   everything else (384 x 256 at 50 Hz, the application's menus at 60 and 50 Hz, other heights): pins AND memory requests are the reference's, every sys_clk of the frame.
// Run by sim/glue/run_avfit.sh, which also puts the unchanged file in the dut's place: that must FAIL. No game data: the pixels are a hash of their place.
`timescale 1ns / 1ps
module tb;
    reg cpu_clk = 0, clk = 0, ui_clk = 0;
    always #5 cpu_clk = ~cpu_clk;
    always #15.8 clk = ~clk;
    always #6.667 ui_clk = ~ui_clk;
    reg [1:0] r_std = 2'd2, vmode = 2'd0;
    reg [15:0] w = 384, h = 256, st = 768;
    reg [31:0] front = 32'h01D00000;
    reg cfg = 0, fr = 0;
    integer pat = 0;
    function [15:0] pixel(input integer y, input integer x);
        reg [31:0] v;
        begin
            if (pat == 1) pixel = (x == y) ? 16'hFFFF : 16'h0000;
            else begin v = (y * 32'd40503 + x * 32'd30011 + 32'd12345) * 32'd1103515245; pixel = v[30:15] ^ v[15:0]; end
        end
    endfunction
    integer outside = 0;
    genvar g;
    generate for (g = 0; g < 2; g = g + 1) begin : s
        wire rq, two, pair; wire [26:4] ra; wire [15:0] rs; wire [7:0] n; reg done = 0; reg wa = 0, wb = 0; reg [8:0] wi = 0; reg [127:0] wd = 0;
        wire [7:0] ro, go, bo; wire sy, fbo;
        reg [2:0] rqs = 0; integer k, i, y, x; reg [31:0] a;
        if (g == 0) begin : d
            av_rgb u (.cpu_clk(cpu_clk), .r_mode(2'd1), .r_std(r_std), .r_col(2'd0), .r_ctrl(7'h03), .r_w(w), .r_h(h), .r_stride(st), .r_front(front), .r_back(front),
                .cfg_tgl(cfg), .front_tgl(fr), .back_tgl(1'b0), .pix_y(9'd0), .vmode(vmode), .a_rq_tgl(rq), .a_rq_addr(ra), .a_rq_stride(rs), .a_rq_n(n), .a_rq_two(two), .a_rq_pair(pair),
                .a_done_tgl(done), .ui_clk(ui_clk), .a_we_a(wa), .a_we_b(wb), .a_wa(wi), .a_wd(wd), .clk(clk), .r_o(ro), .g_o(go), .b_o(bo), .syn_n(sy), .fb(fbo), .x_hs(), .x_cs(), .x_de(), .x_v60(), .x_rgb());
        end else begin : d
            av_rgb_ref u (.cpu_clk(cpu_clk), .r_mode(2'd1), .r_std(r_std), .r_col(2'd0), .r_ctrl(7'h03), .r_w(w), .r_h(h), .r_stride(st), .r_front(front), .r_back(front),
                .cfg_tgl(cfg), .front_tgl(fr), .back_tgl(1'b0), .pix_y(9'd0), .vmode(vmode), .a_rq_tgl(rq), .a_rq_addr(ra), .a_rq_stride(rs), .a_rq_n(n), .a_rq_two(two), .a_rq_pair(pair),
                .a_done_tgl(done), .ui_clk(ui_clk), .a_we_a(wa), .a_we_b(wb), .a_wa(wi), .a_wd(wd), .clk(clk), .r_o(ro), .g_o(go), .b_o(bo), .syn_n(sy), .fb(fbo), .x_hs(), .x_cs(), .x_de(), .x_v60(), .x_rgb());
        end
        always @(posedge ui_clk) rqs <= {rqs[1:0], rq};
        initial forever begin
            @(posedge ui_clk);
            if (rqs[2] != rqs[1]) begin
                repeat (100) @(posedge ui_clk);                                // the DDR2's answer, late
                a = {5'd0, ra, 4'd0} - front;
                for (k = 0; k < n * (two ? 2 : 1); k = k + 1) begin
                    y = a / st + (k < n ? 0 : rs / st); x = 8 * (k < n ? k : k - n);
                    if (g == 0 && chk && (y < 0 || y >= h || a % st != 0)) outside = outside + 1;
                    @(posedge ui_clk); #1; wa = k < n; wb = k >= n; wi = {pair, 8'd0} | (k < n ? k : k - n);
                    for (i = 0; i < 8; i = i + 1) wd[16*i +: 16] = pixel(y, x + i);
                end
                @(posedge ui_clk); #1; wa = 0; wb = 0; done = ~done;
            end
        end
    end endgenerate
    wire [77:0] pins_d = {s[0].ro, s[0].go, s[0].bo, s[0].sy, s[0].fbo, s[0].rq, s[0].ra, s[0].rs, s[0].n, s[0].two, s[0].pair};
    wire [77:0] pins_r = {s[1].ro, s[1].go, s[1].bo, s[1].sy, s[1].fbo, s[1].rq, s[1].ra, s[1].rs, s[1].n, s[1].two, s[1].pair};
    wire        de  = s[0].d.u.g_port.port.de;                                 // what goes into the port's encoder (before the 11/16 level)
    wire [23:0] rgb = s[0].d.u.g_port.port.rgb;

    integer errs = 0, diffs = 0, samples = 0, lit = 0, base = 0; reg chk = 0, model = 0;
    // the picture by its rows and samples
    integer row = -1, smp = 0, rows = 0, bad = 0, first_ly = -1, last_ly = -1, x, l, c, ov, i;
    integer tot [0:255], best [0:255], share [0:255];
    reg de_q = 0; reg [15:0] p; integer er, eg, eb, l0;
    function integer lap(input integer r, input integer ln);                   // sevenths of a line: row r is [8r, 8r + 8), line ln is [7 ln, 7 ln + 7)
        integer lo, hi;
        begin
            lo = (8 * r > 7 * ln) ? 8 * r : 7 * ln; hi = (8 * r + 8 < 7 * ln + 7) ? 8 * r + 8 : 7 * ln + 7;
            lap = hi > lo ? hi - lo : 0;
        end
    endfunction
    always @(negedge clk) if (chk) begin
        samples = samples + 1; if (rgb != 0 && de) lit = lit + 1;
        if (pins_d !== pins_r) diffs = diffs + 1;
        if (de && !de_q) begin row = row + 1; smp = 0; rows = rows + 1; if (first_ly < 0) first_ly = s[0].d.u.ly; last_ly = s[0].d.u.ly; end
        if (de && model) begin
            x = (smp * 384) / 1440; er = 0; eg = 0; eb = 0; l0 = (8 * row) / 7;
            for (l = l0; l < l0 + 3; l = l + 1) if (l < 256) begin
                ov = lap(row, l); p = pixel(l, x); if (smp == 0) share[l] = share[l] + ov;
                er = er + ov * {p[15:11], p[15:13]}; eg = eg + ov * {p[10:5], p[10:9]}; eb = eb + ov * {p[4:0], p[4:2]};
            end
            if (rgb !== {er[10:3], eg[10:3], eb[10:3]}) bad = bad + 1;
            if (pat == 1 && x < 256 && smp == (x * 1440) / 384 + 2) begin      // column x's own line, seen once a row
                tot[x] = tot[x] + rgb[15:8]; if (rgb[15:8] > best[x]) best[x] = rgb[15:8];
            end
        end
        if (de) smp = smp + 1;
        de_q = de;
    end
    task frame; begin @(posedge clk); while (!(s[0].d.u.ly == 9'd0 && s[0].d.u.hc == 12'd1)) @(posedge clk); @(posedge clk); end endtask
    task run(input integer ww, hh, input [31:0] fa, input [1:0] sd, vm, input integer pt);
        begin
            w = ww; h = hh; st = 2 * ww; front = fa; r_std = sd; vmode = vm; pat = pt; @(posedge cpu_clk); #1 cfg = ~cfg; fr = ~fr;
            frame;                                                             // from the first whole frame after the change
            for (i = 0; i < 256; i = i + 1) begin tot[i] = 0; best[i] = 0; share[i] = 0; end
            diffs = 0; samples = 0; lit = 0; bad = 0; row = -1; rows = 0; first_ly = -1; outside = 0; de_q = 0; chk = 1; frame; chk = 0;
        end
    endtask
    task same(input [8*44:1] nm, input integer ww, hh, input [31:0] fa, input [1:0] sd, vm, input integer xrows);
        begin
            run(ww, hh, fa, sd, vm, 0);
            if (diffs != 0 || rows != xrows || samples < 500000 || lit < 100000) begin
                errs = errs + 1; $display("FAIL %0s: %0d of %0d samples differ from the unchanged module, %0d rows (%0d expected)", nm, diffs, samples, rows, xrows); end
            else $display("ok   %0s: identical (%0d samples, pins and requests), %0d rows", nm, samples, rows);
        end
    endtask
    task game(input [8*44:1] nm, input [31:0] fa, input [1:0] vm);
        integer dark, dim, cut;
        begin
            model = 1; run(384, 256, fa, 2, vm, 0); cut = 0;
            for (i = 0; i < 256; i = i + 1) if (share[i] != 7) cut = cut + 1;
            if (rows != 224 || first_ly != 26 || last_ly != 249 || bad != 0 || outside != 0 || cut != 0 || lit < 200000) begin
                errs = errs + 1; $display("FAIL %0s: %0d rows (lines %0d..%0d), %0d samples are not the 8:7 average, %0d reads outside the picture", nm, rows, first_ly, last_ly, bad, outside); end
            else $display("ok   %0s: 224 rows on lines 26..249, every sample the 8:7 average, no read outside the picture", nm);
            run(384, 256, fa, 2, vm, 1); dark = 0; dim = 255;
            for (i = 0; i < 256; i = i + 1) begin if (tot[i] < 221) dark = dark + 1; if (best[i] < dim) dim = best[i]; end      // 7/8 of 255 = 223, two rows rounded down
            if (dark != 0 || dim < 126) begin errs = errs + 1; $display("FAIL %0s: %0d of 256 lines missing or weak; line 0: %0d, line 255: %0d (of 223)", nm, dark, tot[0], tot[255]); end
            else $display("ok   %0s: all 256 lines on the screen, each 7/8 of a row (line 0: %0d, line 255: %0d of 223); the weakest line's best row is %0d of 255", nm, tot[0], tot[255], dim);
            model = 0;
        end
    endtask
    initial begin
        #200;
        frame;
        game("game 384 x 256, 60 Hz", 32'h01D00000, 0);
        same("menu 960 x 540, 60 Hz, after the game", 960, 540, 32'h00400000, 2, 0, 224);
        game("game, last buffer, System Mode NTSC", 32'h01DC0000, 1);
        same("menu 640 x 480, 60 Hz", 640, 480, 32'h00400000, 2, 0, 224);
        same("menu 960 x 540, 50 Hz", 960, 540, 32'h00400000, 1, 0, 270);
        same("game 384 x 256, 50 Hz", 384, 256, 32'h01D00000, 1, 0, 256);
        same("game 384 x 256, 50 Hz, System Mode NTSC", 384, 256, 32'h01D40000, 1, 1, 256);
        same("384 x 240, 60 Hz", 384, 240, 32'h01D00000, 2, 0, 240);
        same("384 x 264, 60 Hz", 384, 264, 32'h01D00000, 2, 0, 240);
        if (errs == 0) $display("PASS avfit"); else $display("FAIL avfit: %0d", errs);
        $finish;
    end
endmodule
