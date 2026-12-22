// SPDX-License-Identifier: GPL-2.0-or-later
// irem72 S2 (--fit): drop-in replacement for upstream's v30_bus (e54dee5, nec_test ucore) built around the FORMER VHDL V30
// (upstream 06fcfaf rtl/v30/cpu.vhd, RobertPeip's WonderSwan v30mz, GPL-2; see docs/S2-fit.md for the licence notes).
// Same port list as v30_bus, so m72.v only changes the module name (and one `ready` term, see prep_src.py).
//
// What the old CPU offers (06fcfaf m72.v): memory bus = 1-clk pulses bus_read / bus_write with bus_addr (byte address), bus_be (write only),
// bus_datawrite; read data is sampled 2 CPU ticks (ce_4x) after the pulse from bus_dataread (a combinational function of bus_addr in the old
// board); a separate 8-bit IO bus RegBus_* (rden / wren held until the next ce, data sampled one tick after rden); interrupt: irqrequest_in level,
// irqvector_in = vector byte address (number * 4), irqrequest_ack.
// What the e54dee5 board expects (v30_bus): word-aligned address + byte enables, level strobes held >= 2 clk, read data valid while the strobe is
// up, `ready` low = wait, IO native 16-bit with byte enables, int_ack level.
//
// Adapter = one serialised bus cycle per CPU request, the CPU frozen (ce_4x = 0) while it runs:
//   clk0  pulse seen (comb) -> freeze at once, latch address/data, set strobe flops
//   clk1  strobe + address visible (S1)
//   clk2  (S2) if `ready`: sample cpu_din, drop strobes, release the CPU (clk3 is its first tick); else hold (SDRAM / sprite / tile wait)
//         IO WRITE: m72_pic takes it only on a board ce edge, so the strobe stays up until exactly one `ce` has seen it (none = the PIC's
//         init/mask write is lost, two = its init sequence skips a step); S2 repeats until then. All other IO registers sample every clk.
//   clk3  (S3) only if an IO request was queued behind a memory request of the same tick: load it (S1, S2 as above)
// `ready` must be low while a DDR2/SDRAM CPU access is in flight; prep_src.py --fit ANDs `~(mem_rq_active | cpu_new_sdr_req)` into it (the ucore
// handled that by CE freeze; here the CPU is frozen by this adapter instead).
// CPU time: board ce pulses that arrive while the CPU is frozen are queued (saturating at 3) and replayed >= 2 clk apart (the board's own burst
// spacing), so a bus cycle does not cost CPU time beyond the 3 frozen clocks being recovered by the replay. Excess is lost (CPU a little slow).
// Byte lanes as in the 06fcfaf board: odd byte address -> data on the high lane (be {b0,0}); odd read -> {8'h00, word[15:8]}.
// Not cycle exact (neither was the old board). Savestate ports tied off. code_fetch is 0 (prefetch not distinguishable on the old bus).
module v30_vhdl_bus #(
    parameter SS_IDX = -1,
    parameter CE_GAP = 4          // min. number of CPU ticks (ce_4x) between two CPU ce; the 06fcfaf board gave exactly 4
) (
    input             clk,
    input             ce,
    input             reset,
    input             ready,

    output     [19:0] cpu_addr,
    output      [1:0] cpu_be,
    output     [15:0] cpu_dout,
    input      [15:0] cpu_din,

    output            mem_rd,
    output            io_rd,
    output            mem_wr_pending,
    output            mem_wr,
    output            io_wr,
    output            code_fetch,

    input             int_req,
    input       [7:0] int_vector,
    output            int_ack,

    output    [223:0] dbg_regs,

    ssbus_if.slave    ssbus,
    input             ss_restore_done,
    output            ss_quiet
);

