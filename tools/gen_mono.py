#!/usr/bin/env python3
"""S9 / S14: makes cores/irem72/mono (the flat host copy + the build recipe + core.toml of the Irem M72/M84 large core) out of cores/snes/mono of MultiCore v0.3.7 (the last
tag that has the SNES and the Neo Geo; the tree the core is installed in is v0.4.0):
the host copy with the hdmi_out frame-buffer scan-out and `av_v60` (the large-core video path of notes/large-core-60hz-menu-recipe.md), renamed, with the recipe's fixes.
The Neo Geo's copy (the base up to S13) does not work on the A/V (analogue) port (user, 2026-12-22). Derived from tools/gen_mono.py of cps1-trx64u-dev (same template, same recipe edits).
    python3 -I tools/gen_mono.py <TRX tree root> --tpl <folder with cores/snes/mono and cores/neogeo/mono/stubs of v0.3.7> [--order N]      (scripts/s9.sh makes the folder with git archive)
Idempotent: cores/irem72/mono is rebuilt from the snes copy every time. Every edit must match exactly once, else this stops (the template changed: follow it by hand).
What differs from the template:
  * host/bootrom_pkg.vhd = host/bootrom_core_pkg.vhd of the tree (the CORE boot ROM, T320; git blob 886c4cff07...), NOT the template's fast-start ROM (blob fbd3547c). Checked by git blob hash.
  * host/pins.xdc: CONFIG_MODE SPIx1 + CONFIGRATE 16 (the template has them: verified), host/top.v: no `trng` instance (verified).
  * host/av_rgb.v: the two line buffers in DISTRIBUTED RAM, as the neo / pet copies have them (block RAM costs ~4 RAMB36: the M72's ~52.5 tiles + the host would be at the limit of 75);
    256 lines at 60 Hz fitted into 224 rows (S18; the template crops them to 240).
  * host/overlay.v: the two $readmemh paths.
  * build_mono.tcl: reads cores/irem72/rtl/files.tcl (tools/vendor.py) and layer2_irem72.v, the machine's include directories, sources irem_timing.tcl after synthesis;
    TRX_STUB (the menu overlay stubbed out, 3.5 block RAM tiles) is added, with the stub of cores/neogeo/mono/stubs (the SNES's build has none).
  * core.toml: id irem72, "Irem M72/M84", experimental, delivery cfw, order N (default 93).
  * build.sh: renamed; synth_ooc.tcl: written here."""
import hashlib, os, re, shutil, subprocess, sys

args = sys.argv[1:]
order = 93
if "--order" in args:
    i = args.index("--order"); order = int(args[i + 1]); del args[i:i + 2]
tpl = None
if "--tpl" in args:
    i = args.index("--tpl"); tpl = os.path.abspath(args[i + 1]); del args[i:i + 2]
if len(args) != 1 or not tpl:
    sys.exit(__doc__)
root = os.path.abspath(args[0])
src = os.path.join(tpl, "cores/snes/mono")
stub = os.path.join(tpl, "cores/neogeo/mono/stubs/overlay_stub.v")   # the SNES has no stubs; same overlay ports
dst = os.path.join(root, "cores/irem72/mono")
BOOT_BLOB = "886c4cff075681ba3df1a55db1cf78de51772815"     # host/bootrom_core_pkg.vhd of v0.3.6 to v0.4.0 (= v0.3.0's host ROM, the VC-20's): the core boot ROM
FTST_BLOB = "fbd3547c7e8f76670fa5f4fcff2971b01692b5d9"      # the fast-start ROM the neogeo / snes / pet copies carry

def die(m):
    sys.exit("gen_mono: " + m)

def blob(path):
    d = open(path, "rb").read()
    return hashlib.sha1(b"blob %d\0" % len(d) + d).hexdigest()

def sub1(text, a, b, what, regex=False):
    n = len(re.findall(a, text, re.S)) if regex else text.count(a)
    if n != 1:
        die("%s: expected exactly one match, found %d: %r" % (what, n, a[:70]))
    return re.sub(a, lambda m: b, text, flags=re.S) if regex else text.replace(a, b)

if not os.path.isdir(src):
    die("%s missing" % src)
if os.path.isdir(dst):
    shutil.rmtree(dst)
