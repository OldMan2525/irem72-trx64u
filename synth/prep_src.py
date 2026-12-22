#!/usr/bin/env python3
"""irem72 S0: make the source copy the OOC synth (and the workspace lint) reads.
   prep_src.py <upstream checkout> <out dir> [--trim|--fit|--ddr] [--hexdir=<path as the synthesis tool sees it>]
Copies rtl/ and sys/iir_filter.v of the pristine upstream into <out>, then applies edits, each of which must match EXACTLY ONCE (else FATAL).
 portability (always): procedural assignments to `wire` outputs / wires that Quartus tolerates and Vivado may reject (PROCASSWIRE in Verilator).
                       --hexdir=<dir/>: the V30 microcode hex path (HEXDIR, default "rtl/v30/" = relative to the cwd, a Quartus convention) made explicit,
                       e.g. the path INSIDE the docker container (the OOC run also cd's into <out>, so the default works too).
 --trim (parameterised, default = upstream values): the BRAM trims of docs/S0-analysis.md section i:
                       WRAM_AW 13 (work RAM 16 KB, upstream 16 = 128 KB), SAMPLE_AW 10 (the sample ROM leaves block RAM, upstream 17 = 128 KB;
                       10 is a stand-in for the DDR2 prefetch buffer), PROM_AW 12 (MCU program 4 KB, upstream 13).
--fit (implies --trim; docs/S2-fit.md): the LUT-budget variant, every edit parameterised (defaults = upstream, the OOC top picks the fit values):
                       CPU = the former VHDL V30 (upstream 06fcfaf, fetched with `git fetch --depth 1` if missing) behind rtl/v30_vhdl_bus.sv (m72.v instantiates it
                       instead of v30_bus, READY also low while a CPU DDR2/SDRAM access is in flight); m72 parameter HAS_MCU (default 1; 0 = no mcu / nu8051 /
                       mcu_emulator, mailbox MCU side idle as upstream's "no PROM loaded" state); m72 parameter LPF_SIMPLE (default 0 = IIR; 1 = rtl/lpf1.sv one-pole,
                       no DSP). The OOC top copy fit/m72_ooc_top.sv instantiates m72 with HAS_MCU=0, LPF_SIMPLE=1.
--ddr (implies --fit; docs/S3-mem.md): the DDR2 bridge's two upstream hooks, as a different tree (no defaults to keep: the SDRAM-era board is not built from it):
                       board_b_d_layer parameter LOOKAHEAD (0 = upstream scan address; the --ddr tree sets 1): in the CE_PIX clock with SH[2:0]==1 the tile RAM's port B reads the
                       attribute of the tile TWO tiles ahead (SH +16, or -16 under NL), the next clock forms its ROM address, and `hint_v` / `hint_addr` pulse one clock; board_b_d ORs
                       the region base (as board_b_d_sdram does) and m72 exports sdr_bg_hint_v[1:0] / sdr_bg_hint_a0 / sdr_bg_hint_a1 (layer A / B) for irem_mem's touch path.
                       sample_rom: the 128 KB BRAM leaves the design: m72 gets smp_addr[17:0] (the byte pointer, level) and smp_data[7:0] (the byte read from DDR2 by irem_mem).
                       The OOC top copy ddr/m72_ooc_top.sv carries the new ports.
Always writes <out>/files.lst = the resolved file list (kind path; sv/v/vhdl relative to <out>, stub relative to this repo) read by ooc.tcl, lint_local.sh, slang_check.py.
The pristine files are never touched (their sha256 stay valid for rtl/NOTICE)."""
import os, re, shutil, sys

