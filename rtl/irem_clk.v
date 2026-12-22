// Derived from cps1-trx64u-dev rtl/cps_clk.v, itself derived from cores/neogeo of TRX64U-MultiCore v0.3.6 (Alex/Jondalar). SPDX-License-Identifier: GPL-3.0-or-later
// S4: the machine's clocks for the Irem M72/M84 core, from the host's 100 MHz cpu_clk: one PLLE2_BASE, VCO 960 MHz (100 / 5 x 48; PFD 20 MHz, VCO inside 800-1600 MHz),
// CLKOUT0 / 30 = 32.000 MHz (clk32: the machine, V30, Z80, YM2151, video, the DDR2 bridge's machine side) and CLKOUT1 / 10 = 96.000 MHz (clk96: the sprite walker, the SDRAM-side
// request logic of the board). Both exact from the same VCO, so they stay synchronous to each other (aligned edges: irem_mem crosses with toggle + 2 flops anyway).
// Resets: rst32 / rst96 are high while the PLL is unlocked or `ext_rst` is high (asynchronous assertion), and fall synchronously 32 clocks after the clock is stable.
// The instance is named pll_irem (the timing constraints find the clocks by that name).
`timescale 1ns / 1ps
module irem_clk (
    input  wire cpu_clk,                 // 100 MHz
    input  wire ext_rst,                 // 1 = hold the machine in reset (CTRL b0 of irem_regs, cpu_clk domain)
    output wire clk32,
    output wire clk96,
    output wire locked,
    output wire rst32,                   // active high, synchronous to clk32
    output wire rst96                    // active high, synchronous to clk96
);
    wire fb, o0, o1, fbb;
    PLLE2_BASE #(
        .BANDWIDTH("OPTIMIZED"), .STARTUP_WAIT("FALSE"),
        .CLKIN1_PERIOD(10.0), .DIVCLK_DIVIDE(5), .CLKFBOUT_MULT(48), .CLKFBOUT_PHASE(0.0),
        .CLKOUT0_DIVIDE(30), .CLKOUT0_DUTY_CYCLE(0.5), .CLKOUT0_PHASE(0.0),
        .CLKOUT1_DIVIDE(10), .CLKOUT1_DUTY_CYCLE(0.5), .CLKOUT1_PHASE(0.0)
    ) pll_irem (
        .CLKIN1(cpu_clk), .CLKFBIN(fbb), .CLKFBOUT(fb), .CLKOUT0(o0), .CLKOUT1(o1),
        .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(),
        .LOCKED(locked), .RST(1'b0), .PWRDWN(1'b0)
    );
    BUFG bg_fb (.I(fb), .O(fbb));
    BUFG bg32 (.I(o0), .O(clk32));
    BUFG bg96 (.I(o1), .O(clk96));

    wire arst = ~locked | ext_rst;
    (* ASYNC_REG = "TRUE" *) reg [1:0] s32 = 2'b11, s96 = 2'b11;
    reg [4:0] h32 = 5'd0, h96 = 5'd0;
    reg       r32 = 1'b1, r96 = 1'b1;
    always @(posedge clk32 or posedge arst) begin
        if (arst) begin s32 <= 2'b11; h32 <= 5'd0; r32 <= 1'b1; end
        else begin
            s32 <= {s32[0], 1'b0};
            if (!s32[1]) begin
                if (h32 == 5'd31) r32 <= 1'b0; else h32 <= h32 + 5'd1;
            end
        end
    end
    always @(posedge clk96 or posedge arst) begin
        if (arst) begin s96 <= 2'b11; h96 <= 5'd0; r96 <= 1'b1; end
        else begin
            s96 <= {s96[0], 1'b0};
            if (!s96[1]) begin
                if (h96 == 5'd31) r96 <= 1'b0; else h96 <= h96 + 5'd1;
            end
        end
    end
    assign rst32 = r32;
    assign rst96 = r96;
endmodule