shutil.copytree(src, dst)
if not os.path.isfile(stub):
    die("%s missing" % stub)
os.makedirs(os.path.join(dst, "stubs"), exist_ok=True)
shutil.copyfile(stub, os.path.join(dst, "stubs", "overlay_stub.v"))

# ---------------------------------------------------------------- the host copy
hd = os.path.join(dst, "host")
core_rom = os.path.join(root, "host/bootrom_core_pkg.vhd")
if not os.path.isfile(core_rom):
    die("%s missing (the core boot ROM of the host release)" % core_rom)
if blob(core_rom) != BOOT_BLOB:
    die("host/bootrom_core_pkg.vhd is git blob %s, expected %s (v0.3.7): another host release? follow the recipe by hand" % (blob(core_rom)[:10], BOOT_BLOB[:10]))
if blob(os.path.join(hd, "bootrom_pkg.vhd")) != FTST_BLOB:
    print("gen_mono: note: the snes copy's bootrom_pkg.vhd is not the fast-start ROM %s any more (it is %s): replaced all the same" % (FTST_BLOB[:8], blob(os.path.join(hd, "bootrom_pkg.vhd"))[:8]))
shutil.copyfile(core_rom, os.path.join(hd, "bootrom_pkg.vhd"))
if blob(os.path.join(hd, "bootrom_pkg.vhd")) != BOOT_BLOB:
    die("bootrom_pkg.vhd copy differs")
pins = open(os.path.join(hd, "pins.xdc")).read()
for need in ("set_property CONFIG_MODE SPIx1 [current_design]", "set_property BITSTREAM.CONFIG.CONFIGRATE 16 [current_design]"):
    if pins.count(need) != 1:
        die("host/pins.xdc: %r is not there exactly once (the recipe: SPIx1 + CONFIGRATE 16)" % need)
top = open(os.path.join(hd, "top.v")).read()
if re.search(r"\btrng\b", top):
    die("host/top.v instantiates trng: replace it by `assign trng_rdata = 8'h00;` (recipe, v0.3.5 edit 3)")
if not re.search(r"\.av_v60\(av_v60\)", top):
    die("host/top.v does not connect layer 2's av_v60: this is not the large-core scan-out copy")
ov = os.path.join(hd, "overlay.v")                     # the overlay's two $readmemh paths point into this folder (mem/): the copy's own path
t = open(ov).read()
if t.count("../cores/snes/mono/host/mem/") != 2:
    die("host/overlay.v: expected the two $readmemh paths into cores/snes/mono/host/mem/, found %d" % t.count("../cores/neogeo/mono/host/mem/"))
open(ov, "w").write(t.replace("../cores/snes/mono/host/mem/", "../cores/irem72/mono/host/mem/"))
if "av_rgb #(.PORT(1)) avr (" not in open(os.path.join(hd, "hdmi_out.v")).read():
    die("host/hdmi_out.v: av_rgb #(.PORT(1)) not found (the A/V port's scan-out of the frame buffer)")
p = os.path.join(hd, "av_rgb.v")
t = open(p).read()
m = re.search(r"parameter AW\s*=\s*(\d+)", t)
if not m or (1 << int(m.group(1))) < 48:
    die("host/av_rgb.v: AW does not hold the M72's 48 words a line (384 pixels, 8 per 128 bit word)")
for name in ("lba", "lbb"):
    t = sub1(t, '(* ram_style = "block" *) reg [127:0] %s ' % name, '(* ram_style = "distributed" *) reg [127:0] %s ' % name, "host/av_rgb.v " + name)
