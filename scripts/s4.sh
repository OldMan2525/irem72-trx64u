#!/usr/bin/env bash
# S4-S8 glue: iverilog benches (sim/glue/tb_*.v) and verilator lint (-Wall) of the glue files (rtl/irem_*.v). Derived from cps1-trx64u-dev scripts/s4.sh.
#   bash scripts/s4.sh bench [name ...]   compile + run the benches (default all), one PASS / FAIL line each, exit 1 on any FAIL. names: clk raster pixw audio audiopath pad regs probe
#   bash scripts/s4.sh lint               verilator --lint-only -Wall on each glue file as its own top
#   bash scripts/s4.sh regs-check         tools/gen_regs.py check (the table, docs/regs.md, app/ files and the constants block of irem_regs.v agree)
#   bash scripts/s4.sh avfit              sim/glue/run_avfit.sh: the A/V port's 60 Hz fit of the generated av_rgb.v (needs TRX, default ~/trx-irem72-0310, after s9.sh install; Verilator 5, ~90 s)
#   bash scripts/s4.sh all                regs-check + lint + bench (not avfit)
# Needs iverilog (on the VM ~/tools/oss-cad-suite/bin/iverilog is preferred) and verilator for lint. No upstream sources are needed; no game data is read.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
G=$HERE/sim/glue
R=$HERE/rtl
IV=iverilog; VVP=vvp
[ -x "$HOME/tools/oss-cad-suite/bin/iverilog" ] && { IV=$HOME/tools/oss-cad-suite/bin/iverilog; VVP=$HOME/tools/oss-cad-suite/bin/vvp; }
command -v "$IV" >/dev/null || { echo "FATAL: iverilog not installed (apt-get install -y iverilog)"; exit 1; }
OUT=${OUT:-${TMPDIR:-/tmp}/irem_glue_sim}
mkdir -p "$OUT"

src_for() {
  case "$1" in
    clk)    echo "tb_clk $G/tb_clk.v $G/unisim_stub.v $R/irem_clk.v";;
    raster) echo "tb_raster $G/tb_raster.v $R/irem_raster.v";;
    pixw)   echo "tb_pixw $G/tb_pixw.v $R/irem_pixw.v";;
    audio)  echo "tb_audio $G/tb_audio.v $R/irem_audio.v";;
    audiopath) echo "tb_audiopath $G/tb_audiopath.v $R/lpf1.sv $R/irem_audio.v";;
    pad)    echo "tb_irem_pad $G/tb_irem_pad.v $R/irem_pad.v";;
    regs)   echo "tb_irem_regs $G/tb_irem_regs.v $R/irem_regs.v $R/irem_ldr.v $R/irem_cfgsync.v";;
    probe)  echo "tb_probe $G/tb_probe.v $R/irem_probe.v";;
    *) echo "FATAL: unknown bench $1" >&2; return 1;;
  esac
}
ALL="clk raster pixw audio audiopath pad regs probe"

run_bench() {
  local n=$1 spec top files t0 rc=0 log
  spec=$(src_for "$n") || exit 1
  top=${spec%% *}; files=${spec#* }
  log=$OUT/$n.log
  t0=$(date +%s)
  if ! $IV -g2012 -o "$OUT/$n.vvp" -s "$top" $files > "$OUT/$n.compile.log" 2>&1; then
    echo "bench $n: FAIL (compile)"; tail -5 "$OUT/$n.compile.log"; return 1
  fi
  $VVP "$OUT/$n.vvp" > "$log" 2>&1 || rc=$?
  if grep -q "^TB_.* PASS" "$log" && ! grep -q "^FAIL" "$log" && [ "$rc" = 0 ]; then
    echo "bench $n: PASS ($(( $(date +%s) - t0 )) s) $(grep '^TB_' "$log" | tail -1)"
  else
    echo "bench $n: FAIL (rc=$rc, log $log)"; grep -E "^FAIL|^TB_" "$log" | head -8; return 1
  fi
}

stage_bench() {
  local names=${*:-$ALL} n bad=0
  for n in $names; do run_bench "$n" || bad=1; done
  [ "$bad" = 0 ] && echo "s4: all benches PASS" || { echo "s4: FAIL"; exit 1; }
}

stage_lint() {
  command -v verilator >/dev/null || { echo "FATAL: verilator not installed"; exit 1; }
  local f top bad=0 n=0
  for f in "$R"/irem_*.v; do
    top=$(basename "$f" .v)
    case "$top" in irem_mem|irem_cache|irem_touch|irem_core) continue;; esac     # the DDR2 bridge: scripts/s3.sh lint; the core top: scripts/s9.sh check
    n=$((n+1))
    verilator --lint-only -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING -Wno-EOFNEWLINE --timescale 1ns/1ps \
         --top-module "$top" "$f" -v "$G/unisim_lint.v" > "$OUT/lint_$top.log" 2>&1 || true
    if grep -qE "^%Error|^%Warning[^:]*: $R/" "$OUT/lint_$top.log"; then
      echo "lint $top: FAIL"; grep -E -A3 "^%Error|^%Warning[^:]*: $R/" "$OUT/lint_$top.log" | head -14; bad=1
    fi
  done
  [ "$bad" = 0 ] && echo "s4: lint clean ($n files)" || { echo "s4: lint FAIL"; exit 1; }
}

case "${1:-}" in
  bench) shift; stage_bench "$@";;
  lint)  stage_lint;;
  regs-check) python3 "$HERE/tools/gen_regs.py" check;;
  all)   python3 "$HERE/tools/gen_regs.py" check; stage_lint; stage_bench;;
  avfit) bash "$G/run_avfit.sh";;
  *) sed -n '2,9p' "$0"; exit 2;;
esac
