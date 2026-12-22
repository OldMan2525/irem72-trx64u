// SPDX-License-Identifier: GPL-2.0-or-later
// irem72 S2 (--fit), rewritten in S16: low-pass without DSP, replaces upstream's IIR_filter (sys/iir_filter.v, 7 DSP + ~330 LUT each) for the sample and
// music paths. TWO cascaded one-pole leaky integrators, each: acc += x - (acc >>> K); y = acc >>> K (unity DC gain, exact steady state).
// Update rate = the ce of the upstream filter (CLK_32M / 8 = 4 MHz), one pole's corner = 4e6 / (2*pi*2^K). Against upstream (docs/S16-audio-colour.md):
//   music   K=6, ATT10=0: -1.9 dB at 5 kHz, -6 dB at 10 kHz, -14 dB at 20 kHz (upstream -1.4 / -6.5 / -20)
//   samples K=7, ATT10=1: -3.5 dB at 3.5 kHz, -6 dB at 5 kHz, -14 dB at 10 kHz (upstream -3 / -7 / -18)
// ATT10 = x * (1/4 + 1/64) = -11.5 dB (upstream's samples_lpf has a DC gain of -11.7 dB).
// S16 BUG FIX: the S2 version added a concatenation (unsigned in Verilog) to the accumulator, which made the WHOLE expression unsigned and `acc >>> K`
// a logical shift: every negative value was wrong (DC -1000 came out as +16445). Every operand below is a declared signed signal: keep it so.
module lpf1 #(
    parameter K     = 7,
    parameter ATT10 = 0
) (
    input         clk,
    input         reset,
    input         ce,
    input  signed [15:0] x,
    output signed [15:0] y
);
    localparam W = 16 + K;
    reg  signed [W-1:0] acc1 = 0, acc2 = 0;
    wire signed [15:0]  xa = ATT10 ? ((x >>> 2) + (x >>> 6)) : x;
    wire signed [W-1:0] xe = xa;                         // signed to signed: sign extended
    wire signed [W-1:0] p1 = acc1 >>> K, p2 = acc2 >>> K;
    always @(posedge clk) begin
        if (reset) begin acc1 <= 0; acc2 <= 0; end
        else if (ce) begin
            acc1 <= acc1 + xe - p1;
            acc2 <= acc2 + p1 - p2;
        end
    end
    assign y = p2[15:0];
endmodule