# The A/V port at 60 Hz (S18): the M72's 256 lines fitted into the 224 rows a TV shows (8 lines into 7 rows). The template fits only sources taller than 1.25 x the window (300 lines); 256 went out 1:1,
# cropped to 240. Row r (0..6) of a group is (7 - r)/8 of line r + (r + 1)/8 of line r + 1: every line counts 7/8 of a row in all. The two lines come through the pair the template has for its menus (a_rq_two);
# weight 3 = 4/8 + 4/8 = the template's average, so every other picture is what it was. Only c_h == 256 at 60 Hz. Bench: sim/glue/run_avfit.sh.
for a, b, what in (
    ("    reg        f_en = 1'b0, f_two = 1'b0;\n",
     "    reg        f_en = 1'b0, f_two = 1'b0;\n"
     "    reg        f_87 = 1'b0;                              // irem72: 256 lines into 224 rows at 60 Hz, 8 lines into 7 rows\n", "f_87"),
    ("    reg  [10:0] f_h = 11'd0;",
     "    wire        f87_n = s60 && c_h == 11'd256;\n"
     "    reg  [10:0] f_h = 11'd0;", "f87_n"),
    ("        f_two  <= two_n;\n", "        f_two  <= two_n || f87_n;\n        f_87   <= f87_n;\n", "f_two"),
    ("f_rows <= fit_n ? FIT", "f_rows <= (fit_n || f87_n) ? FIT", "f_rows"),
    ("f_top  <= fit_n ? (ACT - FIT) >> 1", "f_top  <= (fit_n || f87_n) ? (ACT - FIT) >> 1", "f_top"),
    ("f_src0 <= (crop && !two_n) ?", "f_src0 <= (crop && !two_n && !f87_n) ?", "f_src0"),
    ("    wire        k3   = f_two && (vt >= {3'b000, f_rows});\n",
     "    wire        k3   = f_two && (vt >= {3'b000, f_rows});\n"
     "    // irem72: the row's place in its group of 7 = the weight of its second line less one; a step of one line, two after the seventh row\n"
     "    reg  [2:0]  r7 = 3'd0, wt0 = 3'd3, wt1 = 3'd3;       // wt0 / wt1: the weight of the lines in pair 0 / 1\n"
     "    wire        two_s = f_two && !f_87;\n"
     "    wire        one_m = f_87 ? r7 == 3'd6 : k3;\n", "k3"),
    ("begin la <= f_show; kk <= f_src0; vacc <= 12'd0; end", "begin la <= f_show; kk <= f_src0; vacc <= 12'd0; r7 <= 3'd0; end", "frame start"),
    ("            la <= la + (f_two ? {6'd0, f_stride[15:4], 1'b0} : st16) + (k3 ? st16 : 23'd0);\n",
     "            la <= la + (two_s ? {6'd0, f_stride[15:4], 1'b0} : st16) + (one_m ? st16 : 23'd0);\n"
     "            if (ln[0]) wt1 <= f_87 ? r7 : 3'd3; else wt0 <= f_87 ? r7 : 3'd3;\n"
     "            r7 <= (r7 == 3'd6) ? 3'd0 : r7 + 3'd1;\n", "line step"),
    ("    reg [9:0]  pidx = 10'd0;\n", "    reg [9:0]  pidx = 10'd0;\n    reg [2:0]  wt = 3'd3;                                // the shown row's weight\n", "wt"),
    ("row_pair <= lv[0]; pidx <= 10'd0;", "row_pair <= lv[0]; wt <= lv[0] ? wt1 : wt0; pidx <= 10'd0;", "row start"),
    ("    reg [8:0] sr = 9'd0, sg = 9'd0, sb = 9'd0;\n",
     "    // (7 - w) a + (w + 1) b, eighths; w = 3: the average of the two\n"
     "    function [10:0] mix(input [7:0] a, input [7:0] b, input [2:0] w);\n"
     "        mix = {3'd0, b} + {3'd0, w[0] ? b : a} + {2'd0, w[1] ? b : a, 1'b0} + {1'b0, w[2] ? b : a, 2'd0};\n"
     "    endfunction\n"
     "    reg [10:0] sr = 11'd0, sg = 11'd0, sb = 11'd0;\n", "sums"),
    ("        sr <= {1'b0, wa8[23:16]} + {1'b0, wb8[23:16]};\n", "        sr <= mix(wa8[23:16], wb8[23:16], wt);\n", "sr"),
    ("        sg <= {1'b0, wa8[15:8]}  + {1'b0, wb8[15:8]};\n", "        sg <= mix(wa8[15:8], wb8[15:8], wt);\n", "sg"),
    ("        sb <= {1'b0, wa8[7:0]}   + {1'b0, wb8[7:0]};\n", "        sb <= mix(wa8[7:0], wb8[7:0], wt);\n", "sb"),
):
    t = sub1(t, a, b, "host/av_rgb.v " + what)
if t.count("{sr[8:1], sg[8:1], sb[8:1]}") != 2:
    die("host/av_rgb.v: the two uses of the sums not found")
