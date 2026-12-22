// SPDX-License-Identifier: GPL-3.0-or-later
// S3 bench: the look-ahead hint of board_b_d_layer in the --ddr tree (prep_src.py --ddr, LOOKAHEAD = 1). Random tile attributes (hash, no game data), random scroll, NL 0/1, m84 0/1, lines with random SV.
// For every tile whose demand (sdr_req at SH[2:0]==1) is preceded by a hint LEAD (4) tiles earlier, the hint address must equal the demand address. Counts compared / mismatching / hinted tiles per line.
// Also checks LOOKAHEAD = 0 (the upstream behaviour): no hint pulse and the demands equal those of the LOOKAHEAD = 1 instance (a second instance, same stimulus). Verdict lines: RESULT la ..., PASS/FAIL.
`timescale 1ns/1ps
module tb_layer_la #(parameter bit NL = 0, parameter bit M84 = 0, parameter LINES = 40);
    reg clk = 0; always #15.625 clk = ~clk;
    reg [1:0] ph = 0; reg ce = 0;
    always @(posedge clk) begin ph <= ph + 2'd1; ce <= (ph == 2'd3); end
    reg [8:0] he = 0; reg [8:0] ve = 9'd20;
    wire [8:0] HE = he;
    reg vsck = 0, hsck = 0; reg [15:0] io_din = 0; reg [1:0] io_be = 2'b00;
    ssbus_if s0(), s1(), s2(), s3(), s4(), t0(), t1(), t2(), t3(), t4();
    wire [3:0] bit1, bit0; wire [3:0] col1, col0; wire cp15a, cp8a, cp15b, cp8b;
    wire [15:0] dout1, dout0; wire wr_ready1, wr_ready0;
    wire [20:0] sa1, sa0; wire sr1, sr0; wire hv1, hv0; wire [20:0] ha1, ha0;
    board_b_d_layer #(.SS_IDX_RAM0(0), .LOOKAHEAD(1'b1)) dut1 (.CLK_32M(clk), .CE_PIX(ce), .DIN(16'd0), .DOUT(dout1), .A(20'd0), .RD(1'b0), .WR(1'b0), .WR_WAIT(1'b0), .wr_ready(wr_ready1),
        .IO_DIN(io_din), .IO_BE(io_be), .VSCK(vsck), .HSCK(hsck), .NL(NL), .VE(ve), .HE(HE), .BIT(bit1), .COL(col1), .CP15(cp15a), .CP8(cp8a),
        .sdr_data(32'd0), .sdr_addr(sa1), .sdr_req(sr1), .sdr_rdy(1'b0), .enabled(1'b1), .paused(1'b0), .m84(M84), .hint_v(hv1), .hint_addr(ha1),
        .ssbus_ram0(s0), .ssbus_ram1(s1), .ssbus_ram2(s2), .ssbus_ram3(s3), .ssbus_regs(s4), .ss_restore(1'b0));
    board_b_d_layer #(.SS_IDX_RAM0(0), .LOOKAHEAD(1'b0)) dut0 (.CLK_32M(clk), .CE_PIX(ce), .DIN(16'd0), .DOUT(dout0), .A(20'd0), .RD(1'b0), .WR(1'b0), .WR_WAIT(1'b0), .wr_ready(wr_ready0),
        .IO_DIN(io_din), .IO_BE(io_be), .VSCK(vsck), .HSCK(hsck), .NL(NL), .VE(ve), .HE(HE), .BIT(bit0), .COL(col0), .CP15(cp15b), .CP8(cp8b),
        .sdr_data(32'd0), .sdr_addr(sa0), .sdr_req(sr0), .sdr_rdy(1'b0), .enabled(1'b1), .paused(1'b0), .m84(M84), .hint_v(hv0), .hint_addr(ha0),
        .ssbus_ram0(t0), .ssbus_ram1(t1), .ssbus_ram2(t2), .ssbus_ram3(t3), .ssbus_regs(t4), .ss_restore(1'b0));
    function [7:0] hsh(input integer i, input integer k);
        reg [31:0] x;
        begin x = i * 32'h9E3779B1 + k * 32'h85EBCA6B + 32'h1234567; x = x ^ (x >> 15); x = x * 32'h2C1B3C6D; x = x ^ (x >> 12); hsh = x[7:0]; end
    endfunction
    integer i, line, errs = 0, cmp = 0, bad = 0, hints = 0, dem = 0, dem_diff = 0, hint_in_la0 = 0, stray = 0;
    reg [20:0] hint_t [0:63]; reg hint_ok [0:63];
    always @(posedge clk) begin
        if (hv0) hint_in_la0 = hint_in_la0 + 1;
        if (hv1) begin
            hints = hints + 1;
            hint_t[NL ? ((dut1.SH[8:3] - 6'd4) & 6'h3F) : ((dut1.SH[8:3] + 6'd4) & 6'h3F)] = ha1;
            hint_ok[NL ? ((dut1.SH[8:3] - 6'd4) & 6'h3F) : ((dut1.SH[8:3] + 6'd4) & 6'h3F)] = 1'b1;
        end
        if (sr1) begin
            dem = dem + 1;
            if (hint_ok[dut1.SH[8:3]]) begin cmp = cmp + 1; if (hint_t[dut1.SH[8:3]] !== sa1) begin bad = bad + 1; if (bad < 6) $display("MISMATCH tile %0d hint %h demand %h line %0d", dut1.SH[8:3], hint_t[dut1.SH[8:3]], sa1, line); end end
            hint_ok[dut1.SH[8:3]] = 1'b0;
        end
        if (sr1 !== sr0 || (sr1 && sa1 !== sa0)) dem_diff = dem_diff + 1;
    end
    initial begin
        for (i = 0; i < 64; i = i + 1) hint_ok[i] = 0;
        // tile RAMs (4 banks of 4096 x 8), the same in both instances: index = {SV[8:3], SH[8:3]}
        for (i = 0; i < 4096; i = i + 1) begin
            dut1.ram_00.ram[i] = hsh(i, 0); dut1.ram_01.ram[i] = hsh(i, 1); dut1.ram_10.ram[i] = hsh(i, 2); dut1.ram_11.ram[i] = hsh(i, 3);
            dut0.ram_00.ram[i] = hsh(i, 0); dut0.ram_01.ram[i] = hsh(i, 1); dut0.ram_10.ram[i] = hsh(i, 2); dut0.ram_11.ram[i] = hsh(i, 3);
        end
        repeat (8) @(posedge clk);
        // scroll registers: adj_v / adj_h through the IO strobes
        io_din = 16'd37; io_be = 2'b11; @(posedge clk); hsck = 1; @(posedge clk); hsck = 0;
        io_din = 16'd101; @(posedge clk); vsck = 1; @(posedge clk); vsck = 0; io_be = 2'b00;
        repeat (4) @(posedge clk);
        for (line = 0; line < LINES; line = line + 1) begin
            ve = 9'd8 + line;
            if (line == 13) for (i = 0; i < 64; i = i + 1) hint_ok[i] = 1'b0;     // the scroll register changed after line 12: the tail hints of line 12 used the old scroll (best effort, not compared)
            for (i = 0; i < 512; i = i + 1) begin
                @(posedge clk); while (!ce) @(posedge clk);
                he <= NL ? (9'd511 - i[8:0]) : i[8:0];
            end
            if (line == 12) begin io_din = 16'd203; io_be = 2'b11; hsck = 1; @(posedge clk); hsck = 0; io_be = 2'b00; end
        end
        $display("RESULT la NL=%0d M84=%0d lines %0d demands %0d hints %0d compared %0d mismatches %0d  LOOKAHEAD=0 instance: hints %0d, demand differences vs la=1 %0d", NL, M84, LINES, dem, hints, cmp, bad, hint_in_la0, dem_diff);
        if (bad == 0 && cmp > LINES * 55 && hint_in_la0 == 0 && dem_diff == 0 && hints > LINES * 50) $display("RESULT PASS"); else $display("RESULT FAIL");
        $finish;
    end
endmodule