wire [15:0] x_cs, x_ip;                 // S13: the CPU's CS and IP for the observation block
assign dbg_regs   = {192'd0, x_cs, x_ip};
assign code_fetch = 1'b0;

// savestate section answers "empty" if a real chain is ever attached; with the stub master this folds away
always_ff @(posedge clk) ssbus.setup(SS_IDX, 0, 1);

// ---------------------------------------------------------------- the old CPU
wire        c_rd, c_wr, c_ack;
wire [1:0]  c_be;
wire [19:0] c_addr;
wire [15:0] c_dw;
wire [7:0]  rb_din, rb_adr;
wire        rb_wren, rb_rden;
reg  [15:0] rd_word;       // data of the last served memory read (word as the board returned it)
reg         rd_a0;         // address bit 0 of that read
reg  [7:0]  rb_dout;
reg         cpu_ce, cpu_ce4x;

cpu u_cpu (
    .clk(clk), .ce(cpu_ce), .ce_4x(cpu_ce4x), .reset(reset),
    .turbo(1'b0), .SLOWTIMING(1'b0),
    .cpu_idle(), .cpu_halt(), .cpu_irqrequest(), .cpu_prefix(),
    .bus_read(c_rd), .bus_write(c_wr), .bus_be(c_be), .bus_addr(c_addr), .bus_datawrite(c_dw),
    .bus_dataread(rd_a0 ? {8'h00, rd_word[15:8]} : rd_word),
    .irqrequest_in(int_req), .irqvector_in({int_vector, 2'b00}), .irqrequest_ack(c_ack),
    .load_savestate(1'b0),
    .cpu_done(), .cpu_export_opcode(), .cpu_export_reg_cs(x_cs), .cpu_export_reg_ip(x_ip),
    .RegBus_Din(rb_din), .RegBus_Adr(rb_adr), .RegBus_wren(rb_wren), .RegBus_rden(rb_rden), .RegBus_Dout(rb_dout),
    .sleep_savestate(1'b0),
    .SSBUS_Din(64'd0), .SSBUS_Adr(7'd0), .SSBUS_wren(1'b0), .SSBUS_rst(1'b0), .SSBUS_Dout()
);

// ---------------------------------------------------------------- request detection
reg       rden_q, wren_q;
reg [7:0] adr_q, din_q;
always @(posedge clk) begin
    rden_q <= rb_rden; wren_q <= rb_wren; adr_q <= rb_adr; din_q <= rb_din;
end
wire io_rd_new = rb_rden & (~rden_q | rb_adr != adr_q);
wire io_wr_new = rb_wren & (~wren_q | rb_adr != adr_q | rb_din != din_q);
wire pulse_now = c_rd | c_wr | io_rd_new | io_wr_new;

// ---------------------------------------------------------------- bus FSM
localparam [1:0] ST_IDLE = 2'd0, ST_S1 = 2'd1, ST_S2 = 2'd2, ST_S3 = 2'd3;
reg [1:0]  st;
reg        busy;
reg        q_io, q_io_wr;             // an IO request queued behind a memory request of the same tick
reg [7:0]  q_radr, q_rdin;
reg        o_io, o_wr;                // operation in flight
reg [19:0] a_r;  reg [1:0] be_r;  reg [15:0] dout_r;
reg        s_mem_rd, s_io_rd, s_mem_wr, s_io_wr;
reg        o_a0;

assign cpu_addr = a_r;  assign cpu_be = be_r;  assign cpu_dout = dout_r;
assign mem_rd = s_mem_rd;  assign io_rd = s_io_rd;
assign mem_wr = s_mem_wr;  assign mem_wr_pending = s_mem_wr;  assign io_wr = s_io_wr;
assign ss_quiet = ~busy;

// operation to load: at clk0 straight from the CPU outputs (memory request first), at S3 the queued IO request
wire        idle_start = (st == ST_IDLE) & pulse_now;
wire        nxt_start  = (st == ST_S3) & q_io;
wire        mem_first  = c_rd | c_wr;
wire        n_io   = nxt_start | ~mem_first;
wire        n_wr   = nxt_start ? q_io_wr : (mem_first ? c_wr : io_wr_new);
wire [7:0]  n_radr = nxt_start ? q_radr : rb_adr;
wire [7:0]  n_rdin = nxt_start ? q_rdin : rb_din;

always @(posedge clk) begin
    if (reset) begin
        st <= ST_IDLE; busy <= 1'b0; q_io <= 1'b0;
        s_mem_rd <= 1'b0; s_io_rd <= 1'b0; s_mem_wr <= 1'b0; s_io_wr <= 1'b0;
        o_io <= 1'b0; o_wr <= 1'b0; o_a0 <= 1'b0; a_r <= 20'd0; be_r <= 2'b00; dout_r <= 16'd0;
        rd_word <= 16'd0; rd_a0 <= 1'b0; rb_dout <= 8'd0;
    end else begin
        if (idle_start) begin
            busy <= 1'b1;
            q_io <= mem_first & (io_rd_new | io_wr_new);
            q_io_wr <= io_wr_new;  q_radr <= rb_adr;  q_rdin <= rb_din;
        end
        if (nxt_start) q_io <= 1'b0;
        if (idle_start | nxt_start) begin
            o_io <= n_io;  o_wr <= n_wr;  st <= ST_S1;
            if (n_io) begin
                a_r    <= {12'h000, n_radr[7:1], 1'b0};
                be_r   <= n_radr[0] ? 2'b10 : 2'b01;
                dout_r <= n_radr[0] ? {n_rdin, 8'h00} : {8'h00, n_rdin};
                o_a0   <= n_radr[0];
                s_io_rd <= ~n_wr;  s_io_wr <= n_wr;  s_mem_rd <= 1'b0;  s_mem_wr <= 1'b0;
            end else begin
                a_r    <= {c_addr[19:1], 1'b0};
                be_r   <= n_wr ? (c_addr[0] ? {c_be[0], 1'b0} : c_be) : (c_addr[0] ? 2'b10 : 2'b11);
                dout_r <= c_addr[0] ? {c_dw[7:0], 8'h00} : c_dw;
                o_a0   <= c_addr[0];
                s_mem_rd <= ~n_wr;  s_mem_wr <= n_wr;  s_io_rd <= 1'b0;  s_io_wr <= 1'b0;
            end
        end else case (st)
            ST_S1: begin st <= ST_S2; if (ce) s_io_wr <= 1'b0; end
            ST_S2: begin
              if (ce) s_io_wr <= 1'b0;                    // IO write: the strobe ends on the first board ce that sees it
              if (ready & (~s_io_wr | ce)) begin
                s_mem_rd <= 1'b0; s_io_rd <= 1'b0; s_mem_wr <= 1'b0;
                if (!o_wr) begin
                    if (o_io) rb_dout <= o_a0 ? cpu_din[15:8] : cpu_din[7:0];
                    else begin rd_word <= cpu_din; rd_a0 <= o_a0; end
                end
                if (q_io) st <= ST_S3;                    // S3 loads the queued IO request
                else begin busy <= 1'b0; st <= ST_IDLE; end
              end
            end
            ST_S3: begin busy <= 1'b0; st <= ST_IDLE; end   // (the queued-IO case is handled by nxt_start above)
            default: ;
        endcase
    end
end

// ---------------------------------------------------------------- CPU clock enables (board ce queued while frozen, replayed >= 2 clk apart)
reg [1:0] pend;
wire      go    = ~busy & ~pulse_now;                  // CPU may tick (ce_4x)
wire      want  = ce | (pend != 2'd0);
// The old CPU's sub-FSMs (prefetch READ->WAIT->RECEIVE, bus REQ->WAIT->REC) are written for ce every 4th tick: the data of a bus read is
// sampled 2 ticks after its pulse and a main-FSM request (on a ce tick) discards an in-flight prefetch. Tick spacing is therefore counted in
// ACTIVE ticks (the frozen clocks do not count) and never below CE_GAP.
reg [2:0] since;                                       // ticks since the last ce tick
wire      fire  = want & go & (since >= CE_GAP - 1) & ~reset;
always_comb begin cpu_ce4x = go; cpu_ce = fire; end
always @(posedge clk) begin
    if (reset) since <= 3'd0;
    else if (go) since <= fire ? 3'd0 : (since == 3'd7 ? since : since + 3'd1);
    if (reset) pend <= 2'd0;
    else case ({ce, fire})
        2'b10: if (pend != 2'd3) pend <= pend + 2'd1;
        2'b01: pend <= pend - 2'd1;
        default: ;
    endcase
end

// ---------------------------------------------------------------- interrupt acknowledge: the old CPU's 1-ce pulse becomes a flag that is
// presented until the board's PIC has seen it at one of ITS ce edges (the PIC runs on the board ce, our ce_old may be a replayed one)
reg ack_q, ack_hold;
always @(posedge clk) begin
    ack_q <= c_ack;
    if (reset) ack_hold <= 1'b0;
    else if (c_ack & ~ack_q) ack_hold <= 1'b1;
    else if (ce & ack_hold) ack_hold <= 1'b0;
end
assign int_ack = ack_hold;

endmodule