t = t.replace("{sr[8:1], sg[8:1], sb[8:1]}", "{sr[10:3], sg[10:3], sb[10:3]}")
open(p, "w").write(t)
f = os.path.join(hd, "FROM")
t = open(f).read()
note = ("\nIrem M72/M84 core (S9, S14 2026-12-22): this directory is the SNES's copy (cores/snes/mono/host of MultiCore v0.3.7; hdmi_out frame-buffer scan-out + av_v60) made by tools/gen_mono.py of the\n"
      "irem72-trx64u-dev work repo (up to S13 it was the Neo Geo's, whose A/V port does not work). Differences: overlay.v's two $readmemh paths name cores/irem72/mono/host/mem; bootrom_pkg.vhd is\n"
      "host/bootrom_core_pkg.vhd of v0.3.7 (git blob 886c4cff07; the template carries the fast-start ROM, blob fbd3547c: the host's FTST wait hangs Core program = Flash,\n"
      "notes/large-core-60hz-menu-recipe.md); av_rgb.v's two line buffers are (* ram_style = \"distributed\" *), as in the neo / pet copies (block RAM budget of the M72); av_rgb.v fits a 256 line\n"
      "picture into 224 rows at 60 Hz (8 lines into 7 rows, weighted; every other picture unchanged).\n"
      "pins.xdc keeps CONFIG_MODE SPIx1 + CONFIGRATE 16, top.v has no trng (both verified). Nothing else differs from the SNES's copy.\n")
t = sub1(t, "\nFiles:\n", note + "\nFiles:\n", "host/FROM")      # before the file list: everything after "Files:" is the list (tools/check_large_copies.py)
open(f, "w").write(t)

# ---------------------------------------------------------------- build_mono.tcl
p = os.path.join(dst, "build_mono.tcl")
s = open(p).read()
s = sub1(s, r"\A(?:#[^\n]*\n)+(?=set part)",
         "# Irem M72/M84 (Arcade-IremM72_MiSTer) as a LARGE core - one full bitstream of the XC7A50T, no partition. GENERATED by tools/gen_mono.py of irem72-trx64u-dev from\n"
         "# @TPL@/mono/build_mono.tcl of MultiCore v0.3.7 (the generic flat build): the host top (mono/host/top.v, unchanged copy) and layer2_irem72 (as the module \"layer2\" top.v instantiates) in ONE design.\n"
         "# Pins and timing constraints are the host's own (mono/host/*.xdc); the core's own are cores/irem72/irem_timing.tcl, applied after synthesis (the machine's 32 / 96 MHz clocks are the core's own\n"
         "# PLLE2; the crossings to ui_clk are bounded). Nothing under host/ is edited: Vivado's working directory is host/ and this script is read from cores/irem72/mono/.\n"
         "#\n"
         "# Environment (all optional):\n"
         "#   TRX_BUILD     output directory under host/ (default build_mono)\n"
         "#   TRX_STOP      synth | place | route (default route = also writes the bitstream)\n"
         "#   TRX_FEATURES  host blocks: a list of uci, jtag, streams (default \"jtag\")\n"
         "#   TRX_DEFS      extra Verilog defines for the whole design, space separated\n"
         "#   TRX_STUB      host modules replaced by a port-compatible stub (cores/irem72/mono/stubs): overlay\n",
         "header", regex=True)
s = sub1(s, "set snes   ../cores/snes\n", "set irem    ../cores/irem72\n", "set snes")
# TRX_STUB (not in the SNES's script): the host's file list into a variable, a named file replaced by its stub
m = re.findall(r"read_verilog \[list \$hd/top\.v .*?\$hd/dfx_decouple\.v\]\n", s, re.S)
if len(m) != 1:
    die("build_mono.tcl: the host's read_verilog list not found exactly once")
if "$hd/trx_tone.v" not in m[0]:
    die("build_mono.tcl: the host list has no trx_tone.v")
