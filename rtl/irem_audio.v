// Derived from cps1-trx64u-dev rtl/cps_audio.v, itself derived from cores/neogeo/trx/neo_audio.v of TRX64U-MultiCore v0.3.6 (Alex/Jondalar). SPDX-License-Identifier: GPL-3.0-or-later
// S6: the M72's sound into the host's audio. m72 already mixes the YM2151 and the sample DAC (AUDIO_L / AUDIO_R, signed 16 bit), so this module only applies the master gain and brings the
// stream to the host's 48 kHz 24 bit word:  m = sat16( aud x gain ),  gain unsigned 4.4 fixed point (register AUD_GAIN of irem_regs, reset 0x10 = 1.0), the result averaged over 667 clk32
// (one 47.976 kHz sample, a box filter), scaled by 256 into the host's 24 bit signed word (full level = the host's full range; v0.3.6 had 128, too quiet), handed to mclk by a toggle (stable for 667 clocks, mclk
// reads it two clocks after the toggle). `mute` (held / reset) makes the next samples exactly 0.
// The average is acc x 25153 / 65536: 256 x 65536 / 667 = 25153.5 rounded DOWN, so 667 x -32768 gives -8388526 and stays inside 24 bit (25154 would wrap). The scale comes after sat16: no added clipping.
`timescale 1ns / 1ps
module irem_audio (
    input  wire               clk,           // the machine clock (32 MHz)
    input  wire signed [15:0] aud_l,         // m72 AUDIO_L / AUDIO_R
    input  wire signed [15:0] aud_r,
    input  wire        [7:0]  gain,          // 4.4 unsigned, clk32 domain (quasi static: irem_cfgsync)
    input  wire               mute,
    input  wire               mclk,
    output reg  signed [23:0] audio_l = 24'sd0,
    output reg  signed [23:0] audio_r = 24'sd0
);
    reg signed [24:0] pl = 25'sd0, pr = 25'sd0;               // 16 x 9 bit
    reg signed [15:0] m_l = 16'sd0, m_r = 16'sd0;
    wire signed [8:0] g = {1'b0, gain};
    wire signed [24:0] sl_x = pl >>> 4, sr_x = pr >>> 4;
    function signed [15:0] sat16(input signed [24:0] v);
        begin
            if (v > 25'sd32767) sat16 = 16'sh7FFF;
            else if (v < -25'sd32768) sat16 = 16'sh8000;
            else sat16 = v[15:0];
        end
    endfunction
    always @(posedge clk) begin
        pl  <= aud_l * g;
        pr  <= aud_r * g;
        m_l <= sat16(sl_x);
        m_r <= sat16(sr_x);
    end
    reg [9:0]  cnt = 10'd0;
    reg signed [25:0] acc_l = 26'sd0, acc_r = 26'sd0;
    wire signed [25:0] acc_nl = acc_l + {{10{m_l[15]}}, m_l};
    wire signed [25:0] acc_nr = acc_r + {{10{m_r[15]}}, m_r};
    localparam signed [15:0] K = 16'sd25153;
    reg signed [41:0] prod_l = 42'sd0, prod_r = 42'sd0;
    reg               fin = 1'b0;
    reg signed [23:0] sl = 24'sd0, sr = 24'sd0;
    reg               tgl = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] t_s = 3'b000;
    always @(posedge clk) begin
        fin <= 1'b0;
        if (cnt == 10'd666) begin
            cnt <= 10'd0;
            prod_l <= acc_nl * K;
            prod_r <= acc_nr * K;
            acc_l <= 26'sd0; acc_r <= 26'sd0;
            fin <= 1'b1;
        end else begin
            cnt <= cnt + 10'd1;
            acc_l <= acc_nl; acc_r <= acc_nr;
        end
        if (fin) begin
            if (mute) begin sl <= 24'sd0; sr <= 24'sd0; end
            else begin sl <= prod_l[39:16]; sr <= prod_r[39:16]; end
            tgl <= ~tgl;
        end
    end
    always @(posedge mclk) begin
        t_s <= {t_s[1:0], tgl};
        if (t_s[2] != t_s[1]) begin
            audio_l <= sl;
            audio_r <= sr;
        end
    end
endmodule
