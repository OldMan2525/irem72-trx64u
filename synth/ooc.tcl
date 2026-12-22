# irem72 S0: out-of-context synthesis of the M72/M84 board (module m72 behind synth/stubs/m72_ooc_top.sv) for the XC7A50T.
# Run inside the vivado-env:2024.1 container (scripts/s0.sh does it): vivado -mode batch -source /h/irem72-plan/synth/ooc.tcl -tclargs <variant>
#   variant: base (upstream values) | trim (BRAM trims of docs/S0-analysis.md section i) | fit (S2: trim + former VHDL V30 + HAS_MCU=0 + one-pole filters, docs/S2-fit.md)
# Inputs: /h/irem72-work/src-<variant> (synth/prep_src.py output), this repo at /h/irem72-plan. Output: /h/irem72-work/out-<variant>/ (reports, never committed).
set variant [lindex $argv 0]
if {$variant eq ""} { set variant base }
set plan /h/irem72-plan
set src  /h/irem72-work/src-$variant
set out  /h/irem72-work/out-$variant
file mkdir $out
cd $src                      ;# HEXDIR "rtl/v30/" (the V30 microcode .hex files) is relative to the cwd

set_part xc7a50tfgg484-1
set fh [open $src/files.lst r]            ;# resolved by synth/prep_src.py
while {[gets $fh line] >= 0} {
    set line [string trim $line]
    if {$line eq "" || [string index $line 0] eq "#"} { continue }
    lassign [split [regsub -all {\s+} $line " "] " "] kind path
    switch $kind {
        sv   { read_verilog -sv $src/$path }
        v    { read_verilog $src/$path }
        vhdl { read_vhdl -vhdl2008 -library work $src/$path }
        stub { read_verilog -sv $plan/$path }
        default { puts "FATAL: files.f: unknown kind $kind"; exit 1 }
    }
}
close $fh

set t0 [clock seconds]
synth_design -mode out_of_context -part xc7a50tfgg484-1 -top m72_ooc_top -flatten_hierarchy rebuilt \
    -include_dirs [list $src/rtl $src/rtl/v30 $src/rtl/nu8051] -verilog_define SYNTHESIS
puts "S0 synth: wall [expr {[clock seconds]-$t0}] s"

report_utilization -file $out/util.rpt
report_utilization -hierarchical -hierarchical_depth 3 -file $out/util_hier.rpt
report_ram_utilization -file $out/ram.rpt
catch {report_timing_summary -no_header -file $out/timing_synth.rpt}
write_checkpoint -force $out/m72_ooc.dcp

# the totals line, parsed from the flat report
set f [open $out/util.rpt r]; set txt [read $f]; close $f
proc pick {txt re} { if {[regexp $re $txt -> v]} { return $v } else { return "?" } }
set lut   [pick $txt {\|\s*Slice LUTs\*?\s*\|\s*(\d+)}]
set ff    [pick $txt {\|\s*Slice Registers\s*\|\s*(\d+)}]
set r36   [pick $txt {\|\s*RAMB36/FIFO\*?\s*\|\s*(\d+)}]
set r18   [pick $txt {\|\s*RAMB18\s*\|\s*(\d+)}]
set dsp   [pick $txt {\|\s*DSPs\s*\|\s*(\d+)}]
puts "S0 synth: LUT $lut FF $ff RAMB36 $r36 RAMB18 $r18 DSP $dsp  (variant $variant)"
puts "---- hierarchical utilisation (depth 3), top lines ----"
set f [open $out/util_hier.rpt r]; set n 0
while {[gets $f l] >= 0 && $n < 70} { if {[string match "|*" $l]} { puts $l; incr n } }
close $f
exit 0
