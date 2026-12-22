// irem72 S2 bench: the same V30 test program through both CPU wrappers (ucore v30_bus, former VHDL CPU behind v30_vhdl_bus) on a model of the
// m72.v bus side: CE train with catch-up (copied from m72.v), CPU-stall on "SDRAM" accesses, 1-clk-late BRAM data, READY wait states, IO model,
// PIC model (INT held from reset, vector 0x20, dropped on int_ack). Logs the data-side bus transactions of each CPU (code fetches filtered by address).
`timescale 1ns/1ps
module board #(parameter OLD = 0, parameter string TRACE = "trace.txt", parameter string PROG = "prog.hex") (
    input clk, input reset_n, output reg done
);
    // ---- memory
    reg [7:0] mem [0:1048575];
    initial begin
        integer i;
        for (i = 0; i < 1048576; i = i + 1) mem[i] = 8'h00;
        $readmemh(PROG, mem, 20'h01000);
        // reset vector FFFF0: jmp far 0100:0000
        mem[20'hFFFF0] = 8'hEA; mem[20'hFFFF1] = 8'h00; mem[20'hFFFF2] = 8'h00; mem[20'hFFFF3] = 8'h00; mem[20'hFFFF4] = 8'h01;
    end

    // ---- CPU wrapper
    wire        ce_o, mem_rd, io_rd, mem_wr_pending, mem_wr, io_wr, code_fetch, int_ack, ss_quiet;
    wire [19:0] cpu_addr; wire [1:0] cpu_be; wire [15:0] cpu_dout; reg [15:0] cpu_din;
    reg         ce, ready;
    reg         int_req;
    ssbus_if ssb();
    initial begin ssb.select = 8'hFF; ssb.read = 0; ssb.write = 0; ssb.query = 0; ssb.data = 0; ssb.addr = 0; end

    generate if (OLD) begin : g
        v30_vhdl_bus #(.SS_IDX(1)) cpu (.clk(clk), .ce(ce), .reset(~reset_n), .ready(ready),
            .cpu_addr(cpu_addr), .cpu_be(cpu_be), .cpu_dout(cpu_dout), .cpu_din(cpu_din),
            .mem_rd(mem_rd), .io_rd(io_rd), .mem_wr_pending(mem_wr_pending), .mem_wr(mem_wr), .io_wr(io_wr), .code_fetch(code_fetch),
            .int_req(int_req), .int_vector(8'h20), .int_ack(int_ack), .dbg_regs(), .ssbus(ssb), .ss_restore_done(1'b0), .ss_quiet(ss_quiet));
    end else begin : g
        v30_bus #(.SS_IDX(1)) cpu (.clk(clk), .ce(ce), .reset(~reset_n), .ready(ready),
            .cpu_addr(cpu_addr), .cpu_be(cpu_be), .cpu_dout(cpu_dout), .cpu_din(cpu_din),
            .mem_rd(mem_rd), .io_rd(io_rd), .mem_wr_pending(mem_wr_pending), .mem_wr(mem_wr), .io_wr(io_wr), .code_fetch(code_fetch),
            .int_req(int_req), .int_vector(8'h20), .int_ack(int_ack), .dbg_regs(), .ssbus(ssb), .ss_restore_done(1'b0), .ss_quiet(ss_quiet));
    end endgenerate

    // ---- board model
    // old CPU: 0x00000-0x3ffff is DDR2/SDRAM-like (stall, CPU frozen). ucore (reference, only its write/IO order matters): just the data RAM, because this
    // simple channel model (request on the strobe's rising edge) feeds the ucore stale code on its back-to-back fetches around IO cycles.
    wire        sdram_region = OLD ? cpu_addr[19:18] == 2'b00 : cpu_addr[19:16] == 4'h5;
    wire        ls245_en     = sdram_region & ~(io_rd | io_wr);
    reg         rd_lat, wr_lat, rq_active;
    reg [3:0]   rq_cnt;
    wire        new_req = ls245_en & ((mem_rd & ~rd_lat) | (mem_wr & ~wr_lat));
    wire        cpu_stall = rq_active | new_req;
    reg [15:0]  sdram_data;
    reg [1:0]   ds;  reg [9:0] steady_cnt; reg [10:0] cpu_cnt;
    reg [3:0]   wcnt; reg stb_q;
    wire        stb = mem_rd | mem_wr | io_rd | io_wr;
    wire [15:0] memw = {mem[{cpu_addr[19:1], 1'b1}], mem[{cpu_addr[19:1], 1'b0}]};
    wire [7:0]  io_lo = {cpu_addr[7:1], 1'b0} ^ 8'h5a;
    wire [7:0]  io_hi = ({cpu_addr[7:1], 1'b0} + 8'd1) ^ 8'h5a;
    reg         bram_valid;

    always @* begin
        if (io_rd | io_wr) cpu_din = {io_hi, io_lo};
        else if (sdram_region) cpu_din = sdram_data;
        else cpu_din = bram_valid ? memw : 16'hBAD1;
        // extra wait states on a few addresses (like sprite / tile RAM)
        ready = (wcnt == 0) & (OLD ? ~cpu_stall : 1'b1);
    end

    // CE train (m72.v): steady 8 MHz reference, CPU counter chases it, withheld while cpu_stall
    always @(posedge clk) begin
        ce <= 0;
        if (!reset_n) begin ds <= 0; steady_cnt <= 0; cpu_cnt <= 0; end
        else begin
            ds <= ds + 1;
            if (&ds) steady_cnt <= steady_cnt + 1;
            if (!cpu_stall && cpu_cnt[10:1] != steady_cnt) begin
                ce <= ~cpu_cnt[0];
                cpu_cnt <= cpu_cnt + 1;
            end
        end
    end

    // SDRAM-like channel
    always @(posedge clk) begin
        if (!reset_n) begin rq_active <= 0; rd_lat <= 0; wr_lat <= 0; rq_cnt <= 0; sdram_data <= 16'hDEAD; bram_valid <= 0; wcnt <= 0; stb_q <= 0; end
        else begin
            rd_lat <= mem_rd; wr_lat <= mem_wr; bram_valid <= mem_rd & ~sdram_region; stb_q <= stb;
            if (!rq_active) begin
                if (new_req) begin rq_active <= 1; rq_cnt <= 4'd5 + {2'b0, cpu_addr[2:1]}; sdram_data <= 16'hDEAD; end
            end else begin
                if (rq_cnt != 0) rq_cnt <= rq_cnt - 1;
                else begin rq_active <= 0; sdram_data <= memw; end
            end
            // wait states: some addresses stretch the cycle (READY low), as sprite/tile RAM do
            if (wcnt != 0) wcnt <= wcnt - 1;
            else if ((mem_rd | mem_wr) & ~stb_q & cpu_addr[5:4] == 2'b11) wcnt <= 4'd3;       // m72 has no IO wait states
        end
    end

    // ---- PIC model: INT requested from reset, dropped when the CPU acknowledges (at a CE edge, like m72_pic)
    always @(posedge clk) begin
        if (!reset_n) int_req <= 1'b1;
        else if (ce & int_ack) int_req <= 1'b0;
    end

    // ---- S12: m72_pic takes an IO write only at a board `ce` edge: every IO write strobe must be high at EXACTLY one of them (none = the write is lost, two = the PIC's init sequence skips)
    integer io_total = 0, io_lost = 0, io_double = 0, io_ces = 0; reg io_w_q = 0;
    always @(posedge clk) begin
        if (!reset_n) begin io_w_q <= 0; io_ces <= 0; end
        else begin
            io_w_q <= io_wr;
            if (io_wr) io_ces <= (io_w_q ? io_ces : 0) + (ce ? 1 : 0);
            if (io_w_q & ~io_wr) begin io_total <= io_total + 1; if (io_ces == 0) io_lost <= io_lost + 1; if (io_ces > 1) io_double <= io_double + 1; end
        end
    end

    // ---- traces and memory writes (on the rising edge of a strobe; data is valid then)
    integer f;
    reg [19:0] a_q; reg [15:0] din_q;
    reg mem_wr_q, io_wr_q, mem_rd_q, io_rd_q;
    integer fa;
    initial begin f = $fopen(TRACE, "w"); fa = $fopen({TRACE, ".all"}, "w"); done = 0; end
    always @(posedge clk) begin
        if (mem_rd_q & ~mem_rd) $fdisplay(fa, "R %05x -> %04x", a_q, din_q);
        if (mem_wr & ~mem_wr_q) $fdisplay(fa, "W %05x be=%b %04x", cpu_addr, cpu_be, cpu_dout);
        a_q <= cpu_addr; din_q <= cpu_din;
        mem_wr_q <= mem_wr; io_wr_q <= io_wr; mem_rd_q <= mem_rd; io_rd_q <= io_rd;
        if (mem_wr & ~mem_wr_q) begin
            $fdisplay(f, "MW %05x be=%b d=%04x", cpu_addr, cpu_be, cpu_dout);
            if (cpu_be[0]) mem[{cpu_addr[19:1], 1'b0}] <= cpu_dout[7:0];
            if (cpu_be[1]) mem[{cpu_addr[19:1], 1'b1}] <= cpu_dout[15:8];
        end
        if (mem_rd & ~mem_rd_q & !(cpu_addr >= 20'h01000 && cpu_addr < 20'h01200) & !(cpu_addr >= 20'hFFFF0))
            $fdisplay(f, "MR %05x", cpu_addr);
        if (io_wr & ~io_wr_q) begin
            if (cpu_be[0]) $fdisplay(f, "IW %02x d=%02x", {cpu_addr[7:1], 1'b0}, cpu_dout[7:0]);
            if (cpu_be[1]) $fdisplay(f, "IW %02x d=%02x", {cpu_addr[7:1], 1'b1}, cpu_dout[15:8]);
            if ({cpu_addr[7:1], 1'b0} == 8'hfe && cpu_be[0]) begin done <= 1; $fclose(f); end
        end
        if (io_rd & ~io_rd_q) begin
            if (cpu_be[0]) $fdisplay(f, "IR %02x", {cpu_addr[7:1], 1'b0});
            if (cpu_be[1]) $fdisplay(f, "IR %02x", {cpu_addr[7:1], 1'b1});
        end
    end
endmodule

module tb;
    reg clk = 0, reset_n = 0;
    wire done_n, done_o;
    always #5 clk = ~clk;
    board #(.OLD(0), .TRACE("trace_new.txt"), .PROG("prog.hex")) bn (.clk(clk), .reset_n(reset_n), .done(done_n));
    board #(.OLD(1), .TRACE("trace_old.txt"), .PROG("prog.hex")) bo (.clk(clk), .reset_n(reset_n), .done(done_o));
    integer cyc = 0;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (cyc == 40) reset_n <= 1;
        if (cyc == 300000) begin $display("TIMEOUT new_done=%0d old_done=%0d", done_n, done_o); $finish; end
        if (done_n && done_o) begin
            $display("BOTH DONE at cycle %0d", cyc);
            $display("IO writes at a board ce (PIC view): ucore %0d, lost %0d, double %0d; old CPU %0d, lost %0d, double %0d -> %s", bn.io_total, bn.io_lost, bn.io_double,
                     bo.io_total, bo.io_lost, bo.io_double, (bo.io_lost == 0 && bo.io_double == 0) ? "PASS" : "FAIL");
            $finish;
        end
    end
    // report each CPU's own finishing time
    reg rn = 0, ro = 0;
    always @(posedge clk) begin
        if (done_n && !rn) begin rn <= 1; $display("ucore done at cycle %0d", cyc); end
        if (done_o && !ro) begin ro <= 1; $display("old CPU done at cycle %0d", cyc); end
    end
endmodule
