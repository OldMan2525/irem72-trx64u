// S16 bench: CPU writes into the tile RAM of the real board_b_d_layer (--ddr tree): word writes change both bytes, a byte write changes its own byte only.
// Strobes as rtl/v30_vhdl_bus.sv drives them: WR / WR_WAIT level until wr_ready is seen. Upstream (both bytes written on every write) fails this bench.
`timescale 1ns / 1ps
module tb_layer_be;
    reg clk = 0; always #15.625 clk = ~clk;
    reg [1:0] cnt = 0; always @(posedge clk) cnt <= cnt + 1'b1;
    wire ce = (cnt == 0);
    reg [8:0] he = 0; always @(posedge clk) if (ce) he <= he + 1'b1;
    reg [15:0] din = 0; reg [19:0] a = 0; reg [1:0] be = 0; reg wr = 0;
    wire ready; wire [15:0] dout;
    ssbus_if s0(), s1(), s2(), s3(), s4();
    board_b_d_layer #(.SS_IDX_RAM0(0)) dut (.CLK_32M(clk), .CE_PIX(ce), .DIN(din), .DOUT(dout), .A(a), .RD(1'b0), .WR(wr), .WR_WAIT(wr), .wr_ready(ready),
        .IO_DIN(din), .IO_BE(be), .VSCK(1'b0), .HSCK(1'b0), .NL(1'b0), .VE(9'd0), .HE(he), .BIT(), .COL(), .CP15(), .CP8(), .hint_v(), .hint_addr(),
        .sdr_data(32'd0), .sdr_addr(), .sdr_req(), .sdr_rdy(1'b0), .enabled(1'b1), .paused(1'b0), .m84(1'b1),
        .ssbus_ram0(s0), .ssbus_ram1(s1), .ssbus_ram2(s2), .ssbus_ram3(s3), .ssbus_regs(s4), .ss_restore(1'b0));
    integer errs = 0;
    task write(input [19:0] ad, input [1:0] b, input [15:0] d);
        begin
            @(posedge clk); #1 a = ad; be = b; din = d; wr = 1;
            @(posedge clk); while (!ready) @(posedge clk);
            #1 wr = 0; repeat (3) @(posedge clk);
        end
    endtask
    task expect_word(input [19:0] ad, input [15:0] v);
        begin
            @(posedge clk); #1 a = ad; repeat (2) @(posedge clk); #1;
            if (dout !== v) begin errs = errs + 1; $display("  word %h: got %h want %h", ad, dout, v); end
        end
    endtask
    initial begin
        repeat (10) @(posedge clk);
        write(20'h100, 2'b11, 16'h1234); write(20'h102, 2'b11, 16'h5678);
        expect_word(20'h100, 16'h1234); expect_word(20'h102, 16'h5678);
        write(20'h100, 2'b01, 16'h00AB); expect_word(20'h100, 16'h12AB);     // even byte: data on the low lane, the other lane 0
        write(20'h100, 2'b10, 16'hCD00); expect_word(20'h100, 16'hCDAB);     // odd byte
        write(20'h102, 2'b10, 16'hEF00); expect_word(20'h102, 16'hEF78);
        expect_word(20'h100, 16'hCDAB);
        $display("RESULT %s (%0d wrong)", errs == 0 ? "PASS" : "FAIL", errs);
        $finish;
    end
endmodule
