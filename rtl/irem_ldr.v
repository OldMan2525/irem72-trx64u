// SPDX-License-Identifier: GPL-3.0-or-later
// S8: the cpu_clk side of the BRAM-region loader (irem_regs registers ldr_addr / ldr_cs / ldr_data) into m72's clk_bram bus (clk_bram = clk32, bram_wr one clock, bram_data / bram_addr / bram_cs held).
// irem_regs captures {addr, cs, data} into shadow registers at the write of ldr_data and flips `tgl`; the shadows do not change until the next ldr_data write (>= 1 us later by the app's contract,
// the register bus gives that anyway), so they are stable when this module has seen the toggle (2 flops + edge). Written for this project.
`timescale 1ns / 1ps
module irem_ldr (
    input  wire        clk,            // clk32 (= clk_bram)
    input  wire        tgl,            // cpu_clk toggle
    input  wire [19:0] s_addr,
    input  wire [4:0]  s_cs,
    input  wire [7:0]  s_data,
    output reg         bram_wr = 1'b0,
    output reg  [7:0]  bram_data = 8'd0,
    output reg  [19:0] bram_addr = 20'd0,
    output reg  [4:0]  bram_cs = 5'd0,
    output wire        idle
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] t_s = 2'b00;
    reg t_d = 1'b0;
    reg [1:0] busy = 2'd0;
    always @(posedge clk) begin
        t_s <= {t_s[0], tgl}; t_d <= t_s[1];
        bram_wr <= 1'b0;
        if (busy != 2'd0) busy <= busy - 2'd1;
        if (t_s[1] != t_d) begin
            bram_data <= s_data; bram_addr <= s_addr; bram_cs <= s_cs; busy <= 2'd3;
        end else if (busy == 2'd2) bram_wr <= 1'b1;      // the bus is stable for one clock before the strobe
        if (busy == 2'd1) bram_cs <= 5'd0;                // the chip selects fall after the strobe
    end
    assign idle = (busy == 2'd0) && (t_s[1] == t_d);
endmodule