s = s.replace(m[0], "set host_v " + m[0][len("read_verilog "):] +
              "# a variant may leave a host block out: its file is replaced by a stub with the same ports\n"
              "if {[info exists ::env(TRX_STUB)]} {\n"
              "  foreach m $::env(TRX_STUB) {\n"
              "    set k [lsearch -exact $host_v $hd/$m.v]\n"
              "    if {$k < 0} { error \"TRX_STUB: no host file $m.v\" }\n"
              "    set host_v [lreplace $host_v $k $k $irem/mono/stubs/${m}_stub.v]\n"
              "    puts \"=== IREM72 mono: host block $m stubbed\"\n"
              "  }\n"
              "}\n"
              "read_verilog $host_v\n")
# layer 2: the machine's list, the glue, layer2_irem72 as "layer2"
s = sub1(s, r"# layer 2: the machine as tools/snes_gen\.py makes it.*?read_verilog \[concat \[list \$snes/gen/snes\.v\][^\n]*\n",
         "# layer 2: the M72 board (cores/irem72/rtl/files.tcl, written by tools/vendor.py: the prepared upstream files, our stubs, the former VHDL V30 as VHDL-2008, in the order that was synthesised out of\n"
         "# context), our glue (trx/), layer2_irem72.v becomes the module \"layer2\" that top.v instantiates (top.v passes no parameters; REU_BASE keeps its default)\n"
         "source $irem/rtl/files.tcl\n"
         "irem_read\n"
         "set fh [open $irem/layer2_irem72.v]; set txt [read $fh]; close $fh\n"
         "set n [regsub {module layer2_irem72 } $txt {module layer2 } txt]\n"
         "if {$n != 1} { error \"layer2_irem72.v: 'module layer2_irem72 ' not found exactly once\" }\n"
         "set fh [open $bdir/layer2_mono.v w]; puts -nonewline $fh $txt; close $fh\n"
         "read_verilog -sv [concat $irem_trx [list $bdir/layer2_mono.v]]\n"
         "lappend synth_defs -verilog_define SYNTHESIS\n", "layer 2 block", regex=True)
s = sub1(s, "set incs [list $core $hd]", "set incs [list $core $hd {*}$irem_inc]", "include dirs")
s = sub1(s, "source $snes/core_timing.tcl\n", "source $irem/irem_timing.tcl\n", "timing")
s = sub1(s, "# the machine's multicycle paths (cells exist after synthesis): patterns begin with * and match .../snes/m/*\n",
         "# the core's clock group and the crossings to ui_clk (the cells exist after synthesis; plain Tcl lines: the XDC parser drops control commands)\n", "timing comment")
# the rest of the names
s = s.replace("$snes/", "$irem/").replace("snes_mono.bit", "irem72_mono.bit").replace("cores/snes", "cores/irem72")
s = s.replace("=== T142 mono", "=== IREM72 mono").replace("@TPL@", "cores/snes")   # the header names the template by its path
left = re.findall(r"[^\n]*(?:snes|Super Nintendo|T142)[^\n]*", s.replace("cores/snes/mono/build_mono.tcl of MultiCore", ""))
if left:
    die("build_mono.tcl: names of the template are left: %r" % left[:3])
open(p, "w").write(s)

# ---------------------------------------------------------------- build.sh
p = os.path.join(dst, "build.sh")
s = open(p).read()
s = sub1(s, "CORE=snes\n", "CORE=irem72\n", "CORE")
s = s.replace("Build the Super Nintendo as a LARGE core (T142)", "Build the Irem M72/M84 as a LARGE core (S9)").replace("the generic application (coreapp.bin of tools/build_coreapp.sh)", "the M72's own app (cores/irem72/app)")
s = s.replace("snes", "irem72").replace("Super Nintendo", "Irem M72").replace("<coreapp.bin>", "<irem72.app>")
if re.search(r"snes|Super Nintendo|T142", s):
    die("build.sh: names of the template are left")
open(p, "w").write(s)
os.chmod(p, 0o755)

