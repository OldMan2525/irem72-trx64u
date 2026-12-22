// SPDX-License-Identifier: GPL-3.0-or-later
// S14 bench: the CPU ROM path of irem_mem, word by word, with the other three channels and the frame writer busy, and stored data that arrives LATE at the other clock.
// CPU side: the request / answer logic of m72.v (e54dee5: mem_rq_active, sdr_cpu_rq / ack toggles on clk32 / clk96, cpu_ram_rom_data) as it is, driven the way v30_vhdl_bus drives it (the read strobe
// stays up until `ready`, the data is taken on that clock). Each round: the machine is held (inval; every second round while a read is still in flight), released, then the reset vector FFFF0,
// FFFF2, FFFF4, FFFF6, a far jump, 24 words in sequence, and random jumps. Every word of every channel is checked against the backing image (pseudo-random words, no game data).
// Parameters: CDC_EXTRA (0 = the crossings of the builds up to S13). Plusargs: ROUNDS, CDCJ=1, LATMIN, LATRND, FAST (neo_ddr2.v).
// +CDCJ=1: when the first flip-flop of the other clock takes a pointer, the new entry of the memory behind it (request queues c_rqd / e_rqd, answer rings c_rs / e_rs) is made wrong (inverted) and
// put right 0, 1 or 2 destination clocks later (random): data up to two clocks behind its pointer, which a path without a timing bound can be. It shows the margin of a crossing, not a measured delay.
// Changes on the falling edge: no race with the design. (The same model as sim/mem/tb_cps_mem.v of cps1-trx64u-dev.)
`timescale 1ns / 1ps
module tb_irem_cpu;
    parameter CDC_EXTRA = 1;
    localparam [31:0] B = 32'h0100_0000;
    localparam [31:0] CPU_O = 32'h000000, SPR_O = 32'h100000, BGA_O = 32'h200000, BGB_O = 32'h400000, SMP_O = 32'h600000, FB_O = 32'h700000;
    integer ROUNDS = 200, cdcj = 0, cdc_hits = 0, jseed = 777, seed = 4711;

    reg clk32 = 1'b0, clk96 = 1'b0, ui = 1'b0, ui_rst = 1'b1, inval = 1'b1;
    initial forever begin
        clk32 = 1; clk96 = 1; #5.208; clk96 = 0; #5.209; clk96 = 1; #5.208; clk32 = 0; clk96 = 0; #5.209; clk96 = 1; #5.208; clk96 = 0; #5.209;
    end
    always #6.6667 ui = ~ui;

    function [31:0] h32; input [31:0] x; reg [31:0] y; begin y = x * 32'h9E3779B1; y = y ^ (y >> 16); y = y * 32'h85EBCA6B; y = y ^ (y >> 13); h32 = y; end endfunction
    function [31:0] w32f; input [31:0] pa; begin w32f = h32({2'b00, pa[31:2]}); end endfunction
    function [15:0] w16f; input [31:0] pa; reg [31:0] w; begin w = w32f(pa); w16f = pa[1] ? w[31:16] : w[15:0]; end endfunction
    function [7:0]  w8f;  input [31:0] pa; reg [31:0] w; begin w = w32f(pa); w8f = w >> (8 * pa[1:0]); end endfunction
    function integer rnd; input integer m; begin rnd = {$random(seed)} % m; end endfunction

    // ---- DDR2 and the DUT
    wire [26:0] c_addr, e_addr; wire [2:0] c_cmd, e_cmd; wire c_en, e_en, c_rdy, e_rdy;
    wire [127:0] c_wdf_data, e_wdf_data, rd_data; wire [15:0] c_wdf_mask, e_wdf_mask; wire c_wdf_wren, e_wdf_wren, c_rd_valid, e_rd_valid;
    neo_ddr2 #(.BASE(B)) ddr (.ui_clk(ui), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data),
        .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_rd_valid(c_rd_valid), .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy),
        .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_rd_valid), .rd_data(rd_data));

    reg  [24:0] sdr_cpu_addr = 25'd0; reg sdr_cpu_req = 1'b0; wire [15:0] sdr_cpu_dout; wire sdr_cpu_rdy;
    reg  [24:0] sdr_sprite_addr = 25'd0; reg sdr_sprite_req = 1'b0; wire [63:0] sdr_sprite_dout; wire sdr_sprite_rdy;
    reg  [24:0] sdr_bg_addr = 25'd0; reg sdr_bg_req = 1'b0; wire [31:0] sdr_bg_dout; wire sdr_bg_rdy;
    reg  [17:0] smp_addr = 18'd0; wire [7:0] smp_data; wire smp_busy;
    reg pw_en = 1'b0; reg [26:0] pw_addr = 27'd0; reg [127:0] pw_data = 128'd0; wire pw_rdy;
    irem_mem #(.CDC_EXTRA(CDC_EXTRA)) dut (
        .clk32(clk32), .clk96(clk96), .ui_clk(ui), .ui_rst(ui_rst), .inval(inval),
        .cpu_base(B + CPU_O), .spr_base(B + SPR_O), .bga_base(B + BGA_O), .bgb_base(B + BGB_O), .smp_base(B + SMP_O),
        .sdr_cpu_addr(sdr_cpu_addr), .sdr_cpu_req(sdr_cpu_req), .sdr_cpu_dout(sdr_cpu_dout), .sdr_cpu_rdy(sdr_cpu_rdy),
        .sdr_sprite_addr(sdr_sprite_addr), .sdr_sprite_req(sdr_sprite_req), .sdr_sprite_dout(sdr_sprite_dout), .sdr_sprite_rdy(sdr_sprite_rdy),
        .sdr_bg_addr(sdr_bg_addr), .sdr_bg_req(sdr_bg_req), .sdr_bg_dout(sdr_bg_dout), .sdr_bg_rdy(sdr_bg_rdy),
        .bg_hint_v(2'b00), .bg_hint_a0(25'd0), .bg_hint_a1(25'd0),
        .smp_addr(smp_addr), .smp_data(smp_data), .smp_busy(smp_busy),
        .pw_en(pw_en), .pw_addr(pw_addr), .pw_data(pw_data), .pw_rdy(pw_rdy),
        .c_addr_o(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren),
        .c_rd_data(rd_data), .c_rd_valid(c_rd_valid),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_rd_valid),
        .st_hit(), .st_miss(), .st_wait(), .st_wmax(), .st_touch(), .st_c_cmds(), .st_e_cmds(), .st_c_lat_max());

    // ---- late data (+CDCJ=1)
    function [2:0] j2b; input [2:0] g; j2b = {g[2], g[2] ^ g[1], g[2] ^ g[1] ^ g[0]}; endfunction
`define CDC_JITTER(NAME, CK, PTR, MEM, W) \
    reg [2:0] NAME``_seen = 3'd0; reg [W-1:0] NAME``_good [0:3]; reg [W-1:0] NAME``_bad [0:3]; integer NAME``_left [0:3]; integer NAME``_i, NAME``_k; \
    initial for (NAME``_i = 0; NAME``_i < 4; NAME``_i = NAME``_i + 1) NAME``_left[NAME``_i] = 0; \
    always @(negedge CK) if (cdcj != 0) begin \
        for (NAME``_i = 0; NAME``_i < 4; NAME``_i = NAME``_i + 1) if (NAME``_left[NAME``_i] > 0) begin \
            NAME``_left[NAME``_i] = NAME``_left[NAME``_i] - 1; \
            if (NAME``_left[NAME``_i] == 0 && MEM[NAME``_i] === NAME``_bad[NAME``_i]) MEM[NAME``_i] = NAME``_good[NAME``_i]; \
        end \
        while (NAME``_seen !== j2b(PTR)) begin \
            NAME``_i = NAME``_seen[1:0]; NAME``_k = {$random(jseed)} % 3; \
            if (NAME``_k != 0) begin \
                NAME``_good[NAME``_i] = MEM[NAME``_i]; NAME``_bad[NAME``_i] = ~MEM[NAME``_i]; MEM[NAME``_i] = NAME``_bad[NAME``_i]; \
                NAME``_left[NAME``_i] = NAME``_k; cdc_hits = cdc_hits + 1; \
            end \
            NAME``_seen = NAME``_seen + 3'd1; \
        end \
    end
    `CDC_JITTER(jcq, ui,    dut.c_rwp_s0, dut.c_rqd, 23)
    `CDC_JITTER(jeq, ui,    dut.e_rwp_s0, dut.e_rqd, 23)
    `CDC_JITTER(jcr, clk32, dut.c_swp_s0, dut.c_rs,  128)
    `CDC_JITTER(jer, clk32, dut.e_swp_s0, dut.e_rs,  128)

    // ---- m72.v's CPU request logic (e54dee5), driven like v30_vhdl_bus
    reg reset_n = 1'b0;
    always @(posedge clk32) reset_n <= ~inval;
    reg mem_rd = 1'b0; reg [18:0] cpu_a = 19'd0;
    reg cpu_mem_read_lat = 1'b0, mem_rq_active = 1'b0;
    reg sdr_cpu_rq = 1'b0, sdr_cpu_ack = 1'b0, sdr_cpu_rq2 = 1'b0;
    reg [15:0] cpu_ram_rom_data = 16'd0;
    wire cpu_new_sdr_req = mem_rd & ~cpu_mem_read_lat;
    wire ready = ~(mem_rq_active | cpu_new_sdr_req);
    always @(posedge clk32 or negedge reset_n) if (!reset_n) cpu_mem_read_lat <= 1'b0; else cpu_mem_read_lat <= mem_rd;
    always @(posedge clk96) begin
        sdr_cpu_req <= 1'b0;
        if (sdr_cpu_rdy) sdr_cpu_ack <= sdr_cpu_rq;
        if (sdr_cpu_rq != sdr_cpu_rq2) begin sdr_cpu_req <= 1'b1; sdr_cpu_rq2 <= sdr_cpu_rq; end
    end
    always @(posedge clk32 or negedge reset_n) begin
        if (!reset_n) mem_rq_active <= 1'b0;
        else if (!mem_rq_active) begin
            if (mem_rd & ~cpu_mem_read_lat) begin sdr_cpu_addr <= {6'd0, cpu_a}; sdr_cpu_rq <= ~sdr_cpu_rq; mem_rq_active <= 1'b1; end
        end else if (sdr_cpu_rq == sdr_cpu_ack) begin cpu_ram_rom_data <= sdr_cpu_dout; mem_rq_active <= 1'b0; end
    end

    integer errs = 0, cpu_reads = 0, vec_err = 0, spr_reads = 0, bg_reads = 0, smp_reads = 0;
    task rd; input [18:0] a; integer n; begin
        @(posedge clk32); #1 cpu_a = a; mem_rd = 1'b1;
        n = 0; @(posedge clk32);
        while (!ready) begin @(posedge clk32); n = n + 1; if (n > 5000) begin $display("RESULT hang: cpu read %h", a); $finish; end end
        cpu_reads = cpu_reads + 1;
        if (cpu_ram_rom_data !== w16f(CPU_O + a)) begin errs = errs + 1; if (a >= 19'h7FFF0) vec_err = vec_err + 1; if (errs <= 6) $display("  cpu %h got %h want %h", a, cpu_ram_rom_data, w16f(CPU_O + a)); end
        #1 mem_rd = 1'b0;
    end endtask

    // ---- the other channels, checked too
    reg run = 1'b0;
    initial begin : spr
        reg [19:0] a;
        forever begin
            @(posedge clk96);
            if (run) begin
                a = {rnd(8192), 3'b000}; #1 sdr_sprite_addr = {5'd0, a}; sdr_sprite_req = 1'b1; @(posedge clk96); #1 sdr_sprite_req = 1'b0;
                @(posedge clk96); while (!sdr_sprite_rdy && run) @(posedge clk96);
                if (run) begin
                    spr_reads = spr_reads + 1;
                    if (sdr_sprite_dout !== {w32f(SPR_O + a + 4), w32f(SPR_O + a)}) begin errs = errs + 1; if (errs <= 6) $display("  spr %h got %h", a, sdr_sprite_dout); end
                end
                repeat (20 + rnd(200)) @(posedge clk96);
            end
        end
    end
    initial begin : bg
        reg [20:0] a;
        forever begin
            @(posedge clk32);
            if (run) begin
                a = {rnd(65536), 2'b00}; #1 sdr_bg_addr = 25'h1000000 | a; sdr_bg_req = 1'b1; @(posedge clk32); #1 sdr_bg_req = 1'b0;
                @(posedge clk96); while (!sdr_bg_rdy && run) @(posedge clk96);
                if (run) begin
                    bg_reads = bg_reads + 1;
                    if (sdr_bg_dout !== w32f(BGA_O + a)) begin errs = errs + 1; if (errs <= 6) $display("  bg %h got %h want %h", a, sdr_bg_dout, w32f(BGA_O + a)); end
                end
                repeat (30 + rnd(60)) @(posedge clk32);
            end
        end
    end
    initial begin : smp
        integer n;
        forever begin
            @(posedge clk32);
            if (run) begin
                #1 smp_addr = smp_addr + ((rnd(8) == 0) ? 18'(rnd(65536)) : 18'd1);
                repeat (2) @(posedge clk32);
                n = 0; while (smp_busy && run && n < 5000) begin @(posedge clk32); n = n + 1; end
                if (run) begin
                    smp_reads = smp_reads + 1;
                    if (smp_busy || smp_data !== w8f(SMP_O + smp_addr)) begin errs = errs + 1; if (errs <= 6) $display("  smp %h got %h busy %b", smp_addr, smp_data, smp_busy); end
                end
                repeat (40 + rnd(100)) @(posedge clk32);
            end
        end
    end
    initial begin : pw
        forever begin
            @(posedge ui);
            if (run && !pw_en && rnd(100) == 0) begin #1 pw_addr = (B + FB_O) >> 1; pw_data = {4{32'(rnd(1 << 30))}}; pw_en = 1'b1; end
            else if (pw_rdy) begin #1 pw_en = 1'b0; end
        end
    end

    integer r, i, a;
    reg [18:0] pc;
    initial begin
        if ($value$plusargs("ROUNDS=%d", ROUNDS)) ;
        if ($value$plusargs("CDCJ=%d", cdcj)) ;
        #1;
        for (i = 0; i < 32'h800000 / 16; i = i + 1) ddr.mem[i] = {w32f(i*16 + 12), w32f(i*16 + 8), w32f(i*16 + 4), w32f(i*16)};
        repeat (20) @(posedge ui); ui_rst = 1'b0;
        for (r = 0; r < ROUNDS; r = r + 1) begin
            run = 1'b0;
            if (r[0]) begin @(posedge clk32); #1 cpu_a = 19'(rnd(32'h80000) & ~1); mem_rd = 1'b1; repeat (2 + rnd(30)) @(posedge clk32); end   // held while a read is in flight
            #1 inval = 1'b1; mem_rd = 1'b0;
            repeat (1100) @(posedge clk32);
            #1 inval = 1'b0;
            repeat (600) @(posedge clk32);
            run = 1'b1;
            rd(19'h7FFF0); rd(19'h7FFF2); rd(19'h7FFF4); rd(19'h7FFF6);
            pc = 19'h10400 + 19'((rnd(256)) << 4);
            for (i = 0; i < 24; i = i + 1) rd(pc + 19'(2 * i));
            for (i = 0; i < 12; i = i + 1) begin
                pc = 19'(rnd(32'h40000) * 2);
                for (a = 0; a < 1 + rnd(6); a = a + 1) rd(pc + 19'(2 * a));
            end
        end
        run = 1'b0;
        $display("RESULT %s: %0d rounds, words checked cpu %0d spr %0d bg %0d smp %0d, wrong %0d (reset vector %0d), late entries %0d",
                 errs == 0 ? "CLEAN" : "BROKEN", ROUNDS, cpu_reads, spr_reads, bg_reads, smp_reads, errs, vec_err, cdc_hits);
        $finish;
    end
endmodule
