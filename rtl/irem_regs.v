// Derived from cps1-trx64u-dev rtl/cps_regs.v, itself derived from cores/neogeo/trx/neo_regs.v of TRX64U-MultiCore v0.3.6 (Alex/Jondalar). SPDX-License-Identifier: GPL-3.0-or-later
// S8: the register block the app sees at its core window (cw_*, cpu_clk, the bytes at 0x101A0000), the neo_regs.v protocol (ack = registered re | we, read data registered, page 6 forwarded to the host's
// pixel layer, IRQ cause W1C, PAD words low byte first) with the M72's contents. The ONE table is tools/gen_regs.py (docs/regs.md, app/irem72_regs.h, app/gateware.toml come from it).
//   000-003 ID "IR72"  004 CAPS 0xC0  005 CAPS2 0x02  006 CONTRACT 2  008-00B BUILD     010 IRQ_EN  014 IRQ_CAUSE (W1C)     020-027 DDR_CAL
//   0A0 CTRL (b0 reset hold, reset 1; b1 pause)  0A2 PADCFG  0A3 VMODE (b0 60 Hz raster + av_v60, own register, reset 1: the large-core 60 Hz recipe)  0A4 STATUS  0A5 BOARD_CFG  0A6 VIDEO_TIMING
//   0A8 DIP_A  0A9 DIP_B (MRA convention; dip_sw = ~{DIP_B, DIP_A} goes to m72)  0AC AUD_GAIN  0AE GFX_EN
//   0C0.. frame writer   0D0-0E3 region bases (cpu, spr, bga, bgb, smp)   0E4 X0  0E6 Y0   0F4 PAD1  0F6 PAD2   0F8-0FA LDR_ADDR  0FB LDR_CS  0FC LDR_DATA   150-18F ST_CNT
//   3F0 PROBE_CTL (write: snapshot; read: domains done)  400-48F probe words (S13, irem_probe.v)
//   page 6 (0x6000-0x6FFF) forwarded to the host's pixel layer; everything else reads 0 and is acknowledged.
`timescale 1ns / 1ps
module irem_regs (
    input  wire         clk,                        // cpu_clk
    input  wire         we,
    input  wire         re,
    input  wire [16:0]  addr,
    input  wire [7:0]   wdata,
    output wire [7:0]   rdata,
    output wire         ack,
    output wire         irq,
    input  wire [31:0]  build,
    input  wire [63:0]  ddr_cal,
    output wire         px_we,
    output wire         px_re,
    input  wire [7:0]   px_rdata,
    input  wire         ev_vsync,
    input  wire         ev_flip,
    input  wire         ev_frame,
    output wire [7:0]   ctrl,
    output wire         pad_swap,
    output wire         vmode60,
    output wire [7:0]   board_cfg,
    output wire [1:0]   video_timing,
    output wire [15:0]  dip_sw,                     // active low for m72: ~{DIP_B, DIP_A}
    output wire [7:0]   aud_gain,
    output wire [5:0]   gfx_en,
    output wire [15:0]  pad1,
    output wire [15:0]  pad2,
    output wire [31:0]  fb_base,
    output wire [31:0]  fb_stride,
    output wire [31:0]  cpu_base,
    output wire [31:0]  spr_base,
    output wire [31:0]  bga_base,
    output wire [31:0]  bgb_base,
    output wire [31:0]  smp_base,
    output wire [9:0]   x0,
    output wire [9:0]   y0,
    input  wire [7:0]   status,
    input  wire [7:0]   fb_latest,
    input  wire [7:0]   fb_seq,
    input  wire [15:0]  fb_over,
    input  wire [15:0]  seen_cols,
    input  wire [15:0]  seen_lines,
    input  wire [511:0] st_cnt,
    // S13: the observation block (irem_probe)
    output wire         probe_snap,                 // one clock: PROBE_CTL was written
    output wire [7:0]   probe_ra,                   // byte address in the probe words
    input  wire [7:0]   probe_q,
    input  wire [2:0]   probe_done,
    // the BRAM-region loader (irem_ldr)
    output wire         ldr_tgl,
    output wire [19:0]  ldr_saddr,
    output wire [4:0]   ldr_scs,
    output wire [7:0]   ldr_sdata
);
    // >>> generated from app/gateware.toml (tools/gen_regs.py): do not edit
    localparam [11:0] R_IDENT_ID = 12'h000;
    localparam [11:0] R_IDENT_CAPS = 12'h004;
    localparam [11:0] R_IDENT_CAPS2 = 12'h005;
    localparam [11:0] R_IDENT_CONTRACT = 12'h006;
    localparam [11:0] R_IDENT_BUILD = 12'h008;
    localparam [11:0] R_IREM_IRQ_IRQ_EN = 12'h010;
    localparam [11:0] R_IREM_IRQ_IRQ_CAUSE = 12'h014;
    localparam [11:0] R_IREM_DDR_CAL_DDR_CAL0 = 12'h020;
    localparam [11:0] R_IREM_DDR_CAL_DDR_CAL1 = 12'h024;
    localparam [11:0] R_IREM_MACHINE_CTRL = 12'h0A0;
    localparam [11:0] R_IREM_MACHINE_PADCFG = 12'h0A2;
    localparam [11:0] R_IREM_MACHINE_VMODE = 12'h0A3;
    localparam [11:0] R_IREM_MACHINE_STATUS = 12'h0A4;
    localparam [11:0] R_IREM_MACHINE_BOARD_CFG = 12'h0A5;
    localparam [11:0] R_IREM_MACHINE_VIDEO_TIMING = 12'h0A6;
    localparam [11:0] R_IREM_MACHINE_DIP_A = 12'h0A8;
    localparam [11:0] R_IREM_MACHINE_DIP_B = 12'h0A9;
    localparam [11:0] R_IREM_MACHINE_AUD_GAIN = 12'h0AC;
    localparam [11:0] R_IREM_MACHINE_GFX_EN = 12'h0AE;
    localparam [11:0] R_IREM_VIDEO_FB_LATEST = 12'h0C0;
    localparam [11:0] R_IREM_VIDEO_FRAME_SEQ = 12'h0C1;
    localparam [11:0] R_IREM_VIDEO_FB_OVERRUNS = 12'h0C2;
    localparam [11:0] R_IREM_VIDEO_FB_BASE = 12'h0C4;
    localparam [11:0] R_IREM_VIDEO_FB_STRIDE = 12'h0C8;
    localparam [11:0] R_IREM_VIDEO_SEEN_COLS = 12'h0CC;
    localparam [11:0] R_IREM_VIDEO_SEEN_LINES = 12'h0CE;
    localparam [11:0] R_IREM_MEM_CPU_BASE = 12'h0D0;
    localparam [11:0] R_IREM_MEM_SPR_BASE = 12'h0D4;
    localparam [11:0] R_IREM_MEM_BGA_BASE = 12'h0D8;
    localparam [11:0] R_IREM_MEM_BGB_BASE = 12'h0DC;
    localparam [11:0] R_IREM_MEM_SMP_BASE = 12'h0E0;
    localparam [11:0] R_IREM_WIN_X0 = 12'h0E4;
    localparam [11:0] R_IREM_WIN_Y0 = 12'h0E6;
    localparam [11:0] R_IREM_PAD_PAD1 = 12'h0F4;
    localparam [11:0] R_IREM_PAD_PAD2 = 12'h0F6;
    localparam [11:0] R_IREM_LDR_LDR_ADDR = 12'h0F8;
    localparam [11:0] R_IREM_LDR_LDR_ADDR_HI = 12'h0FA;
    localparam [11:0] R_IREM_LDR_LDR_CS = 12'h0FB;
    localparam [11:0] R_IREM_LDR_LDR_DATA = 12'h0FC;
    localparam [11:0] R_IREM_ST_ST_CNT = 12'h150;
    localparam [11:0] R_IREM_PROBE_PROBE_CTL = 12'h3F0;
    localparam [11:0] R_IREM_PROBE_PROBE = 12'h400;
    // <<< generated
    reg [7:0]  ctrl_r = 8'h01, cfg_r = 8'h00, dipa_r = 8'h00, dipb_r = 8'h00, gain_r = 8'h10;
    reg        swap_r = 1'b0, v60_r = 1'b1;
    reg [1:0]  vt_r = 2'd0;
    reg [5:0]  gfx_r = 6'h3F;
    reg [15:0] pad1_r = 16'd0, pad2_r = 16'd0;
    reg [7:0]  pad1_lo = 8'd0, pad2_lo = 8'd0;
    reg [31:0] base_r = 32'h01D00000, stride_r = 32'h00100000;
    reg [31:0] rg [0:4];                                  // cpu, spr, bga, bgb, smp bases
    reg [9:0]  x0_r = 10'd0, y0_r = 10'd0;
    reg [7:0]  irq_en = 8'd0, cause = 8'd0;
    reg [19:0] la_r = 20'd0, sa_r = 20'd0;
    reg [4:0]  lcs_r = 5'd0, scs_r = 5'd0;
    reg [7:0]  sd_r = 8'd0;
    reg        ltgl_r = 1'b0;
    reg [7:0]  q = 8'd0;
    reg        q_p6 = 1'b0, ack_r = 1'b0;
    integer k;
    initial for (k = 0; k < 5; k = k + 1) rg[k] = 32'd0;
    wire       win  = addr[16];
    wire [3:0] page = addr[15:12];
    wire [11:0] off = addr[11:0];
    wire       pg0  = !win && page == 4'h0;
    wire [7:0] ev = {ev_flip, ev_vsync, ev_frame, 5'b00000};
    // the ranges without parentheses: tools/toml_a_list.py of MultiCore v0.3.7 reads `off >= A && off < B` only
    wire in_rg = off >= R_IREM_MEM_CPU_BASE && off < R_IREM_MEM_SMP_BASE + 12'd4 && (R_IREM_MEM_SPR_BASE == R_IREM_MEM_CPU_BASE + 12'd4) && (R_IREM_MEM_BGA_BASE == R_IREM_MEM_CPU_BASE + 12'd8) && (R_IREM_MEM_BGB_BASE == R_IREM_MEM_CPU_BASE + 12'd12);
    wire [11:0] rgo = off - R_IREM_MEM_CPU_BASE;          // 0..19: register rgo[4:2], byte rgo[1:0]
    wire in_fb = off >= R_IREM_VIDEO_FB_BASE && off < R_IREM_VIDEO_FB_STRIDE + 12'd4 && (R_IREM_VIDEO_FB_STRIDE == R_IREM_VIDEO_FB_BASE + 12'd4);

    wire [11:0] pro = off - R_IREM_PROBE_PROBE;
    wire in_pr = off >= R_IREM_PROBE_PROBE && off < R_IREM_PROBE_PROBE + 12'd144;
    assign probe_ra = pro[7:0];
    assign probe_snap = we & pg0 & (off == R_IREM_PROBE_PROBE_CTL);

    assign px_we = we & ~win & (page == 4'h6);
    assign px_re = re & ~win & (page == 4'h6);
    assign ctrl = ctrl_r;       assign pad_swap = swap_r;   assign vmode60 = v60_r;
    assign board_cfg = cfg_r;   assign video_timing = vt_r; assign dip_sw = ~{dipb_r, dipa_r};
    assign aud_gain = gain_r;   assign gfx_en = gfx_r;
    assign pad1 = pad1_r;       assign pad2 = pad2_r;
    assign fb_base = base_r;    assign fb_stride = stride_r;
    assign cpu_base = rg[0];    assign spr_base = rg[1];  assign bga_base = rg[2];   assign bgb_base = rg[3];   assign smp_base = rg[4];
    assign x0 = x0_r;           assign y0 = y0_r;
    assign ack = ack_r;
    assign irq = |(irq_en & cause);
    assign rdata = q_p6 ? px_rdata : q;
    assign ldr_tgl = ltgl_r;    assign ldr_saddr = sa_r;  assign ldr_scs = scs_r;    assign ldr_sdata = sd_r;
    wire [31:0] id = 32'h32375249;                  // "IR72", byte 0 first

    always @(posedge clk) begin
        cause <= cause | ev;
        ack_r <= 1'b0;
        if (re | we) ack_r <= 1'b1;
        q_p6 <= 1'b0;
        if (re && !win && page == 4'h6) q_p6 <= 1'b1;

        if (we && pg0) begin
            case (off)
                R_IREM_IRQ_IRQ_EN: irq_en <= wdata;
                R_IREM_IRQ_IRQ_CAUSE: cause <= (cause & ~wdata) | ev;
                R_IREM_MACHINE_CTRL: ctrl_r <= wdata;
                R_IREM_MACHINE_PADCFG: swap_r <= wdata[0];
                R_IREM_MACHINE_VMODE: v60_r <= wdata[0];
                R_IREM_MACHINE_BOARD_CFG: cfg_r <= wdata;
                R_IREM_MACHINE_VIDEO_TIMING: vt_r <= wdata[1:0];
                R_IREM_MACHINE_DIP_A: dipa_r <= wdata;
                R_IREM_MACHINE_DIP_B: dipb_r <= wdata;
                R_IREM_MACHINE_AUD_GAIN: gain_r <= wdata;
                R_IREM_MACHINE_GFX_EN: gfx_r <= wdata[5:0];
                R_IREM_PAD_PAD1: pad1_lo <= wdata;
                R_IREM_PAD_PAD1 + 12'd1: pad1_r <= {wdata, pad1_lo};
                R_IREM_PAD_PAD2: pad2_lo <= wdata;
                R_IREM_PAD_PAD2 + 12'd1: pad2_r <= {wdata, pad2_lo};
                R_IREM_WIN_X0: x0_r[7:0] <= wdata;
                R_IREM_WIN_X0 + 12'd1: x0_r[9:8] <= wdata[1:0];
                R_IREM_WIN_Y0: y0_r[7:0] <= wdata;
                R_IREM_WIN_Y0 + 12'd1: y0_r[9:8] <= wdata[1:0];
                R_IREM_LDR_LDR_ADDR: la_r[7:0] <= wdata;
                R_IREM_LDR_LDR_ADDR + 12'd1: la_r[15:8] <= wdata;
                R_IREM_LDR_LDR_ADDR_HI: la_r[19:16] <= wdata[3:0];
                R_IREM_LDR_LDR_CS: lcs_r <= wdata[4:0];
                R_IREM_LDR_LDR_DATA: begin sa_r <= la_r; scs_r <= lcs_r; sd_r <= wdata; ltgl_r <= ~ltgl_r; la_r <= la_r + 20'd1; end
                default: begin
                    if (in_fb) begin
                        if (off[2] == 1'b1) base_r[8 * off[1:0] +: 8] <= wdata; else stride_r[8 * off[1:0] +: 8] <= wdata;
                    end
                    if (in_rg) rg[rgo[4:2]][8 * rgo[1:0] +: 8] <= wdata;
                end
            endcase
        end

        q <= 8'h00;
        if (pg0) begin
            case (off)
                R_IDENT_ID: q <= id[7:0];
                R_IDENT_ID + 12'd1: q <= id[15:8];
                R_IDENT_ID + 12'd2: q <= id[23:16];
                R_IDENT_ID + 12'd3: q <= id[31:24];
                R_IDENT_CAPS: q <= 8'hC0;
                R_IDENT_CAPS2: q <= 8'h02;
                R_IDENT_CONTRACT: q <= 8'h02;
                R_IDENT_BUILD: q <= build[7:0];
                R_IDENT_BUILD + 12'd1: q <= build[15:8];
                R_IDENT_BUILD + 12'd2: q <= build[23:16];
                R_IDENT_BUILD + 12'd3: q <= build[31:24];
                R_IREM_IRQ_IRQ_EN: q <= irq_en;
                R_IREM_IRQ_IRQ_CAUSE: q <= cause;
                R_IREM_DDR_CAL_DDR_CAL0: q <= ddr_cal[7:0];
                R_IREM_DDR_CAL_DDR_CAL0 + 12'd1: q <= ddr_cal[15:8];
                R_IREM_DDR_CAL_DDR_CAL0 + 12'd2: q <= ddr_cal[23:16];
                R_IREM_DDR_CAL_DDR_CAL0 + 12'd3: q <= ddr_cal[31:24];
                R_IREM_DDR_CAL_DDR_CAL1: q <= ddr_cal[39:32];
                R_IREM_DDR_CAL_DDR_CAL1 + 12'd1: q <= ddr_cal[47:40];
                R_IREM_DDR_CAL_DDR_CAL1 + 12'd2: q <= ddr_cal[55:48];
                R_IREM_DDR_CAL_DDR_CAL1 + 12'd3: q <= ddr_cal[63:56];
                R_IREM_MACHINE_CTRL: q <= ctrl_r;
                R_IREM_MACHINE_PADCFG: q <= {7'd0, swap_r};
                R_IREM_MACHINE_VMODE: q <= {7'd0, v60_r};
                R_IREM_MACHINE_STATUS: q <= status;
                R_IREM_MACHINE_BOARD_CFG: q <= cfg_r;
                R_IREM_MACHINE_VIDEO_TIMING: q <= {6'd0, vt_r};
                R_IREM_MACHINE_DIP_A: q <= dipa_r;
                R_IREM_MACHINE_DIP_B: q <= dipb_r;
                R_IREM_MACHINE_AUD_GAIN: q <= gain_r;
                R_IREM_MACHINE_GFX_EN: q <= {2'd0, gfx_r};
                R_IREM_PAD_PAD1: q <= pad1_r[7:0];
                R_IREM_PAD_PAD1 + 12'd1: q <= pad1_r[15:8];
                R_IREM_PAD_PAD2: q <= pad2_r[7:0];
                R_IREM_PAD_PAD2 + 12'd1: q <= pad2_r[15:8];
                R_IREM_VIDEO_FB_LATEST: q <= fb_latest;
                R_IREM_VIDEO_FRAME_SEQ: q <= fb_seq;
                R_IREM_VIDEO_FB_OVERRUNS: q <= fb_over[7:0];
                R_IREM_VIDEO_FB_OVERRUNS + 12'd1: q <= fb_over[15:8];
                R_IREM_VIDEO_SEEN_COLS: q <= seen_cols[7:0];   R_IREM_VIDEO_SEEN_COLS + 12'd1: q <= seen_cols[15:8];
                R_IREM_VIDEO_SEEN_LINES: q <= seen_lines[7:0]; R_IREM_VIDEO_SEEN_LINES + 12'd1: q <= seen_lines[15:8];
                R_IREM_WIN_X0: q <= x0_r[7:0];   R_IREM_WIN_X0 + 12'd1: q <= {6'd0, x0_r[9:8]};
                R_IREM_WIN_Y0: q <= y0_r[7:0];   R_IREM_WIN_Y0 + 12'd1: q <= {6'd0, y0_r[9:8]};
                R_IREM_LDR_LDR_ADDR: q <= la_r[7:0];
                R_IREM_LDR_LDR_ADDR + 12'd1: q <= la_r[15:8];
                R_IREM_LDR_LDR_ADDR_HI: q <= {4'd0, la_r[19:16]};
                R_IREM_LDR_LDR_CS: q <= {3'd0, lcs_r};
                R_IREM_PROBE_PROBE_CTL: q <= {5'd0, probe_done};
                default: begin
                    if (in_fb) q <= (off[2] == 1'b1) ? base_r[8 * off[1:0] +: 8] : stride_r[8 * off[1:0] +: 8];
                    else if (in_rg) q <= rg[rgo[4:2]][8 * rgo[1:0] +: 8];
                    else if (in_pr) q <= probe_q;
                    else if (off >= R_IREM_ST_ST_CNT && off < R_IREM_ST_ST_CNT + 12'd64) q <= st_cnt[8 * (off - R_IREM_ST_ST_CNT) +: 8];
                end
            endcase
        end
    end
endmodule
