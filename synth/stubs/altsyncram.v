// Portable behavioural stand-in for Intel's altsyncram megafunction (S0, irem72). Same module name and ports as the Quartus primitive, so upstream
// rtl/ram.sv is used UNMODIFIED. Only what rtl/ram.sv instantiates is modelled: operation_mode "BIDIR_DUAL_PORT" (two clocks, optional byte enables)
// and "SINGLE_PORT"; unregistered output = the Cyclone V M10K behaviour (address registered, data valid one clock after the address), a write shows the
// new data of the enabled bytes on the same port (read_during_write "NEW_DATA_NO_NBE_READ"). The cross-port read-during-write case is undefined,
// as it is on the Intel part. Both ports write the one array (inferred true dual-port block RAM in Vivado).
`timescale 1ns / 1ps
module altsyncram #(
    parameter operation_mode                    = "BIDIR_DUAL_PORT",
    parameter address_reg_b                     = "CLOCK1",
    parameter byteena_reg_b                     = "CLOCK1",
    parameter byte_size                         = 8,
    parameter clock_enable_input_a              = "BYPASS",
    parameter clock_enable_input_b              = "BYPASS",
    parameter clock_enable_output_a             = "BYPASS",
    parameter clock_enable_output_b             = "BYPASS",
    parameter indata_reg_b                      = "CLOCK1",
    parameter intended_device_family            = "Cyclone V",
    parameter lpm_type                          = "altsyncram",
    parameter numwords_a                        = 0,
    parameter numwords_b                        = 0,
    parameter outdata_aclr_a                    = "NONE",
    parameter outdata_aclr_b                    = "NONE",
    parameter outdata_reg_a                     = "UNREGISTERED",
    parameter outdata_reg_b                     = "UNREGISTERED",
    parameter power_up_uninitialized            = "FALSE",
    parameter ram_block_type                    = "AUTO",
    parameter read_during_write_mode_port_a     = "NEW_DATA_NO_NBE_READ",
    parameter read_during_write_mode_port_b     = "NEW_DATA_NO_NBE_READ",
    parameter widthad_a                         = 10,
    parameter widthad_b                         = 10,
    parameter width_a                           = 8,
    parameter width_b                           = 8,
    parameter width_byteena_a                   = 1,
    parameter width_byteena_b                   = 1,
    parameter wrcontrol_wraddress_reg_b         = "CLOCK1"
) (
    input  wire [widthad_a-1:0]       address_a,
    input  wire [widthad_b-1:0]       address_b,
    input  wire                       clock0,
    input  wire                       clock1,
    input  wire [width_a-1:0]         data_a,
    input  wire [width_b-1:0]         data_b,
    input  wire                       wren_a,
    input  wire                       wren_b,
    input  wire [width_byteena_a-1:0] byteena_a,
    input  wire [width_byteena_b-1:0] byteena_b,
    output reg  [width_a-1:0]         q_a,
    output reg  [width_b-1:0]         q_b,
    input  wire                       aclr0,
    input  wire                       aclr1,
    input  wire                       addressstall_a,
    input  wire                       addressstall_b,
    input  wire                       clocken0,
    input  wire                       clocken1,
    input  wire                       clocken2,
    input  wire                       clocken3,
    output wire [2:0]                 eccstatus,
    input  wire                       rden_a,
    input  wire                       rden_b
);
    assign eccstatus = 3'd0;
    localparam integer LANES_A = (width_byteena_a > 1) ? width_byteena_a : 1;
    localparam integer LANES_B = (width_byteena_b > 1) ? width_byteena_b : 1;
    localparam integer BS_A    = width_a / LANES_A;
    localparam integer BS_B    = width_b / LANES_B;

    // Vivado's byte-write true dual-port template (UG901 "bytewrite_tdp_ram_readfirst"): each port reads the OLD word every clock and writes the
    // enabled lanes. Read-during-write on the writing port therefore returns the old data (Intel NEW_DATA_NO_NBE_READ returns the new bytes);
    // S0 run 2 (2026-12-21) showed Vivado rejects the per-lane new-data form (Synth 8-2914). Widths a == b in every upstream instance (ram.sv).
    reg [width_a-1:0] ram [0:(1<<widthad_a)-1];
    integer ia, ib;
    always @(posedge clock0) begin
        q_a <= ram[address_a];
        for (ia = 0; ia < LANES_A; ia = ia + 1)
            if (wren_a && (LANES_A == 1 || byteena_a[ia]))
                ram[address_a][ia*BS_A +: BS_A] <= data_a[ia*BS_A +: BS_A];
    end
    generate if (operation_mode == "BIDIR_DUAL_PORT") begin : g_b
        always @(posedge clock1) begin
            q_b <= ram[address_b];
            for (ib = 0; ib < LANES_B; ib = ib + 1)
                if (wren_b && (LANES_B == 1 || byteena_b[ib]))
                    ram[address_b][ib*BS_B +: BS_B] <= data_b[ib*BS_B +: BS_B];
        end
    end else begin : g_nb
        initial q_b = {width_b{1'b0}};
    end endgenerate
endmodule
