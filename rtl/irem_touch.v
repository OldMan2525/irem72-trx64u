// SPDX-License-Identifier: GPL-3.0-or-later
// S3: "touch" multiplexer in front of one irem_cache bus. Written for this project (irem72 on TRX64U-MultiCore).
// A touch asks the cache for a line that the machine will want soon (the BG look-ahead's hint, the next line of the code or of a sample stream): the address is put on the
// cache's lookup bus for HOLD clocks while no demand uses it; a miss then starts the same request sequence as a demand (irem_cache `start`), a hit does nothing.
// One slot per source (NS): a newer touch of a source overwrites its older one if that has not been presented yet (the line is then simply a demand miss later).
// A demand has the bus, but only for MISS_T clocks without an answer (a hit is served in 3): a demand that waits longer is a miss whose line sequence is already running in the cache (it
// does not need the bus any more, only to see `ok`), so the touches may use the bus meanwhile, HOLD clocks at a time, and the demand gets it back for 3 clocks in between.
// A touch that is interrupted by a new demand starts its HOLD count again afterwards. cs / a are registered-input free (combinational mux), the cache registers `addr`.
`timescale 1ns / 1ps
module irem_touch #(
    parameter AW   = 22,
    parameter NS   = 2,
    parameter HOLD = 6,
    parameter MISS_T = 8
) (
    input  wire              clk,
    input  wire              inval,
    input  wire              dem_cs,
    input  wire [AW-1:0]     dem_a,
    input  wire [NS-1:0]     t_v,           // events (one clock)
    input  wire [NS*AW-1:0]  t_a,
    output wire              cs,
    output wire [AW-1:0]     a,
    output wire              dsel,           // the bus shows the demand's address now (`ok` of the cache is the demand's only then)
    output reg  [31:0]       n_touch = 32'd0   // touches presented completely (statistics)
);
    reg [NS-1:0] pend = {NS{1'b0}};
    reg [AW-1:0] ta [0:NS-1];
    reg          act = 1'b0;
    reg [3:0]    cnt = 4'd0;
    reg [5:0]    dage = 6'd0;                // clocks the demand has been up
    reg [1:0]    back = 2'd0;                // clocks the demand has the bus back after a touch
    integer      cur = 0, i, pick;
    // synthesis translate_off
    initial for (i = 0; i < NS; i = i + 1) ta[i] = {AW{1'b0}};
    // synthesis translate_on
    always @* begin
        pick = 0;
        for (i = NS - 1; i >= 0; i = i - 1) if (pend[i]) pick = i;
    end
    wire dem_bus = dem_cs && (dage < MISS_T || back != 2'd0);        // the demand owns the bus now
    always @(posedge clk) begin
        for (i = 0; i < NS; i = i + 1) if (t_v[i]) ta[i] <= t_a[i*AW +: AW];
        if (!dem_cs) dage <= 6'd0; else if (dage != 6'd63) dage <= dage + 6'd1;
        if (act) back <= 2'd3; else if (back != 2'd0) back <= back - 2'd1;
        if (inval) begin
            pend <= {NS{1'b0}}; act <= 1'b0; cnt <= 4'd0;
        end else begin
            for (i = 0; i < NS; i = i + 1) if (t_v[i]) pend[i] <= 1'b1;
            if (dem_bus) cnt <= 4'd0;
            else if (act) begin
                cnt <= cnt + 4'd1;
                if (cnt == HOLD - 1) begin
                    act <= 1'b0;
                    if (!t_v[cur]) pend[cur] <= 1'b0;
                    n_touch <= n_touch + 32'd1;
                end
            end else if (|pend) begin
                act <= 1'b1; cur <= pick; cnt <= 4'd0;
            end
        end
    end
    assign cs = dem_cs | act;
    assign dsel = dem_bus || !act;
    assign a  = dsel ? dem_a : ta[cur];
endmodule