def main():
    if len(sys.argv) < 3:
        print("usage: prep_src.py <upstream> <out> [--trim]"); return 2
    up, out = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    ddr = "--ddr" in sys.argv[3:]
    fit = "--fit" in sys.argv[3:] or ddr
    trim = "--trim" in sys.argv[3:] or fit
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if os.path.exists(out): shutil.rmtree(out)
    os.makedirs(out + "/sys")
    shutil.copytree(up + "/rtl", out + "/rtl")
    shutil.copy(up + "/sys/iir_filter.v", out + "/sys/iir_filter.v")

    def edit(rel, old, new, count=1):
        p = os.path.join(out, rel)
        s = open(p).read()
        n = s.count(old)
        if n != count:
            print("FATAL: %s: expected %d match(es) of %r, found %d" % (rel, count, old, n)); sys.exit(1)
        open(p, "w").write(s.replace(old, new))

    # --- portability
    edit("rtl/sound.sv", "wire [7:0] z80_din;", "reg [7:0] z80_din;")
    for sig, w in (("data_a", "[31:0]"), ("data_b", "[31:0]"), ("sdr_addr", "[24:0]")):
        edit("rtl/board_b_d_sdram.sv", "    output %s %s," % (w, sig), "    output reg %s %s," % (w, sig))
    for sig in ("rdy_a", "rdy_b"):
        edit("rtl/board_b_d_sdram.sv", "    output %s," % sig, "    output reg %s," % sig)
    edit("rtl/board_b_d_sdram.sv", "    output sdr_req,", "    output reg sdr_req,")
    # outputs driven from always blocks (Vivado: Synth 8-2577; found with slang, the strict SV elaborator, see synth/slang_check.py)
    def make_logic(rel, name):
        p = os.path.join(out, rel); s = open(p).read()
        pat = re.compile(r"^(\s*)output(\s+(?:\[[^\]]*\]\s*)?)" + re.escape(name) + r"\b", re.M)
        new, n = pat.subn(lambda m: m.group(1) + "output logic" + m.group(2) + name, s)
        if n != 1:
            print("FATAL: %s: output %s declared %d times" % (rel, name, n)); sys.exit(1)
        open(p, "w").write(new)
    for n in ("bg_a_memrq", "bg_b_memrq", "bg_palette_memrq", "iset", "iset_data", "sdr_addr", "sound_memrq",
              "sprite_dma", "sprite_memrq", "sprite_palette_memrq", "writable"):
        make_logic("rtl/pal.sv", n)
    for f in ("rtl/board_b_d_layer.sv", "rtl/sprite.sv"):
        for n in ("sdr_addr", "sdr_req"):
            make_logic(f, n)
    for n in ("hs_data_out", "hs_data_ready", "sdr_cpu_addr", "sdr_cpu_din", "sdr_cpu_req", "sdr_cpu_wr_sel"):
        make_logic("rtl/m72.v", n)
    # the interface array ssb is used (work RAM adaptor) before its declaration: declare it before the first use
    edit("rtl/m72.v", "ssbus_if ssbus();\nssbus_if ssb[SSIDX_COUNT]();\n", "ssbus_if ssbus();\n")
    edit("rtl/m72.v", "reg        ss_glb_wr;\n", "ssbus_if ssb[SSIDX_COUNT]();\nreg        ss_glb_wr;\n")
    for a in sys.argv[3:]:
        if a.startswith("--hexdir="):
            edit("rtl/v30/v30u_ucrom.sv", 'parameter string HEXDIR = "rtl/v30/"', 'parameter string HEXDIR = "%s"' % a.split("=", 1)[1])

    # --- trims (parameterised)
    if trim:
        edit("rtl/m72.v", "wire [15:0] work_ram_dout;", "localparam WRAM_AW = 13; // upstream 16\nwire [15:0] work_ram_dout;")
        edit("rtl/m72.v", "wire [15:0] work_ram_addr_b;", "wire [WRAM_AW-1:0] work_ram_addr_b;")
        edit("rtl/m72.v", "ram_be_ss_adaptor #(.WIDTHAD(16),", "ram_be_ss_adaptor #(.WIDTHAD(WRAM_AW),")
        edit("rtl/m72.v", ".addr_in(hs_address[16:1]),", ".addr_in(hs_address[WRAM_AW:1]),")
        edit("rtl/m72.v", "dualport_ram_be #(.BYTES(2), .WIDTHAD(16)) work_ram(", "dualport_ram_be #(.BYTES(2), .WIDTHAD(WRAM_AW)) work_ram(")
        edit("rtl/m72.v", ".address_a(cpu_mem_addr[16:1]),", ".address_a(cpu_mem_addr[WRAM_AW:1]),")
        edit("rtl/sample_rom.sv", "dpramv #(.widthad_a(17)) sample_rom", "localparam SAMPLE_AW = 10; // upstream 17\ndpramv #(.widthad_a(SAMPLE_AW)) sample_rom")
        edit("rtl/sample_rom.sv", ".address_a(sample_addr[16:0]),", ".address_a(sample_addr[SAMPLE_AW-1:0]),")
        edit("rtl/sample_rom.sv", ".address_b(bram_addr[16:0]),", ".address_b(bram_addr[SAMPLE_AW-1:0]),")
        edit("rtl/mcu.sv", "dpramv_cen #(.widthad_a(13)) prom (", "dpramv_cen #(.widthad_a(12)) prom ( // upstream 13")
        edit("rtl/mcu.sv", ".address_b(bram_addr[12:0]),", ".address_b(bram_addr[11:0]),")
    # --- fit (parameterised, defaults = upstream)
    OLD = "06fcfaf1d0358cb380d492e6610ee65320263e8d"
    VHDL = ["registerpackage", "export", "bus_savestates", "reg_savestates", "divider", "cpu"]
    if fit:
        import subprocess
        def git(*a):
            return subprocess.run(["git", "-C", up] + list(a), capture_output=True, text=True)
        if git("cat-file", "-e", OLD).returncode != 0:
            r = git("fetch", "-q", "--depth", "1", "origin", OLD)
            if r.returncode != 0:
                print("FATAL: cannot fetch %s (ssh key to github?): %s" % (OLD[:7], r.stderr.strip())); sys.exit(1)
        os.makedirs(out + "/rtl/v30old"); os.makedirs(out + "/rtl/fit"); os.makedirs(out + "/fit")
        for f in VHDL:
            r = git("show", "%s:rtl/v30/%s.vhd" % (OLD, f))
            if r.returncode != 0 or not r.stdout:
                print("FATAL: git show %s:rtl/v30/%s.vhd failed" % (OLD[:7], f)); sys.exit(1)
            open("%s/rtl/v30old/%s.vhd" % (out, f), "w", newline="").write(r.stdout)
        shutil.copy(repo + "/rtl/v30_vhdl_bus.sv", out + "/rtl/v30old/v30_vhdl_bus.sv")
        shutil.copy(repo + "/rtl/lpf1.sv", out + "/rtl/fit/lpf1.sv")
        # 1. CPU swap: same port list, only the module name and READY change
        edit("rtl/m72.v", "v30_bus #(.SS_IDX(SSIDX_V30)) v30(", "v30_vhdl_bus #(.SS_IDX(SSIDX_V30)) v30(")
        edit("rtl/m72.v", "    .ready(v30_ready),",
             "    .ready(v30_ready & ~(mem_rq_active | cpu_new_sdr_req)), // fit: the old CPU is frozen by the adapter, not by the CE train, while a CPU SDRAM/DDR2 access runs")
        # 2. MCU parameter
        edit("rtl/m72.v", "    parameter [63:0] SS_VERSION = 64'd0\n) (",
             "    parameter [63:0] SS_VERSION = 64'd0,\n    parameter bit HAS_MCU    = 1,  // 0: no i8751 (nu8051 + HLE emulator removed); the mailbox's MCU side idles as upstream does with no PROM loaded\n"
             "    parameter bit LPF_SIMPLE = 0   // 1: one-pole sample / music low-pass (rtl/fit/lpf1.sv, no DSP) instead of the IIR_filter\n) (")
        edit("rtl/m72.v", "mcu #(.SS_IDX(SSIDX_MCU_CPU), .SS_IDX_EMU(SSIDX_MCU_EMU)) mcu(",
             "generate if (HAS_MCU) begin : g_mcu\nmcu #(.SS_IDX(SSIDX_MCU_CPU), .SS_IDX_EMU(SSIDX_MCU_EMU)) mcu(")
        edit("rtl/m72.v", "    .ssbus_emu(ssb[SSIDX_MCU_EMU])\n);\n", "    .ssbus_emu(ssb[SSIDX_MCU_EMU])\n);\nend endgenerate\n")
        edit("rtl/m72.v", "wire z80_sample_inc, mcu_sample_inc;\n",
             "wire z80_sample_inc, mcu_sample_inc;\n"
             "generate if (!HAS_MCU) begin : g_nomcu   // the MCU held in reset: mailbox MCU side idle, port 1 at the silence code, no sample pointer activity\n"
             "    assign mcu_ram_addr = 12'd0, mcu_ram_dout = 8'd0, mcu_ram_cs = 1'b0, mcu_ram_we = 1'b0;\n"
             "    assign mcu_sample_out = 8'h80, mcu_sample_addr_wr = 2'b00, mcu_sample_addr = 16'd0, mcu_sample_inc = 1'b0;\n"
             "end endgenerate\n")
        # 3. filters
        edit("rtl/m72.v", "// 3.5Khz 2nd order low pass filter with additional 10dB attenuation\nIIR_filter #(",
             "generate if (!LPF_SIMPLE) begin : g_iir\n// 3.5Khz 2nd order low pass filter with additional 10dB attenuation\nIIR_filter #(")
        edit("rtl/m72.v", "\t.output_l(filtered_ym_audio),\n    .output_r()\n);\n",
             "\t.output_l(filtered_ym_audio),\n    .output_r()\n);\nend else begin : g_lpf1\n"
             "lpf1 #(.K(7), .ATT10(1)) samples_lpf (.clk(CLK_32M), .reset(~reset_n), .ce(ce_filter), .x({signed_mcu_sample[7:0], 8'd0}), .y(filtered_mcu_sample));\n"
             "lpf1 #(.K(6), .ATT10(0)) music_lpf   (.clk(CLK_32M), .reset(~reset_n), .ce(ce_filter), .x(ym_audio), .y(filtered_ym_audio));\n"
             "end endgenerate\n")
        # the OOC top: HAS_MCU = 0, LPF_SIMPLE = 1
        t = open(repo + "/synth/stubs/m72_ooc_top.sv").read()
        if t.count("    m72 m72 (") != 1:
            print("FATAL: stubs/m72_ooc_top.sv: expected one 'm72 m72 (' instance"); sys.exit(1)
        open(out + "/fit/m72_ooc_top.sv", "w").write(t.replace("    m72 m72 (", "    m72 #(.HAS_MCU(1'b0), .LPF_SIMPLE(1'b1)) m72 ("))
    # --- ddr: layer look-ahead hints + the sample ROM out of BRAM
    if ddr:
        L = "rtl/board_b_d_layer.sv"
        # S16: CPU writes into the tile RAM honour the byte enables (IO_BE is cpu_be on the board). Upstream writes both bytes of the word on any write; MAME's m72 video RAM merges by mem_mask.
        for n, a1, be in (("00", "~A[1]", 0), ("01", "~A[1]", 1), ("10", "A[1]", 0), ("11", "A[1]", 1)):
            edit(L, ".q_a(dout_%s),\n    .wren_a(wr_commit & %s)," % (n, a1), ".q_a(dout_%s),\n    .wren_a(wr_commit & %s & IO_BE[%d])," % (n, a1, be))
        edit(L, "module board_b_d_layer #(\n    parameter SS_IDX_RAM0 = -1\n) (", "module board_b_d_layer #(\n    parameter SS_IDX_RAM0 = -1,\n    parameter bit LOOKAHEAD = 0,  // 1: hint the ROM address of the tile LEAD tiles ahead (hint_v / hint_addr)\n    parameter LEAD = 4            // tiles; the hints of the last LEAD tiles of a line aim at the first tiles of the NEXT line (row SV + 1)\n) (")
        edit(L, "    input m84,\n", "    input m84,\n\n    output reg hint_v,\n    output reg [20:0] hint_addr,\n")
        edit(L, "wire [11:0] scan_addr = {SV[8:3], SH[8:3]};",
             "// look-ahead: in the CE_PIX clock of SH[2:0]==1 (the clock the current tile's attribute is sampled from the PREVIOUS clock's data) port B reads the tile LEAD ahead;\n"
             "// the last LEAD tiles of a line look at the first tiles of the next line: row SV + 1 (assumes the vertical scroll is unchanged)\n"
             "wire la_slot = LOOKAHEAD & CE_PIX & (SH[2:0] == 3'b001);\n"
             "wire [5:0] la_het = HE[8:3];\n"
             "wire la_wrap = NL ? (la_het < LEAD) : (32'(la_het) >= 64 - LEAD);\n"
             "wire [8:0] SH_LA = NL ? SH - 9'(LEAD * 8) : SH + 9'(LEAD * 8);\n"
             "wire [8:0] SV_LA = la_wrap ? SV + 9'd1 : SV;\n"
             "wire [11:0] scan_addr = la_slot ? {SV_LA[8:3], SH_LA[8:3]} : {SV[8:3], SH[8:3]};")
        edit(L, "\n\nendmodule", "\n// look-ahead hint: the clock after la_slot the RAM shows the attribute of the tile two ahead\n"
             "reg la_cap = 1'b0;\nreg [2:0] la_rv0 = 3'd0;\n"
             "always @(posedge CLK_32M) begin\n"
             "    la_cap <= la_slot;\n    if (la_slot) la_rv0 <= SV_LA[2:0];\n"
             "    hint_v <= 1'b0;\n"
             "    if (la_cap) begin\n"
             "        hint_v <= 1'b1;\n"
             "        hint_addr <= m84 ? { attrib_0[15:0], la_rv0 ^ {3{attrib_1[6]}}, 2'b00 } : { 2'b00, attrib_0[13:0], la_rv0 ^ {3{attrib_0[15]}}, 2'b00 };\n"
             "    end\n"
             "end\n\nendmodule")
        B = "rtl/board_b_d.sv"
        edit(B, "    input sdr_rdy,\n", "    input sdr_rdy,\n\n    output [1:0] bg_hint_v,                 // layer A / B look-ahead hints (one clk32 pulse), the address with the region base ORed in\n    output [24:0] bg_hint_a0,\n    output [24:0] bg_hint_a1,\n")
        edit(B, "wire [20:0] addr_a, addr_b;\n", "wire [20:0] addr_a, addr_b;\nwire hint_v_a, hint_v_b;\nwire [20:0] hint_addr_a, hint_addr_b;\n"
             "assign bg_hint_v = {hint_v_b, hint_v_a};\n"
             "assign bg_hint_a0 = REGION_BG_A.base_addr[24:0] | hint_addr_a;\n"
             "assign bg_hint_a1 = m84 ? ( REGION_BG_A.base_addr[24:0] | hint_addr_b ) : ( REGION_BG_B.base_addr[24:0] | hint_addr_b );\n")
        edit(B, "board_b_d_layer #(.SS_IDX_RAM0(SSIDX_LAYER_A_RAM0)) layer_a(", "board_b_d_layer #(.SS_IDX_RAM0(SSIDX_LAYER_A_RAM0), .LOOKAHEAD(1'b1)) layer_a(")
        edit(B, "board_b_d_layer #(.SS_IDX_RAM0(SSIDX_LAYER_B_RAM0)) layer_b(", "board_b_d_layer #(.SS_IDX_RAM0(SSIDX_LAYER_B_RAM0), .LOOKAHEAD(1'b1)) layer_b(")
        edit(B, "    .sdr_addr(addr_a),\n", "    .hint_v(hint_v_a),\n    .hint_addr(hint_addr_a),\n    .sdr_addr(addr_a),\n")
        edit(B, "    .sdr_addr(addr_b),\n", "    .hint_v(hint_v_b),\n    .hint_addr(hint_addr_b),\n    .sdr_addr(addr_b),\n")
        M = "rtl/m72.v"
        edit(M, "    input sdr_bg_rdy,\n", "    input sdr_bg_rdy,\n    output [1:0] sdr_bg_hint_v,\n    output [24:0] sdr_bg_hint_a0,\n    output [24:0] sdr_bg_hint_a1,\n    output [17:0] smp_addr,\n    input [7:0] smp_data,\n")
        edit(M, "    .sdr_rdy(sdr_bg_rdy),\n", "    .sdr_rdy(sdr_bg_rdy),\n    .bg_hint_v(sdr_bg_hint_v),\n    .bg_hint_a0(sdr_bg_hint_a0),\n    .bg_hint_a1(sdr_bg_hint_a1),\n")
        # the sample ROM: pointer out, byte in
        S = "rtl/sample_rom.sv"
        edit(S, "    input sample_inc,\n", "    input sample_inc,\n\n    output [17:0] smp_addr,   // ddr: the byte pointer (level), read by the DDR2 bridge\n    input [7:0] smp_data,     // ddr: the byte at smp_addr (the bridge answers within ~1 us of a pointer change)\n")
        p0 = os.path.join(out, S); t = open(p0).read()
        t, n = re.subn(r"localparam SAMPLE_AW = 10; // upstream 17\ndpramv #\(\.widthad_a\(SAMPLE_AW\)\) sample_rom\n\(.*?\n\);\n", "assign sample_data = smp_data;   // ddr: the DDR2 bridge replaces the 128 KB block RAM\n", t, flags=re.S)
        if n != 1: print("FATAL: sample_rom block not found exactly once (%d)" % n); sys.exit(1)
        t = t.replace("reg [17:0] sample_addr = 0;\n", "reg [17:0] sample_addr = 0;\nassign smp_addr = sample_addr;\n")
        open(p0, "w").write(t)
        edit(M, "    .sample_data(sample_rom_data),\n", "    .smp_addr(smp_addr),\n    .smp_data(smp_data),\n    .sample_data(sample_rom_data),\n")
        # S13: observation taps (read only) for rtl/irem_probe.v: the V30 bus, the Z80 bus, pause / wait terms
        Z = "rtl/sound.sv"
        edit(Z, "module sound (\n    input CLK_32M,\n", "module sound (\n    input CLK_32M,\n\n    output [18:0] dbg_z80,   // S13: {out of reset, IORQ_n, MREQ_n, address}\n")
        edit(Z, "wire z80_IORQ_n, z80_RD_n, z80_WR_n, z80_MREQ_n, z80_M1_n;\n",
             "wire z80_IORQ_n, z80_RD_n, z80_WR_n, z80_MREQ_n, z80_M1_n;\nassign dbg_z80 = {~BRQ & ~reset, z80_IORQ_n, z80_MREQ_n, z80_addr};\n")
        edit(M, "    output [17:0] smp_addr,\n", "    output [90:0] dbg_tap,\n    output [17:0] smp_addr,\n")
        edit(M, "sound sound(\n", "wire [18:0] dbg_z80_w;\nsound sound(\n    .dbg_z80(dbg_z80_w),\n")
        p0 = os.path.join(out, M); t = open(p0).read()
        k = t.rindex("endmodule")
        t = (t[:k] + "// S13: [15:0] cpu_din, [31:16] cpu_dout, [51:32] address, [53:52] be, 54 mem_rd, 55 mem_wr, 56 io_rd, 57 io_wr, 58 int_req, 59 int_ack, [78:60] Z80, 79 paused, 80 TNSL, 81 v30_ready,\n"
             "// 82 CPU ROM access running, [90:83] sys_flags\n"
             "assign dbg_tap = { sys_flags, mem_rq_active, v30_ready, TNSL, paused, dbg_z80_w, int_ack, int_req, io_wr, io_rd, mem_wr, mem_rd, cpu_be, cpu_mem_addr, cpu_dout, cpu_din };\n\n" + t[k:])
        open(p0, "w").write(t)
        # the OOC top with the new ports
        os.makedirs(out + "/ddr", exist_ok=True)
        t = open(out + "/fit/m72_ooc_top.sv").read()
        for old, new in (("    input         sdr_bg_rdy,\n", None),):
            pass
        def rep(t, old, new):
            if t.count(old) != 1: print("FATAL: ooc top: %r found %d times" % (old, t.count(old))); sys.exit(1)
            return t.replace(old, new)
        t = rep(t, "    input  wire         sdr_bg_rdy,\n", "    input  wire         sdr_bg_rdy,\n    output wire [1:0]   sdr_bg_hint_v,\n    output wire [24:0]  sdr_bg_hint_a0,\n    output wire [24:0]  sdr_bg_hint_a1,\n    output wire [17:0]  smp_addr,\n    input  wire [7:0]   smp_data,\n")
        t = rep(t, ".sdr_bg_rdy(sdr_bg_rdy),", ".sdr_bg_rdy(sdr_bg_rdy), .sdr_bg_hint_v(sdr_bg_hint_v), .sdr_bg_hint_a0(sdr_bg_hint_a0), .sdr_bg_hint_a1(sdr_bg_hint_a1), .smp_addr(smp_addr), .smp_data(smp_data),")
        open(out + "/ddr/m72_ooc_top.sv", "w").write(t)
    # --- the resolved file list
    lst = []
    for line in open(repo + "/synth/files.f"):
        l = line.split("#")[0].split()
        if len(l) < 2: continue
        if fit and l[1].startswith("rtl/v30/"): continue            # the ucore is not in the fit netlist (nothing may depend on it)
        if fit and l[1] == "synth/stubs/m72_ooc_top.sv": l = ["sv", "fit/m72_ooc_top.sv"]
        lst.append("%s %s" % (l[0], l[1]))
    if fit:
        lst = [x for x in lst if not x.startswith("sv fit/m72_ooc_top.sv")]
        lst += ["sv rtl/fit/lpf1.sv", "sv rtl/v30old/v30_vhdl_bus.sv"] + ["vhdl rtl/v30old/%s.vhd" % f for f in VHDL] + ["sv %s/m72_ooc_top.sv" % ("ddr" if ddr else "fit")]
    open(out + "/files.lst", "w").write("\n".join(lst) + "\n")
    print("prep_src: %s -> %s%s" % (up, out, " (ddr)" if ddr else " (fit)" if fit else " (trimmed)" if trim else ""))
    return 0

sys.exit(main())
