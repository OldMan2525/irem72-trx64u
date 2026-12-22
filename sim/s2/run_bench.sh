#!/usr/bin/env bash
# irem72 S2 bench (workspace or VM): ghdl converts the former VHDL V30 to Verilog, Verilator runs both CPU wrappers on the same program, traces are compared.
#   bash sim/s2/run_bench.sh <upstream checkout> [workdir]      needs: ghdl (mcode ok), verilator >= 5.020, nasm (only to rebuild prog.hex), python3
set -euo pipefail
UP=$(readlink -f "${1:?upstream checkout}"); HERE=$(cd "$(dirname "$0")/../.." && pwd); W=${2:-/tmp/irem72_s2_bench}
OLD=06fcfaf1d0358cb380d492e6610ee65320263e8d
rm -rf "$W"; mkdir -p "$W/vhdl"
git -C "$UP" cat-file -e $OLD 2>/dev/null || git -C "$UP" fetch -q --depth 1 origin $OLD
for f in registerpackage export bus_savestates reg_savestates divider cpu; do git -C "$UP" show $OLD:rtl/v30/$f.vhd > "$W/vhdl/$f.vhd"; done
(cd "$W/vhdl" && ghdl -a --std=08 registerpackage.vhd export.vhd bus_savestates.vhd reg_savestates.vhd divider.vhd cpu.vhd && ghdl --synth --std=08 --out=verilog cpu > "$W/cpu_ghdl.v")
# ghdl 4.1 --out=verilog turns VHDL shift_right(signed,n) into `$signed(x) >> n` (a LOGICAL shift in Verilog): SAR would be wrong. Patch exactly those two (8 and 16 bit SAR).
n=$(grep -c '\$signed(n[0-9]*_o) >> ' "$W/cpu_ghdl.v" || true); [ "$n" = 2 ] || { echo "FATAL: expected 2 signed shifts in the ghdl output, found $n"; exit 1; }
sed -i 's/\$signed(\(n[0-9]*_o\)) >> /$signed(\1) >>> /' "$W/cpu_ghdl.v"
echo "ghdl: cpu.vhd -> $(wc -l < "$W/cpu_ghdl.v") lines of Verilog"
cp "$HERE/sim/s2/prog.hex" "$W/"
cd "$W"
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-MULTIDRIVEN -Wno-TIMESCALEMOD -Wno-BLKANDNBLK -Wno-INITIALDLY -Wno-UNOPTFLAT \
  -UVERILATOR -DSYNTHESIS --top-module tb --Mdir obj -o simtb \
  +incdir+$UP/rtl/v30 \
  $HERE/synth/stubs/ssbus_stub.sv \
  $UP/rtl/v30/v30u_ss_pkg.sv $UP/rtl/v30/v30u_ucrom.sv $UP/rtl/v30/v30u_biu.sv $UP/rtl/v30/v30u_eu.sv $UP/rtl/v30/v30_core.sv $UP/rtl/v30/v30_bus.sv \
  "$W/cpu_ghdl.v" ${ADAPTER:-$HERE/rtl/v30_vhdl_bus.sv} $HERE/sim/s2/tb_s2.sv > build.log 2>&1 || { tail -30 build.log; exit 1; }
# the ucore reads its microcode from HEXDIR (relative to cwd by default)
mkdir -p rtl/v30 && cp "$UP/rtl/v30/ucrom.hex" "$UP/rtl/v30/ucdecode.hex" rtl/v30/
./obj/simtb | tail -5 || true
python3 -I "$HERE/sim/s2/compare.py" trace_new.txt trace_old.txt