# ---------------------------------------------------------------- synth_ooc.tcl (rewritten: the file list is this core's)
open(os.path.join(dst, "synth_ooc.tcl"), "w").write(
"""# Irem M72/M84: a quick measurement of the machine + glue alone: synthesis out of context (no host, no pins), then the utilisation by module. Not a build step of the pipeline.
#   cd host && vivado -mode batch -source ../cores/irem72/mono/synth_ooc.tcl     (env TRX_TOP: module to synthesise, default irem_core; TRX_BUILD: output directory)
set part xc7a50tfgg484-1
set bdir synth_ooc_irem72
if {[info exists ::env(TRX_BUILD)] && $::env(TRX_BUILD) ne ""} { set bdir $::env(TRX_BUILD) }
set top irem_core
if {[info exists ::env(TRX_TOP)] && $::env(TRX_TOP) ne ""} { set top $::env(TRX_TOP) }
file mkdir $bdir
create_project -in_memory -part $part
set_property target_language Verilog [current_project]
source ../cores/irem72/rtl/files.tcl
irem_read
read_verilog -sv $irem_trx
synth_design -top $top -part $part -mode out_of_context -include_dirs $irem_inc -verilog_define SYNTHESIS
report_utilization -file $bdir/utilization_synth.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $bdir/utilization_hier_synth.rpt
puts "=== IREM72 ooc: reports written"
""")

# ---------------------------------------------------------------- the small files that name the template
for name in ("avid_pins.xdc", os.path.join("stubs", "overlay_stub.v")):
    p = os.path.join(dst, name)
    s = open(p).read()
    s = s.replace("cores/snes", "cores/irem72").replace("cores/neogeo", "cores/irem72").replace("the Neo Geo's flat build", "the M72's flat build").replace("the SNES's flat build", "the M72's flat build")
    open(p, "w").write(s)

# ---------------------------------------------------------------- core.toml
open(os.path.join(dst, "core.toml"), "w").write(
"""# The Irem M72/M84 core (S9 of irem72-trx64u-dev): Arcade-IremM72_MiSTer (wickerwaka / Martin Donlon; licences in cores/irem72/rtl/NOTICE) behind the host's layer-2 socket.
# A LARGE core: host and core flat in ONE bitstream (cores/irem72/mono/build_mono.tcl), started by the host as a .cfw (T115). GENERATED by tools/gen_mono.py (core.toml too: edit the generator).
# This file is the only descriptor, there is no DFX lane; the pipeline finds the core by cores/irem72/mono/core.toml, lane large-irem72.
id           = "irem72"
name         = "Irem M72/M84"
short        = "M72"
version      = "0.4.0"
app          = "blueprint"     # the generic core application, as the Neo Geo's; the M72's record is irem72_desc, its own app cores/irem72/app (S10)
delivery     = "cfw"
order        = %d              # free: the cores of v0.3.7 used 2..20, OldMan2525's cores coleco 22, defender 24, cpm 25, x16 26, atarist 90, macse 91, cps1 92
parts        = ["t50", "t100"]                    # the XC7A50T (C64 Ultimate) and the XC7A100T: one descriptor, a bitstream each
experimental = true            # first release: R-Type II tested on a C64U, other games not
sources      = ["cores/irem72", ":(exclude)cores/irem72/sim", "cores/common"]
# The host's menu overlay (3.5 block RAM tiles) is stubbed out, as the Neo Geo's: the generic core application draws on the pixel layer.
mono_env     = ["TRX_FEATURES=jtag", "TRX_STUB=overlay", "TRX_DEFS=NO_NET NO_C64VIDEO"]
# The files the user supplies, names only (never in the repository, a release or a .cfw): the games are the user's own MiSTer-style ROM images (one .rom per game, from the MRA with the mra tool).
roms         = []
""" % order)

# ---------------------------------------------------------------- the leftovers
bad = []
for dp, dn, fn in os.walk(dst):
    if os.path.relpath(dp, dst).startswith("host"):
        continue                                           # the host copy keeps its own history ("neogeo" appears in its comments)
    for n in fn:
        if n == "core.toml":
            continue                                       # its comments name the Neo Geo's core.toml and orders on purpose
        t = open(os.path.join(dp, n), errors="replace").read().replace("cores/snes/mono/build_mono.tcl of MultiCore", "")
        if re.search(r"neogeo|Neo Geo|neo_|snes|Super Nintendo", t):
            bad.append(os.path.relpath(os.path.join(dp, n), dst))
if bad:
    die("names of the template are left in: %s" % ", ".join(sorted(bad)))
print("gen_mono: %s written: host copy of cores/snes (boot ROM blob %s, SPIx1 + CONFIGRATE 16, no trng, av_v60 connected, av_rgb line buffers distributed), build_mono.tcl, build.sh, synth_ooc.tcl, core.toml (order %d)" % (dst, BOOT_BLOB[:10], order))
