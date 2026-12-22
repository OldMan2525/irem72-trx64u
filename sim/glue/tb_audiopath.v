// S16 bench: the sound path from m72's two sources to the host word: YM-like tone (16 bit signed, 55.9 kHz steps) and sample tone (8 bit DAC code, 8 kHz steps)
// -> lpf1 x 2 (as prep_src puts them into m72.v) -> m72's adder AUDIO = (ym + samples) [16:1] -> irem_audio. Compared with a floating point model of the same filters.
// Negative control: the S2 lpf1 (unsigned expression) on the same input must be far off.
`timescale 1ns / 1ps
module lpf1_s2 #(parameter K = 6) (input clk, input ce, input signed [15:0] x, output signed [15:0] y);
    localparam W = 16 + K;
    reg signed [W-1:0] acc = 0;
    always @(posedge clk) if (ce) acc <= acc + {{K{x[15]}}, x} - (acc >>> K);
    assign y = acc[W-1:K];
endmodule

module tb_audiopath;
    reg clk = 0, mclk = 0, reset = 1;
    always #15.625 clk = ~clk;
    always #5.3 mclk = ~mclk;
    reg [2:0] cnt = 0; wire ce = &cnt;
    always @(posedge clk) cnt <= cnt + 3'd1;
    reg signed [15:0] ym = 0; reg [7:0] dac = 8'h80;
    wire [7:0] sdac = dac - 8'h80;                       // m72.v: signed_mcu_sample
    wire signed [15:0] f_ym, f_smp, old_ym;
    lpf1 #(.K(7), .ATT10(1)) s_lpf (.clk(clk), .reset(reset), .ce(ce), .x({sdac, 8'd0}), .y(f_smp));
    lpf1 #(.K(6), .ATT10(0)) m_lpf (.clk(clk), .reset(reset), .ce(ce), .x(ym), .y(f_ym));
    lpf1_s2 old (.clk(clk), .ce(ce), .x(ym), .y(old_ym));
    reg [16:0] audio_out = 0;
    always @(posedge clk) audio_out <= {f_ym[15], f_ym} + {f_smp[15], f_smp};
    wire signed [23:0] al, ar;
    irem_audio aud (.clk(clk), .aud_l(audio_out[16:1]), .aud_r(audio_out[16:1]), .gain(8'h10), .mute(1'b0), .mclk(mclk), .audio_l(al), .audio_r(ar));
    // the model
    real m1 = 0, m2 = 0, s1 = 0, s2 = 0, acc = 0, t, v, e, emax = 0, eold = 0, pk = 0, mn = 0, prev = 0;
    integer n = 0, i, win = 0;
    always @(posedge clk) begin
        if (!reset && ce) begin
            s2 = s2 + (s1 - s2) / 128.0; s1 = s1 + ($signed({sdac, 8'd0}) * (0.25 + 1.0 / 64.0) - s1) / 128.0;
            m2 = m2 + (m1 - m2) / 64.0;  m1 = m1 + ($itor(ym) - m1) / 64.0;
        end
        acc = acc + (m2 + s2) / 2.0;
        if (aud.fin) begin
            win = win + 1;
            v = $itor(aud.sl) / 128.0;
            e = v - prev; if (e < 0) e = -e;              // sl still holds the window before this one
            prev = acc / 667.0;
            if (win > 20 && e > emax) emax = e;
            if (v > pk) pk = v; if (v < mn) mn = v;
            acc = 0;
        end
        e = $itor(old_ym) - m1; if (e < 0) e = -e; if (win > 20 && e > eold) eold = e;
    end
    initial begin
        repeat (20) @(posedge clk); reset = 0;
        for (i = 0; i < 640000; i = i + 1) begin         // 20 ms
            t = $itor(i) * 31.25e-9;
            if (i % 572 == 0) ym = $rtoi(12000.0 * $sin(6.283185307 * 1000.0 * t));
            if (i % 4000 == 0) dac = 8'h80 + $rtoi(100.0 * $sin(6.283185307 * 440.0 * t));
            @(posedge clk);
        end
        $display("audiopath: %0d samples, peak %0d / %0d, worst error against the model %0d LSB (16 bit); S2 filter error %0d LSB", win, $rtoi(pk), $rtoi(mn), $rtoi(emax), $rtoi(eold));
        if (emax < 120.0 && pk > 6000.0 && mn < -6000.0 && eold > 5000.0) $display("TB_AUDIOPATH PASS"); else $display("TB_AUDIOPATH FAIL");
        $finish;
    end
endmodule
