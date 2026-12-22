// Derived from cps1-trx64u-dev sim/glue/tb_cps_pad.v. SPDX-License-Identifier: GPL-3.0-or-later
// S7 bench: irem_pad. Every source drives every function, one at a time, and nothing else moves: the C64 joystick 1 / 2 (4 directions + fire), the C64 keys (buttons 2-4, Start, Coin, Service of
// both players), the app's PAD1 / PAD2 words (11 bits each), the port swap, OR of sources, the polarity at m72's inputs (active low, service active high), idle = all inactive.
`timescale 1ns / 1ps
module tb_irem_pad;
    reg clk = 0; always #15.625 clk = ~clk;
    reg [4:0] joy1 = 0, joy2 = 0; reg [63:0] keys = 0; reg swap = 0; reg [15:0] app1 = 0, app2 = 0;
    wire [3:0] pj1, pj2, pb1, pb2; wire [1:0] st, coin; wire service;
    irem_pad dut (.clk(clk), .joy1(joy1), .joy2(joy2), .keys(keys), .swap(swap), .app1(app1), .app2(app2), .p1_joystick(pj1), .p2_joystick(pj2), .p1_buttons(pb1), .p2_buttons(pb2),
        .start_buttons(st), .coin(coin), .service(service));
    integer errs = 0, checks = 0;
    // pressed vector: player word of 8 bits (b0 right, b1 left, b2 down, b3 up, b4..b7 buttons 1..4) from m72's {up,down,left,right} / {a,b,x,y} (active low)
    function [7:0] word(input [3:0] j, input [3:0] b);
        word = {~b[0], ~b[1], ~b[2], ~b[3], ~j[3], ~j[2], ~j[1], ~j[0]};   // j = {up,down,left,right}: j[0] right ... j[3] up ; b[3] = button 1
    endfunction
    function [24:0] pressed(input dummy);
        pressed = {service, ~coin, ~st, 2'b00, word(pj2, pb2), 2'b00, word(pj1, pb1)};
    endfunction
    localparam integer B_J1 = 0, B_J2 = 10, B_S1 = 20, B_S2 = 21, B_C1 = 22, B_C2 = 23, B_SV = 24;
    // the unused outputs are inactive
    task settle; begin repeat (4) @(posedge clk); #1; end endtask
    task expect_only(input integer bitn, input [8*40:1] name);
        reg [24:0] got, want;
        begin
            want = 25'd0; if (bitn >= 0) want[bitn] = 1'b1;
            settle; got = pressed(0); checks = checks + 1;
            if (got !== want) begin errs = errs + 1; $display("FAIL: %0s: got %h want %h", name, got, want); end
        end
    endtask
    integer i; reg [8*40:1] nm;
    integer k1 [0:5]; integer k2 [0:5];
    initial begin
        k1[0] = 60; k1[1] = 12; k1[2] = 23; k1[3] = 4; k1[4] = 6; k1[5] = 5;      // SPACE Z X F1 F5 F3
        k2[0] = 52; k2[1] = 55; k2[2] = 47; k2[3] = 3; k2[4] = 40; k2[5] = 53;    // RSHIFT / , F7 + =
        settle; expect_only(-1, "idle: everything inactive");
        joy1[3] = 1; expect_only(B_J1 + 0, "joy1 right -> b0"); joy1 = 0;
        joy1[2] = 1; expect_only(B_J1 + 1, "joy1 left -> b1"); joy1 = 0;
        joy1[1] = 1; expect_only(B_J1 + 2, "joy1 down -> b2"); joy1 = 0;
        joy1[0] = 1; expect_only(B_J1 + 3, "joy1 up -> b3"); joy1 = 0;
        joy1[4] = 1; expect_only(B_J1 + 4, "joy1 fire -> button 1"); joy1 = 0;
        joy2[3] = 1; expect_only(B_J2 + 0, "joy2 right -> b0"); joy2 = 0;
        joy2[2] = 1; expect_only(B_J2 + 1, "joy2 left -> b1"); joy2 = 0;
        joy2[1] = 1; expect_only(B_J2 + 2, "joy2 down -> b2"); joy2 = 0;
        joy2[0] = 1; expect_only(B_J2 + 3, "joy2 up -> b3"); joy2 = 0;
        joy2[4] = 1; expect_only(B_J2 + 4, "joy2 fire -> button 1"); joy2 = 0;
        swap = 1; joy1[3] = 1; expect_only(B_J2 + 0, "swap: joy1 right -> player 2"); joy1 = 0;
        joy2[4] = 1; expect_only(B_J1 + 4, "swap: joy2 fire -> player 1"); joy2 = 0;
        app1 = 16'h0010; expect_only(B_J1 + 4, "swap does not move the app's pads"); app1 = 0; swap = 0;
        for (i = 0; i < 3; i = i + 1) begin keys[k1[i]] = 1; $sformat(nm, "key P1 button %0d", i + 2); expect_only(B_J1 + 5 + i, nm); keys = 0; end
        keys[k1[3]] = 1; expect_only(B_S1, "key F1 -> start 1"); keys = 0;
        keys[k1[4]] = 1; expect_only(B_C1, "key F5 -> coin 1"); keys = 0;
        keys[k1[5]] = 1; expect_only(B_SV, "key F3 -> service"); keys = 0;
        for (i = 0; i < 3; i = i + 1) begin keys[k2[i]] = 1; $sformat(nm, "key P2 button %0d", i + 2); expect_only(B_J2 + 5 + i, nm); keys = 0; end
        keys[k2[3]] = 1; expect_only(B_S2, "key F7 -> start 2"); keys = 0;
        keys[k2[4]] = 1; expect_only(B_C2, "key + -> coin 2"); keys = 0;
        keys[k2[5]] = 1; expect_only(B_SV, "key = -> service"); keys = 0;
        for (i = 0; i < 8; i = i + 1) begin app1 = 16'd1 << i; $sformat(nm, "app1 bit %0d -> player 1 word bit", i); expect_only(B_J1 + i, nm); end app1 = 0;
        for (i = 0; i < 8; i = i + 1) begin app2 = 16'd1 << i; $sformat(nm, "app2 bit %0d -> player 2 word bit", i); expect_only(B_J2 + i, nm); end app2 = 0;
        app1 = 16'd1 << 8;  expect_only(B_S1, "app1 b8 -> start 1"); app1 = 0;
        app1 = 16'd1 << 9;  expect_only(B_C1, "app1 b9 -> coin 1"); app1 = 0;
        app1 = 16'd1 << 10; expect_only(B_SV, "app1 b10 -> service"); app1 = 0;
        app2 = 16'd1 << 8;  expect_only(B_S2, "app2 b8 -> start 2"); app2 = 0;
        app2 = 16'd1 << 9;  expect_only(B_C2, "app2 b9 -> coin 2"); app2 = 0;
        app2 = 16'd1 << 10; expect_only(B_SV, "app2 b10 -> service"); app2 = 0;
        app1 = 16'hF800; expect_only(-1, "app bits 15:11 are unused"); app1 = 0;
        joy1[4] = 1; app1 = 16'h0010; settle;
        if (pb1[3] !== 1'b0) begin errs = errs + 1; $display("FAIL: stick + app button 1"); end
        joy1 = 0; app1 = 0; settle;
        if (pb1[3] !== 1'b1) begin errs = errs + 1; $display("FAIL: released"); end
        joy1[3] = 1; keys[k1[0]] = 1; app1 = 16'h0100; settle;
        if (pj1[0] !== 1'b0 || pb1[2] !== 1'b0 || st[0] !== 1'b0 || pj1[1] !== 1'b1 || pj2 !== 4'hF) begin errs = errs + 1; $display("FAIL: chord right + button 2 + start 1"); end
        joy1 = 0; keys = 0; app1 = 0;
        joy1[3] = 1; settle;
        if (pressed(0) == (25'd1 << (B_J1 + 1))) begin errs = errs + 1; $display("FAIL: negative control: right would pass as left"); end else $display("PASS: negative control: right is not left");
        joy1 = 0; settle;
        $display("%0d checks", checks);
        if (errs == 0) $display("TB_IREM_PAD PASS"); else $display("TB_IREM_PAD FAIL (%0d)", errs);
        $finish(errs != 0);
    end
endmodule
