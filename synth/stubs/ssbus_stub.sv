// Savestates OFF (S0, irem72). Replaces upstream rtl/savestates.sv + rtl/memory_stream.sv. The ssbus_if interface and ssbus_mux are kept
// (every submodule has an ssbus_if.slave port and calls its access/setup/read_response/write_ack), but the bus master is tied idle:
// select = 8'hFF (no section index is that large, SSIDX_COUNT = 30), read = write = query = 0, so `access()` is a constant 0 and every
// savestate branch in the tree folds away in synthesis (V30 SS read/write network, RAM port-B muxes, auto-SS adaptors, the DDR streamer).
// The ddr_if port of m72 / save_state_data is tied off (acquire = 0, no read/write).
`timescale 1ns / 1ps
interface ssbus_if();
    logic [63:0] data;
    logic [31:0] addr;
    logic [7:0] select;
    logic write;
    logic read;
    logic query;
    logic [63:0] data_out;
    logic ack;

    function logic access(int idx);
        return (select == idx[7:0]) & ~query & (read | write);
    endfunction

    task setup(int idx, input [31:0] count, int width);
        ack <= 0;
        if (select == idx[7:0]) begin
            if (query) begin
                data_out <= { idx[7:0], 22'b0, width[1:0], count };
                ack <= 1;
            end
        end
    endtask

    task read_response(int idx, input [63:0] dout);
        if (select == idx[7:0]) begin
            data_out <= dout;
            ack <= 1;
        end
    endtask

    task write_ack(int idx);
        if (select == idx[7:0]) begin
            ack <= 1;
        end
    endtask

    modport master(
        output data, addr, select, write, read, query,
        input data_out, ack
    );

    modport slave(
        input data, addr, select, write, read, query,
        output data_out, ack,
        import access,
        import setup,
        import read_response,
        import write_ack
    );
endinterface

module ssbus_mux #(parameter COUNT = 4)(
    input clk,
    ssbus_if.master masters[COUNT],
    ssbus_if.slave slave
);
    genvar gi;
    generate
        for (gi = 0; gi < COUNT; gi = gi + 1) begin: gen_loop
            always_comb begin
                masters[gi].data   = slave.data;
                masters[gi].addr   = slave.addr;
                masters[gi].select = slave.select;
                masters[gi].write  = slave.write;
                masters[gi].read   = slave.read;
                masters[gi].query  = slave.query;
            end
        end
    endgenerate
    // the slave side is never answered: the master is idle
    always_comb begin
        slave.data_out = 64'd0;
        slave.ack      = 1'b0;
    end
endmodule

module save_state_data(
    input clk,
    input reset,
    ddr_if.to_host ddr,
    input             read_start,
    input             write_start,
    input  [1:0]      index,
    output            busy,
    ssbus_if.master   ssbus
);
    assign ssbus.data   = 64'd0;
    assign ssbus.addr   = 32'd0;
    assign ssbus.select = 8'hFF;
    assign ssbus.write  = 1'b0;
    assign ssbus.read   = 1'b0;
    assign ssbus.query  = 1'b0;
    assign busy         = 1'b0;

    assign ddr.acquire    = 1'b0;
    assign ddr.addr       = 32'd0;
    assign ddr.wdata      = 64'd0;
    assign ddr.read       = 1'b0;
    assign ddr.write      = 1'b0;
    assign ddr.burstcnt   = 8'd0;
    assign ddr.byteenable = 8'd0;
endmodule
