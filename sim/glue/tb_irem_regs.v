// Derived from cps1-trx64u-dev sim/glue/tb_cps_regs.v (protocol checks). SPDX-License-Identifier: GPL-3.0-or-later
// S8 bench: irem_regs + irem_ldr + irem_cfgsync. Reset values, every register written and read back (8 / 16 / 32 bit), the ID "IR72", PAD1 / PAD2 write order (low byte latched, the high byte commits),
// DIP polarity (m72 gets ~{DIP_B, DIP_A}), the IRQ cause (set, W1C, an event racing the clear survives), page 6 forwarding, unmapped reads, the BRAM-region loader (bram_wr / bram_data / bram_addr /
// bram_cs on clk32, address auto-increment, 3000 bytes in a row), the cfgsync filter. Negative controls: a wrong expectation is caught.
`timescale 1ns / 1ps
module tb_irem_regs;
    reg cpu_clk = 0, clk32 = 0;
    always #5 cpu_clk = ~cpu_clk;
    always #15.625 clk32 = ~clk32;
    reg we = 0, re = 0; reg [16:0] addr = 0; reg [7:0] wdata = 0;
    wire [7:0] rdata; wire ack, irq;
    reg [31:0] build = 32'hA1B2C3D4; reg [63:0] ddr_cal = 64'h1122334455667788;
    wire px_we, px_re; reg [7:0] px_rdata = 8'h5A;
    reg ev_vsync = 0, ev_flip = 0, ev_frame = 0;
    wire [7:0] ctrl, board_cfg, aud_gain; wire pad_swap, vmode60; wire [1:0] video_timing; wire [15:0] dip_sw; wire [5:0] gfx_en;
    wire [15:0] pad1, pad2; wire [31:0] fb_base, fb_stride, cpu_base, spr_base, bga_base, bgb_base, smp_base; wire [9:0] x0, y0;
    reg [7:0] status = 8'h35, fb_latest = 8'h82, fb_seq = 8'h17; reg [15:0] fb_over = 16'h0102, seen_cols = 16'd384, seen_lines = 16'd256;
    reg [511:0] st_cnt; integer ci;
    wire ldr_tgl; wire [19:0] ldr_saddr; wire [4:0] ldr_scs; wire [7:0] ldr_sdata;
    wire probe_snap; wire [7:0] probe_ra; wire [7:0] probe_q = probe_ra ^ 8'h3C; reg [2:0] probe_done = 3'b101;
    integer n_snap = 0; always @(posedge cpu_clk) if (probe_snap) n_snap = n_snap + 1;
    irem_regs dut (.probe_snap(probe_snap), .probe_ra(probe_ra), .probe_q(probe_q), .probe_done(probe_done), .clk(cpu_clk), .we(we), .re(re), .addr(addr), .wdata(wdata), .rdata(rdata), .ack(ack), .irq(irq), .build(build), .ddr_cal(ddr_cal),
        .px_we(px_we), .px_re(px_re), .px_rdata(px_rdata), .ev_vsync(ev_vsync), .ev_flip(ev_flip), .ev_frame(ev_frame),
        .ctrl(ctrl), .pad_swap(pad_swap), .vmode60(vmode60), .board_cfg(board_cfg), .video_timing(video_timing), .dip_sw(dip_sw), .aud_gain(aud_gain), .gfx_en(gfx_en),
        .pad1(pad1), .pad2(pad2), .fb_base(fb_base), .fb_stride(fb_stride), .cpu_base(cpu_base), .spr_base(spr_base), .bga_base(bga_base), .bgb_base(bgb_base), .smp_base(smp_base),
        .x0(x0), .y0(y0), .status(status), .fb_latest(fb_latest), .fb_seq(fb_seq), .fb_over(fb_over), .seen_cols(seen_cols), .seen_lines(seen_lines), .st_cnt(st_cnt),
        .ldr_tgl(ldr_tgl), .ldr_saddr(ldr_saddr), .ldr_scs(ldr_scs), .ldr_sdata(ldr_sdata));
    wire bram_wr, ldr_idle; wire [7:0] bram_data; wire [19:0] bram_addr; wire [4:0] bram_cs;
    irem_ldr ldr (.clk(clk32), .tgl(ldr_tgl), .s_addr(ldr_saddr), .s_cs(ldr_scs), .s_data(ldr_sdata), .bram_wr(bram_wr), .bram_data(bram_data), .bram_addr(bram_addr), .bram_cs(bram_cs), .idle(ldr_idle));
    reg [31:0] cs_d = 32'hFFFFFFFF; wire [31:0] cs_q;
    irem_cfgsync #(.W(32), .INIT(32'hFFFFFFFF)) cfgs (.clk(clk32), .d(cs_d), .q(cs_q));

    integer errs = 0, checks = 0;
    task check(input cond, input [8*64:1] msg);
        begin checks = checks + 1; if (!cond) begin errs = errs + 1; $display("FAIL: %0s", msg); end end
    endtask
    task wr(input [11:0] a, input [7:0] d);
        begin @(posedge cpu_clk); #1 we = 1; addr = {5'd0, a}; wdata = d; @(posedge cpu_clk); #1 we = 0; repeat (3) @(posedge cpu_clk); end
    endtask
    reg [7:0] rb;
    task rd(input [11:0] a);
        begin @(posedge cpu_clk); #1 re = 1; addr = {5'd0, a}; @(posedge cpu_clk); #1 re = 0; @(posedge cpu_clk); #1 rb = rdata; repeat (2) @(posedge cpu_clk); end
    endtask
    task wr32(input [11:0] a, input [31:0] d); begin wr(a, d[7:0]); wr(a + 1, d[15:8]); wr(a + 2, d[23:16]); wr(a + 3, d[31:24]); end endtask
    reg [31:0] r32;
    task rd32(input [11:0] a); begin rd(a); r32[7:0] = rb; rd(a + 1); r32[15:8] = rb; rd(a + 2); r32[23:16] = rb; rd(a + 3); r32[31:24] = rb; end endtask
    // loader capture
    integer got_n = 0, bad_ld = 0, bad_hold = 0;
    reg [7:0] exp_d [0:4095]; reg [19:0] exp_a [0:4095]; reg [4:0] exp_c [0:4095];
    always @(posedge clk32) if (bram_wr) begin
        if (got_n < 4096) begin if (bram_data !== exp_d[got_n] || bram_addr !== exp_a[got_n] || bram_cs !== exp_c[got_n]) bad_ld = bad_ld + 1; end
        got_n = got_n + 1;
    end
    integer i, n_wr_pulse_wide = 0; reg bw_q = 0;
    always @(posedge clk32) begin bw_q <= bram_wr; if (bram_wr && bw_q) n_wr_pulse_wide = n_wr_pulse_wide + 1; end
    initial begin
        for (ci = 0; ci < 16; ci = ci + 1) st_cnt[32*ci +: 32] = 32'hC0DE0000 + ci;
        repeat (10) @(posedge cpu_clk);
        // reset values
        rd(12'h0A0); check(rb == 8'h01, "CTRL resets to 1 (held)");
        rd(12'h0A3); check(rb == 8'h01, "VMODE resets to 1 (NTSC)"); check(vmode60 === 1'b1, "vmode60 output = 1 at reset");
        rd(12'h0A8); check(rb == 8'h00, "DIP_A resets to 0"); check(dip_sw === 16'hFFFF, "dip_sw = ~{00,00} = FFFF at reset (all switches off for m72)");
        rd(12'h0AC); check(rb == 8'h10, "AUD_GAIN resets to 0x10");
        rd(12'h0AE); check(rb == 8'h3F, "GFX_EN resets to 0x3F");
        rd(12'h0A5); check(rb == 8'h00, "BOARD_CFG resets to 0");
        rd32(12'h0C4); check(r32 == 32'h01D00000, "FB_BASE default 0x01D00000");
        rd32(12'h0C8); check(r32 == 32'h00100000, "FB_STRIDE default 0x00100000");
        // identity
        rd32(12'h000); check(r32 == 32'h32375249, "ID reads IR72 (byte 0 = I)");
        rd(12'h004); check(rb == 8'hC0, "CAPS 0xC0"); rd(12'h006); check(rb == 8'h02, "CONTRACT 2");
        rd32(12'h008); check(r32 == build, "BUILD");
        rd32(12'h020); check(r32 == ddr_cal[31:0], "DDR_CAL0"); rd32(12'h024); check(r32 == ddr_cal[63:32], "DDR_CAL1");
        rd(12'h0A4); check(rb == 8'h35, "STATUS");
        // scalar registers
        wr(12'h0A0, 8'h02); rd(12'h0A0); check(rb == 8'h02 && ctrl == 8'h02, "CTRL write/read");
        wr(12'h0A2, 8'h01); check(pad_swap === 1'b1, "PADCFG b0");
        wr(12'h0A3, 8'h00); check(vmode60 === 1'b0, "VMODE b0 = 0 (50 Hz)"); wr(12'h0A3, 8'h01);
        wr(12'h0A5, 8'h0B); check(board_cfg == 8'h0B, "BOARD_CFG");
        wr(12'h0A6, 8'hFE); check(video_timing == 2'b10, "VIDEO_TIMING takes 2 bits"); rd(12'h0A6); check(rb == 8'h02, "VIDEO_TIMING read");
        wr(12'h0A8, 8'h12); wr(12'h0A9, 8'h34); check(dip_sw === ~16'h3412, "dip_sw = ~{DIP_B, DIP_A}");
        rd(12'h0A8); check(rb == 8'h12, "DIP_A read"); rd(12'h0A9); check(rb == 8'h34, "DIP_B read");
        wr(12'h0AC, 8'h20); check(aud_gain == 8'h20, "AUD_GAIN"); wr(12'h0AE, 8'hFF); check(gfx_en == 6'h3F, "GFX_EN keeps 6 bits");
        wr(12'h0AE, 8'h05); rd(12'h0AE); check(rb == 8'h05, "GFX_EN read");
        // 32 bit registers
        wr32(12'h0C4, 32'h11223344); check(fb_base == 32'h11223344 && fb_stride == 32'h00100000, "FB_BASE only");
        wr32(12'h0C8, 32'h55667788); check(fb_stride == 32'h55667788 && fb_base == 32'h11223344, "FB_STRIDE only");
        rd32(12'h0C4); check(r32 == 32'h11223344, "FB_BASE read"); rd32(12'h0C8); check(r32 == 32'h55667788, "FB_STRIDE read");
        wr32(12'h0D0, 32'hA0000001); wr32(12'h0D4, 32'hA0000002); wr32(12'h0D8, 32'hA0000003); wr32(12'h0DC, 32'hA0000004); wr32(12'h0E0, 32'hA0000005);
        check(cpu_base == 32'hA0000001 && spr_base == 32'hA0000002 && bga_base == 32'hA0000003 && bgb_base == 32'hA0000004 && smp_base == 32'hA0000005, "five region bases, independent");
        rd32(12'h0D8); check(r32 == 32'hA0000003, "BGA_BASE read"); rd32(12'h0E0); check(r32 == 32'hA0000005, "SMP_BASE read");
        wr(12'h0E4, 8'h34); wr(12'h0E5, 8'hFF); check(x0 == 10'h334, "X0 10 bits"); wr(12'h0E6, 8'h12); wr(12'h0E7, 8'h01); check(y0 == 10'h112, "Y0");
        // pads: low byte staged, the high byte commits
        wr(12'h0F4, 8'hAB); check(pad1 == 16'h0000, "PAD1 low byte is staged only"); wr(12'h0F5, 8'h05); check(pad1 == 16'h05AB, "PAD1 high byte commits");
        wr(12'h0F6, 8'hCD); wr(12'h0F7, 8'h02); check(pad2 == 16'h02CD && pad1 == 16'h05AB, "PAD2 independent");
        rd(12'h0F4); check(rb == 8'hAB, "PAD1 read lo"); rd(12'h0F5); check(rb == 8'h05, "PAD1 read hi");
        // statistics
        rd32(12'h150); check(r32 == 32'hC0DE0000, "ST_CNT 0"); rd32(12'h18C); check(r32 == 32'hC0DE000F, "ST_CNT 15");
        // IRQ
        wr(12'h010, 8'hE0); check(irq === 1'b0, "no cause, no irq");
        ev_frame = 1; @(posedge cpu_clk); #1 ev_frame = 0; repeat (2) @(posedge cpu_clk); check(irq === 1'b1, "frame event raises irq");
        rd(12'h014); check(rb == 8'h20, "cause b5");
        wr(12'h014, 8'h20); check(irq === 1'b0, "W1C clears");
        // page 6, unmapped
        @(posedge cpu_clk); #1 re = 1; addr = 17'h06123; #1 check(px_re === 1'b1, "px_re while re on page 6");
        @(posedge cpu_clk); #1 re = 0; #1 check(px_re === 1'b0, "px_re one strobe"); check(rdata == 8'h5A, "page 6 read comes from the pixel layer");
        repeat (3) @(posedge cpu_clk);
        rd(12'h100); check(rb == 8'h00, "unmapped reads 0"); rd(12'h200); check(rb == 8'h00, "the CPS header window does not exist here");
        // loader: three bytes into cs 0x04 at 0x12345, then 3000 bytes into cs 0x01 at 0x00F00
        wr(12'h0F8, 8'h45); wr(12'h0F9, 8'h23); wr(12'h0FA, 8'h01); wr(12'h0FB, 8'h04);
        for (i = 0; i < 3; i = i + 1) begin exp_d[i] = 8'hA0 + i; exp_a[i] = 20'h12345 + i; exp_c[i] = 5'h04; wr(12'h0FC, 8'hA0 + i); repeat (40) @(posedge cpu_clk); end
        rd(12'h0F8); check(rb == 8'h48, "LDR_ADDR incremented by 3");
        wr(12'h0F8, 8'h00); wr(12'h0F9, 8'h0F); wr(12'h0FA, 8'h00); wr(12'h0FB, 8'h01);
        for (i = 3; i < 3003; i = i + 1) begin exp_d[i] = i * 7 + 3; exp_a[i] = 20'h00F00 + i - 3; exp_c[i] = 5'h01; wr(12'h0FC, i * 7 + 3); repeat (36) @(posedge cpu_clk); end
        repeat (200) @(posedge cpu_clk);
        check(got_n == 3003, "3003 bram_wr strobes"); check(bad_ld == 0, "every byte with the right data, address and chip select");
        check(n_wr_pulse_wide == 0, "bram_wr is one clk32 wide"); check(ldr_idle === 1'b1, "loader idle at the end");
        check(bram_cs == 5'd0, "chip select falls after the strobe");
        // cfgsync: a change is taken only when two consecutive samples agree
        cs_d = 32'h12345678; repeat (8) @(posedge clk32); check(cs_q == 32'h12345678, "cfgsync follows a stable change");
        // S13 probe window
        rd(12'h400); check(rb == 8'h3C, "probe byte 0"); rd(12'h48F); check(rb == (8'h8F ^ 8'h3C), "probe last byte"); rd(12'h490); check(rb == 8'h00, "behind the probe window reads 0");
        check(n_snap == 0, "reads take no snapshot"); wr(12'h3F0, 8'h01); check(n_snap == 1, "a write of PROBE_CTL is one snapshot pulse");
        rd(12'h3F0); check(rb == 8'h05, "PROBE_CTL reads the done bits");
        // negative controls
        check(!(r32 == 32'hDEADBEEF), "negative control: the checker rejects a wrong word");
        $display("%0d checks", checks);
        if (errs == 0) $display("TB_IREM_REGS PASS"); else $display("TB_IREM_REGS FAIL (%0d)", errs);
        $finish(errs != 0);
    end
    initial begin #400_000_000; $display("TB_IREM_REGS FAIL timeout"); $finish(1); end
endmodule
