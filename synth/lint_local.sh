#!/usr/bin/env bash
# Workspace lint (no Vivado): prepare the source copy (synth/prep_src.py) and elaborate exactly the OOC file list + stubs with Verilator, top m72_ooc_top.
#   bash synth/lint_local.sh <upstream checkout dir> [--trim|--fit]
# Needs: apt-get install -y verilator   (Ubuntu's 5.020 is enough). -UVERILATOR makes the source take the same `ifdef branches as Vivado does
# (Verilator predefines VERILATOR: that would pick upstream's sim RAM models and the sim-only debug code in m72.v); -DSYNTHESIS as Vivado does.
# --fit: the former VHDL V30 is converted with `ghdl --synth --out=verilog` (Verilator cannot read VHDL; needs ghdl, apt-get install ghdl) into $W/cpu_ghdl.v
#   (its two signed shifts are patched to >>> as in sim/s2/run_bench.sh; for lint it makes no difference).
# -Wno-BLKANDNBLK: sprite.sv's block-local `reg x = 0;` inside always_ff (a hard error in Verilator <= 5.020; upstream's sim Makefile passes the same flag).
set -euo pipefail
UP=$(readlink -f "${1:?upstream checkout dir}"); TRIM=${2:-}
HERE=$(cd "$(dirname "$0")/.." && pwd)
W=${LINT_DIR:-/tmp/irem72_lint_src}
python3 "$HERE/synth/prep_src.py" "$UP" "$W" $TRIM
FILES=(); VH=()
while read -r kind path; do
  case "$kind" in ''|\#*) continue;; esac
  case "$kind" in stub) FILES+=("$HERE/$path");; vhdl) VH+=("$W/$path");; *) FILES+=("$W/$path");; esac
done < "$W/files.lst"
if [ ${#VH[@]} -gt 0 ]; then
  command -v ghdl >/dev/null || { echo "FATAL: ghdl missing (apt-get install -y ghdl) for the VHDL CPU of --fit"; exit 1; }
  (cd "$W" && ghdl -a --std=08 "${VH[@]/#$W\//}" && ghdl --synth --std=08 --out=verilog cpu > cpu_ghdl.v)
  sed -i 's/\$signed(\(n[0-9]*_o\)) >> /$signed(\1) >>> /' "$W/cpu_ghdl.v"
  FILES+=("$W/cpu_ghdl.v")
fi
verilator --lint-only --sv -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-TIMESCALEMOD -Wno-WIDTH -Wno-BLKANDNBLK \
  -UVERILATOR -DSYNTHESIS --top-module m72_ooc_top \
  +incdir+$W/rtl/v30 +incdir+$W/rtl/nu8051 +incdir+$W/rtl \
  "${FILES[@]}"
echo "LINT OK (verilator $(verilator --version | cut -d' ' -f2), top m72_ooc_top, ${#FILES[@]} files${TRIM:+, $TRIM})"
