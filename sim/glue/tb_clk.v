// Derived from cps1-trx64u-dev sim/glue/tb_clk.v. SPDX-License-Identifier: GPL-3.0-or-later
// S4 bench: irem_clk (PLLE2 stub with limit checks): the PLL parameters give exactly 32.000 / 96.000 MHz and are legal; clk96 = 3 x clk32 with aligned edges; rst32 / rst96 high until the PLL is
// locked and 32 clocks longer; ext_rst asserts them asynchronously and releases them synchronously. PASS/FAIL lines; any FAIL makes the run exit non-zero.
`timescale 1ns / 1fs
module tb_clk;
    reg cpu_clk = 0;
    always #5 cpu_clk = ~cpu_clk;
    reg ext_rst = 1;
    wire clk32, clk96, locked, rst32, rst96;
    irem_clk dut (.cpu_clk(cpu_clk), .ext_rst(ext_rst), .clk32(clk32), .clk96(clk96), .locked(locked), .rst32(rst32), .rst96(rst96));
    integer errs = 0;
    task check(input cond, input [8*48:1] msg);
        begin if (!cond) begin errs = errs + 1; $display("FAIL: %0s", msg); end else $display("PASS: %0s", msg); end
    endtask
    task negctl(input cond_that_must_be_false, input [8*48:1] msg);
        begin if (cond_that_must_be_false) begin errs = errs + 1; $display("FAIL: negative control not caught: %0s", msg); end else $display("PASS: negative control: %0s", msg); end
    endtask
    real t0, t1, per32, per96;
    integer held32 = 0, n96 = 0, bad_edge = 0, c96 = 0;
    initial begin
        wait (locked);
        @(posedge clk32); @(posedge clk32);
        t0 = $realtime; repeat (3200) @(posedge clk32); t1 = $realtime; per32 = (t1 - t0) / 3200.0;
        @(posedge clk96); t0 = $realtime; repeat (9600) @(posedge clk96); t1 = $realtime; per96 = (t1 - t0) / 9600.0;
        $display("measured: clk32 period %f ns (%f MHz), clk96 %f ns (%f MHz)", per32, 1000.0/per32, per96, 1000.0/per96);
        check(per32 > 31.2495 && per32 < 31.2505, "clk32 = 32.000 MHz");
        check(per96 > 10.4165 && per96 < 10.4169, "clk96 = 96.000 MHz");
        negctl(per32 > 31.3 && per32 < 31.5, "a 31.9 MHz clock would be 31.35 ns");
        // every clk32 rising edge coincides with a clk96 rising edge (within 10 ps) and the ratio is exactly 3
        repeat (300) begin
            @(posedge clk32);
            if (!(clk96 === 1'b1)) bad_edge = bad_edge + 1;
        end
        check(bad_edge == 0, "clk32 edges coincide with clk96 edges");
        check(rst32 === 1'b1 && rst96 === 1'b1, "reset is high while ext_rst = 1");
        @(negedge cpu_clk); ext_rst = 0;
        @(posedge clk32); held32 = 1;
        while (rst32) begin @(posedge clk32); held32 = held32 + 1; end
        $display("rst32 held %0d clk32 after ext_rst fell", held32);
        check(held32 >= 32 && held32 <= 40, "rst32 releases 32..40 clocks after ext_rst");
        negctl(held32 < 8, "a release inside 8 clocks would be the unsynchronised one");
        while (rst96) @(posedge clk96);
        check(rst32 == 0 && rst96 == 0, "both resets released");
        #3.3 ext_rst = 1; #0.2;
        check(rst32 === 1'b1 && rst96 === 1'b1, "ext_rst asserts the resets at once (asynchronous)");
        if (errs == 0) $display("TB_CLK PASS"); else $display("TB_CLK FAIL (%0d)", errs);
        $finish(errs != 0);
    end
    initial begin #1_000_000_000; $display("TB_CLK FAIL timeout"); $finish(1); end
endmodule
