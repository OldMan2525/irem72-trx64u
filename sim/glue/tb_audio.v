// Derived from cps1-trx64u-dev sim/glue/tb_audio.v. SPDX-License-Identifier: GPL-3.0-or-later
// S6 bench: irem_audio. DC levels through the gain (reset 1.0, the 4.4 register), saturation both ways, a 1 kHz sine's peak, the 47.98 kHz sample rate (667 clk32), mute.
// Negative controls: wrong gain / wrong scale expectations are caught.
`timescale 1ns / 1ps
module tb_audio;
    reg clk = 0, mclk = 0;
    always #15.625 clk = ~clk;
    always #5.3 mclk = ~mclk;
    reg signed [15:0] aud_l = 0, aud_r = 0;
    reg [7:0] gain = 8'h10; reg mute = 0;
    wire signed [23:0] al, ar;
    irem_audio dut (.clk(clk), .aud_l(aud_l), .aud_r(aud_r), .gain(gain), .mute(mute), .mclk(mclk), .audio_l(al), .audio_r(ar));
    integer errs = 0;
    task check(input cond, input [8*60:1] msg);
        begin if (!cond) begin errs = errs + 1; $display("FAIL: %0s", msg); end else $display("PASS: %0s", msg); end
    endtask
    task negctl(input cond_that_must_be_false, input [8*60:1] msg);
        begin if (cond_that_must_be_false) begin errs = errs + 1; $display("FAIL: negative control not caught: %0s", msg); end else $display("PASS: negative control: %0s", msg); end
    endtask
    function near(input integer got, input integer expv, input integer tol);
        near = (got >= expv - tol) && (got <= expv + tol);
    endfunction
    task settle; begin repeat (3000) @(posedge clk); repeat (20) @(posedge mclk); end endtask
    integer nsamp = 0; integer pk = 0, i; real ph, w;
    always @(posedge clk) if (dut.fin) nsamp <= nsamp + 1;
    integer n0, n1;
    initial begin
        settle;
        check(al == 0 && ar == 0, "silence in, silence out");
        aud_l = 1000; aud_r = -2000; settle;
        $display("dc: L %0d (256000) R %0d (-512000)", al, ar);
        check(near(al, 256000, 100) && near(ar, -512000, 200), "L = 1000 x 256, R = -2000 x 256 at gain 1.0");
        negctl(near(al, 512000, 100), "the gain 2.0 result");
        gain = 8'h08; settle;
        check(near(al, 128000, 100) && near(ar, -256000, 150), "gain 0.5 (4.4 fixed point)");
        negctl(near(al, 256000, 100), "gain ignored");
        gain = 8'h20; aud_l = 20000; aud_r = -20000; settle;           // x2.0: +-40000 -> saturates
        $display("saturation: L %0d (%0d) R %0d (%0d)", al, 32767 * 256, ar, -32768 * 256);
        check(near(al, 32767 * 256, 500) && near(ar, -32768 * 256, 500), "gain 2.0 of +-20000 saturates at +32767 / -32768");
        negctl(al < 0, "a wrapped value would be negative");
        gain = 8'hFF; aud_l = 32767; aud_r = -32768; settle;            // the largest numbers there are
        $display("full scale: L %0d R %0d", al, ar);
        check(al > 8380000 && ar < -8380000, "full scale both ways: near the 24 bit limits, no wrap");
        gain = 8'h10; aud_l = 0; aud_r = 0; settle;
        n0 = nsamp; pk = 0; w = 6.283185307 * 1000.0;
        for (i = 0; i < 500000; i = i + 1) begin
            if (i % 572 == 0) begin ph = $itor(i) * 31.25e-9 * w; aud_l = $rtoi(10000.0 * $sin(ph)); end   // 55.94 kHz sample steps
            @(posedge clk);
            if ($itor(al) > $itor(pk)) pk = al;
        end
        n1 = nsamp;
        $display("tone: peak %0d (expect %0d), samples %0d in 500000 clk32 (expect %0d)", pk, 10000 * 256, n1 - n0, 500000 / 667);
        check(near(pk, 10000 * 256, 80000), "1 kHz sine, amplitude 10000: peak 10000 x 256 within 3 %");
        check(n1 - n0 >= 748 && n1 - n0 <= 751, "one sample per 667 clk32 (47.98 kHz)");
        negctl(near(pk, 5000 * 256, 80000), "half the level");
        aud_l = 5000; aud_r = 5000; settle;
        check(near(al, 5000 * 256, 100), "level back before the mute");
        mute = 1; settle;
        check(al == 0 && ar == 0, "mute: the next samples are exactly 0");
        mute = 0; settle;
        check(near(al, 5000 * 256, 100), "unmuted");
        if (errs == 0) $display("TB_AUDIO PASS"); else $display("TB_AUDIO FAIL (%0d)", errs);
        $finish(errs != 0);
    end
    initial begin #400_000_000; $display("TB_AUDIO FAIL timeout"); $finish(1); end
endmodule
