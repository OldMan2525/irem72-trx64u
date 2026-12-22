# S9 / S14: timing of the Irem M72/M84 core. A Tcl script, NOT an XDC file: sourced by mono/build_mono.tcl AFTER synth_design (plain lines: the XDC parser drops control commands).
# The machine runs on its own PLL (irem_clk: pll_irem, clk32 = CLKOUT0, clk96 = CLKOUT1, one 960 MHz VCO). clk32 and clk96 are synchronous to each other (m72 and irem_mem cross them on aligned edges:
# timed as related clocks, one group). The pair is asynchronous to every host clock EXCEPT ui_clk (the DDR2 side of irem_mem and irem_pixw): those crossings carry data next to a synchronised
# pointer or toggle, so their data paths must be bounded. A set_clock_groups would win over set_max_delay (UG903), so ui_clk is in neither group (docs/S14-cdc.md). The host's own pins.xdc
# keeps ui_clk asynchronous to the other host clocks. ui_clk is the output of the host DDR2 PLL (host/ddr2_lean.v). The form of cps1-trx64u-dev rtl/cps_timing.tcl + cps_mem_timing.tcl (S14).
# No multicycle paths: upstream's SDC exception is for the V30 ucore, which is not in this build (the former VHDL V30 is). If clk32 fails timing inside the CPU, look there first.
set irem_c32 [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *pll_irem/CLKOUT0}]]
set irem_c96 [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *pll_irem/CLKOUT1}]]
set irem_ui  [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *u_lean/pll/CLKOUT1}]]
set irem_rest [get_property NAME [get_clocks]]
set irem_rest [lsearch -all -inline -not -exact $irem_rest [get_property NAME $irem_c32]]
set irem_rest [lsearch -all -inline -not -exact $irem_rest [get_property NAME $irem_c96]]
set irem_rest [lsearch -all -inline -not -exact $irem_rest [get_property NAME $irem_ui]]
puts "=== S14 timing: clk32 $irem_c32 and clk96 $irem_c96 are one group, asynchronous to [llength $irem_rest] host clocks; ui_clk = $irem_ui stays timed"
set_clock_groups -asynchronous -group [concat $irem_c32 $irem_c96] -group [get_clocks $irem_rest]
# every path between the machine's clocks and ui_clk: the request queues c_rqd / e_rqd and pointers, the answer rings c_rs / e_rs and pointers, irem_pixw's toggles and line registers.
# -datapath_only: no skew / uncertainty of the two unrelated PLLs, the bound is the period of the faster clock. No false path on them (the gray bits must arrive within one period of each other).
set_max_delay -datapath_only -from $irem_c32 -to $irem_ui 13.333
set_max_delay -datapath_only -from $irem_ui -to $irem_c32 13.333
set_max_delay -datapath_only -from $irem_c96 -to $irem_ui 10.416
set_max_delay -datapath_only -from $irem_ui -to $irem_c96 10.416
puts "=== S14 timing: clk32 / clk96 <-> ui_clk bounded by set_max_delay -datapath_only (13.333 / 10.416 ns)"
