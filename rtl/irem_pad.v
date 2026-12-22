// Derived from cps1-trx64u-dev rtl/cps_pad.v, itself derived from cores/neogeo/trx/neo_pad.v of TRX64U-MultiCore v0.3.6 (Alex/Jondalar). SPDX-License-Identifier: GPL-3.0-or-later
// S7: the host's controllers into m72's cabinet inputs: both C64 joystick ports (up, down, left, right, fire = button 1), the C64 keyboard (the buttons, Start, Coin and Service a one-button stick
// has not) and the application's USB pads (`app1` / `app2`: the registers PAD1 / PAD2 of irem_regs, 16 bit words in the machine's layout), OR-ed. The outputs are what m72 takes, ACTIVE LOW
// (the board's inputs are active low; `service` is active HIGH: m72's service_button).
// The machine's word (also the PAD1 / PAD2 bit layout, the app's pad_names order): b0 right, b1 left, b2 down, b3 up, b4 button 1 (Fire), b5 button 2 (Bomb / Speed), b6 button 3, b7 button 4,
// b8 Start, b9 Coin, b10 Service (b15:11 unused). Button 3 / 4 exist on the m72 inputs; no known M72 game uses them.
//   player 1: port 1 (a stick: fire = button 1);  button 2 = SPACE, 3 = Z, 4 = X,  Start = F1, Coin = F5, Service = F3
//   player 2: port 2;                              button 2 = RIGHT SHIFT, 3 = /, 4 = ",",  Start = F7, Coin = "+", Service = "="
// The C64 key indices are those of cores/neogeo/trx/neo_pad.v (keys[col*8 + row]). Host sources come from cpu_clk, the application's words are quasi static: two flip-flops each.
// The port swap (PADCFG b0) exchanges the two sticks only.
`timescale 1ns / 1ps
module irem_pad (
    input  wire        clk,                 // the machine clock (32 MHz)
    input  wire [4:0]  joy1,                // [0] up, [1] down, [2] left, [3] right, [4] fire (1 = pressed), cpu_clk
    input  wire [4:0]  joy2,
    input  wire [63:0] keys,
    input  wire        swap,
    input  wire [15:0] app1,
    input  wire [15:0] app2,
    output reg  [3:0]  p1_joystick = 4'hF,  // active low {up, down, left, right}
    output reg  [3:0]  p2_joystick = 4'hF,
    output reg  [3:0]  p1_buttons = 4'hF,   // active low {button 1, 2, 3, 4}  (m72: {a, b, x, y})
    output reg  [3:0]  p2_buttons = 4'hF,
    output reg  [1:0]  start_buttons = 2'b11, // active low [0] player 1
    output reg  [1:0]  coin = 2'b11,          // active low
    output reg         service = 1'b0         // active HIGH
);
    localparam integer K_F7 = 3, K_F1 = 4, K_F3 = 5, K_F5 = 6, K_Z = 12, K_X = 23, K_PLUS = 40, K_COMMA = 47, K_EQ = 53, K_RSHIFT = 52, K_SLASH = 55, K_SPACE = 60;
    (* ASYNC_REG = "TRUE" *) reg [4:0]  j1_s1 = 5'd0, j1_s2 = 5'd0, j2_s1 = 5'd0, j2_s2 = 5'd0;
    (* ASYNC_REG = "TRUE" *) reg [15:0] k_s1 = 16'd0, k_s2 = 16'd0;
    (* ASYNC_REG = "TRUE" *) reg [15:0] a1_s1 = 16'd0, a1_s2 = 16'd0, a2_s1 = 16'd0, a2_s2 = 16'd0;
    // per player [0] button 2, [1] button 3, [2] button 4, [3] Start, [4] Coin, [5] Service
    wire [5:0] k1_raw = {keys[K_F3], keys[K_F5], keys[K_F1], keys[K_X], keys[K_Z], keys[K_SPACE]};
    wire [5:0] k2_raw = {keys[K_EQ], keys[K_PLUS], keys[K_F7], keys[K_COMMA], keys[K_SLASH], keys[K_RSHIFT]};
    always @(posedge clk) begin
        j1_s1 <= swap ? joy2 : joy1;  j1_s2 <= j1_s1;
        j2_s1 <= swap ? joy1 : joy2;  j2_s2 <= j2_s1;
        k_s1  <= {2'b00, k2_raw, 2'b00, k1_raw};  k_s2 <= k_s1;
        a1_s1 <= app1;                a1_s2 <= a1_s1;
        a2_s1 <= app2;                a2_s2 <= a2_s1;
    end
    wire [5:0] k1 = k_s2[5:0], k2 = k_s2[13:8];
    // w: [0] right, [1] left, [2] down, [3] up, [4] b1, [5] b2, [6] b3, [7] b4, [8] start, [9] coin, [10] service
    wire [10:0] w1 = {k1[5], k1[4], k1[3], k1[2:0], j1_s2[4], j1_s2[0], j1_s2[1], j1_s2[2], j1_s2[3]} | a1_s2[10:0];
    wire [10:0] w2 = {k2[5], k2[4], k2[3], k2[2:0], j2_s2[4], j2_s2[0], j2_s2[1], j2_s2[2], j2_s2[3]} | a2_s2[10:0];
    wire [3:0] b1 = {w1[7], w1[6], w1[5], w1[4]}, b2 = {w2[7], w2[6], w2[5], w2[4]};
    always @(posedge clk) begin
        p1_joystick   <= ~{w1[3], w1[2], w1[1], w1[0]};
        p2_joystick   <= ~{w2[3], w2[2], w2[1], w2[0]};
        p1_buttons    <= ~{b1[0], b1[1], b1[2], b1[3]};
        p2_buttons    <= ~{b2[0], b2[1], b2[2], b2[3]};
        start_buttons <= ~{w2[8], w1[8]};
        coin          <= ~{w2[9], w1[9]};
        service       <= w1[10] | w2[10];
    end
endmodule
