#!/usr/bin/env bash
# S3: DDR2 memory bridge (rtl/irem_mem.v + irem_cache.v + irem_touch.v): lint, bench matrix, resource estimate, Vivado OOC.
# Derived from cps1-trx64u-dev scripts/s3.sh.
#   bash scripts/s3.sh prep      prepare the --ddr upstream tree ($HOME/irem72-work/src-ddr): the bench takes m72_pkg, board_b_d_sdram and the real board_b_d_layer from it
#   bash scripts/s3.sh lint      verilator --lint-only -Wall of the bridge
#   bash scripts/s3.sh quick     one configuration (2 frames) as a smoke test
#   bash scripts/s3.sh bench     the run matrix of docs/S3-mem.md, table to s3_out/bench.txt, then the verdict
#   bash scripts/s3.sh res       yosys synth_xilinx estimate of irem_mem
#   bash scripts/s3.sh ooc       (VM) Vivado OOC of irem_mem and the glue modules (synth/ooc_mem.tcl, docker)
#   bash scripts/s3.sh la        prep --ddr tree ($HOME/irem72-work/src-ddr), lint it (verilator + slang when present), RTL bench of the layer look-ahead hint (NL 0/1 x M84 0/1) + negative control
#   bash scripts/s3.sh cdc       S14: sim/mem/tb_irem_cpu.v: CPU ROM words checked (reset vector, far jump), all channels busy, stored data late at the other clock; old crossing must fail, new must pass
#   bash scripts/s3.sh first     S15b: sim/mem/tb_irem_first.v: the board's four reads with the board's ROM bytes; also with a broken data RAM (set bits ignored)
#   bash scripts/s3.sh all       prep, lint, bench, res, la, cdc, first
# Needs verilator >= 5.0, yosys for `res`, the TRX tree for the DDR2 model (TRX=~/trx-irem72) and the upstream checkout (UP=~/Arcade-IremM72_MiSTer).
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
TRX=${TRX:-$HOME/trx-irem72}
UP=${UP:-$HOME/Arcade-IremM72_MiSTer}
DDRSRC=${DDRSRC:-$HOME/irem72-work/src-ddr}
OUT=$HERE/s3_out
CAD=$HOME/tools/oss-cad-suite
[ -d "$CAD/bin" ] && export PATH="$CAD/bin:$PATH"
DDR=$TRX/cores/neogeo/sim/neo_ddr2.v
RTL="$HERE/rtl/irem_mem.v $HERE/rtl/irem_cache.v $HERE/rtl/irem_touch.v $HERE/rtl/irem_rows.v"
TB=$HERE/sim/mem/tb_irem_mem.v
mkdir -p "$OUT"

prep() {
  [ -d "$UP" ] || { echo "FATAL: upstream $UP missing"; exit 1; }
  python3 "$HERE/synth/prep_src.py" "$UP" "$DDRSRC" --ddr >"$OUT/prep.log" 2>&1 || { tail "$OUT/prep.log"; echo "FATAL: prep_src"; exit 1; }
  echo "S3 prep: OK ($DDRSRC)"
}

lint() {
  command -v verilator >/dev/null || { echo "FATAL: verilator not installed"; exit 1; }
  verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM $RTL
  echo "S3 lint: OK"
}

# build <name> [verilator -G options]
build() {
  local n=$1; shift
  local S=$DDRSRC/rtl
  [ -f "$DDR" ] || { echo "FATAL: $DDR missing (set TRX=<MultiCore tree>)"; exit 1; }
  [ -f "$S/board_b_d_layer.sv" ] || { echo "FATAL: run 'bash scripts/s3.sh prep' first"; exit 1; }
  rm -rf "$OUT/v_$n"
  verilator --binary --timing --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-BLKANDNBLK --top-module tb_irem_mem \
    -Mdir "$OUT/v_$n" -o simv --x-assign fast --x-initial 0 "$@" "$HERE/synth/stubs/ssbus_stub.sv" \
    $S/m72_pkg.sv $S/ram.sv $S/dpramv.sv $S/kna6034201.v $S/board_b_d_layer.sv $S/board_b_d_sdram.sv $TB $RTL $DDR >"$OUT/build_$n.log" 2>&1 || { tail -20 "$OUT/build_$n.log"; echo "FATAL: build $n"; exit 1; }
}

row() {
  local n=$1 label=$2; shift 2
  local out; out=$("$OUT/v_$n/simv" "$@" | grep RESULT)
  echo "== $label"; echo "$out" | sed 's/^RESULT //'
}

quick() { build base; row base "base, DDR2 22+30 ui clocks" +FRAMES=2; }

bench() {
  { build base & build ne32 -GNE_BG=32 & build m84 -GM84=1 & build l60 -GLINE=1878 & build nh -GHINTS=0 & build ne8 -GNE_BG=4 & build rl -GREAL=1 & build rl84 -GREAL=1 -GM84=1 & build rl60 -GREAL=1 -GLINE=1878 & wait; }
  # [PASS]: data errors 0, BG late rows 0 AND BG requests dropped by the board in the visible slots 0, sprites 0 lost slots, samples 0 not-ready.
  # [INFO]: reported only (stress beyond the specification).   [FAIL]: negative control, must break one of these.
  {
    row base "A [PASS] default DDR2 model 22..52 ui clocks"             +FRAMES=4
    row base "B [PASS] ideal memory (FAST)"                              +FRAMES=4 +FAST
    row ne32 "C [PASS] row store of 32 entries"                          +FRAMES=4
    row m84  "D [PASS] M84 (layer B on BG_A region)"                     +FRAMES=4
    row l60  "E [PASS] 60 Hz game timing (LINE 1878)"                    +FRAMES=4
    row base "F [PASS] horizontal parallax (scroll per line)"            +FRAMES=4 +HPAR=1
    row base "G [PASS] tile pool x4 (2048 codes, little reuse)"          +FRAMES=4 +POOL=2048
    row base "H [PASS] sprites 100 per line"                             +FRAMES=4 +OBJN=100
    row rl   "R1 [PASS] REAL board_b_d_layer drives hints and demands"   +FRAMES=4
    row rl84 "R2 [PASS] REAL layers, M84"                                +FRAMES=4
    row rl60 "R3 [PASS] REAL layers, 60 Hz game timing"                  +FRAMES=4
    row rl   "R4 [PASS] REAL layers, both scroll every frame"             +FRAMES=16 +SCROLL=1
    row rl84 "R5 [PASS] REAL layers, M84, both scroll every frame"        +FRAMES=16 +SCROLL=1
    row rl84 "R6 [INFO] REAL layers, M84, plus a mid-line split per layer" +FRAMES=16 +SCROLL=2
    row base "I [INFO] DDR2 60..100 ui clocks (1.5x the specified maximum)" +FRAMES=4 +LATMIN=60 +LATRND=40
    row nh   "J [FAIL] no look-ahead hints (HINTS=0)"                    +FRAMES=4
    row ne8  "K [FAIL] row store of 4 entries (hints recycled before use)" +FRAMES=4
    row base "L [FAIL] DDR2 200..260 ui clocks (5x slower)"              +FRAMES=4 +LATMIN=200 +LATRND=60
    row base "M [FAIL] heavy sprite lines (BIG=1)"                       +FRAMES=4 +BIG=1
    row base "N [FAIL] samples after a seek with a tiny gap"             +FRAMES=4 +SEEKGAP=1
  } | tee "$OUT/bench.txt"
  verdict
}

verdict() {
  python3 - "$OUT/bench.txt" <<'PY'
import re, sys
bad = 0
for sec in open(sys.argv[1]).read().split('== ')[1:]:
    lab = sec.split('\n')[0]
    tag = re.search(r'\[(PASS|FAIL|INFO)\]', lab).group(1)
    m = re.search(r'^bg\s+reads/frame (\d+)\s+late/frame (\d+).*?dropped-visible (\d+)/frame', sec, re.M)
    reads, late, dv = (int(m.group(1)), int(m.group(2)), int(m.group(3))) if m else (1, 10**9, 10**9)
    lost = sum(int(x) for x in re.findall(r'lost slots/frame (\d+)', sec))
    nr = sum(int(x) for x in re.findall(r'not ready at the read (\d+)', sec))
    e = re.search(r'data errors (\d+)\s+frame buffer mismatches (\d+)', sec)
    errs = (int(e.group(1)), int(e.group(2))) if e else (1, 1)
    bgbad = late > 0 or dv > 0
    st = re.search(r'stale \(another row than the one asked for\) (\d+)', sec)
    stale = int(st.group(1)) if st else 0
    anybad = bgbad or lost > 0 or nr > 0 or stale > 0
    ok = ((errs == (0, 0)) or (tag == 'FAIL' and lost > 0)) and ((not anybad) if tag == 'PASS' else anybad if tag == 'FAIL' else True)
    bad += not ok
    print("S3 bench %-5s %-4s bg late %5d dropvis %5d /%6d spr lost %4d smp notready %3d stale %4d errors %d/%d  %s" % ('ok' if ok else 'WRONG', tag, late, dv, reads, lost, nr, stale, errs[0], errs[1], re.sub(r'^\S+ \[\w+\] ', '', lab)[:50]))
print("S3 bench verdict: %s" % ("ALL AS EXPECTED" if not bad else "%d ROW(S) WRONG" % bad))
sys.exit(1 if bad else 0)
PY
}

la() {
  [ -d "$UP" ] || { echo "FATAL: upstream $UP missing"; exit 1; }
  command -v verilator >/dev/null || { echo "FATAL: verilator not installed"; exit 1; }
  LINT_DIR="$DDRSRC" bash "$HERE/synth/lint_local.sh" "$UP" --ddr 2>&1 | tail -2
  python3 -c "import pyslang" 2>/dev/null && { python3 "$HERE/synth/slang_check.py" "$DDRSRC" "$HERE" m72_ooc_top 2>&1 | tail -2; } || echo "S3 la: pyslang not installed, strict check skipped"
  local S=$DDRSRC/rtl bad=0 cfg nl m84 out
  for cfg in "0 0" "1 0" "0 1" "1 1"; do
    set -- $cfg; nl=$1; m84=$2
    rm -rf "$OUT/v_la"
    verilator --binary --timing --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-BLKANDNBLK --top-module tb_layer_la -Mdir "$OUT/v_la" -o simv \
      --x-assign fast --x-initial 0 -GNL=$nl -GM84=$m84 "$HERE/synth/stubs/ssbus_stub.sv" $S/m72_pkg.sv $S/ram.sv $S/dpramv.sv $S/kna6034201.v $S/board_b_d_layer.sv "$HERE/sim/mem/tb_layer_la.sv" >"$OUT/build_la.log" 2>&1 || { tail -20 "$OUT/build_la.log"; echo "FATAL: build la"; exit 1; }
    out=$("$OUT/v_la/simv" | grep -E "^RESULT"); echo "$out" | sed 's/^RESULT //'
    echo "$out" | grep -q "RESULT PASS" || bad=1
  done
  # negative control: a hint that looks one tile too far (LEAD*12 instead of LEAD*8) must be caught
  mkdir -p "$OUT/la_neg"; sed "s/9'(LEAD \* 8)/9'(LEAD * 12)/g" $S/board_b_d_layer.sv > "$OUT/la_neg/board_b_d_layer.sv"
  rm -rf "$OUT/v_lan"
  verilator --binary --timing --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-BLKANDNBLK --top-module tb_layer_la -Mdir "$OUT/v_lan" -o simv \
    --x-assign fast --x-initial 0 "$HERE/synth/stubs/ssbus_stub.sv" $S/m72_pkg.sv $S/ram.sv $S/dpramv.sv $S/kna6034201.v "$OUT/la_neg/board_b_d_layer.sv" "$HERE/sim/mem/tb_layer_la.sv" >"$OUT/build_lan.log" 2>&1 || { tail -20 "$OUT/build_lan.log"; echo "FATAL: build la_neg"; exit 1; }
  "$OUT/v_lan/simv" | grep -q "RESULT FAIL" && echo "S3 la: negative control (hint 1.5x too far ahead) caught: ok" || { echo "S3 la: negative control NOT caught"; bad=1; }
  # S16: CPU writes into the tile RAM honour the byte enables; negative control = the upstream layer
  local t src
  for t in ddr upstream; do
    src=$S/board_b_d_layer.sv
    [ $t = upstream ] && { sed 's/ \& IO_BE\[[01]\]),/),/' "$src" > "$OUT/la_neg/board_b_d_layer.sv"; src=$OUT/la_neg/board_b_d_layer.sv; }
    rm -rf "$OUT/v_be_$t"
    verilator --binary --timing --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-BLKANDNBLK --top-module tb_layer_be -Mdir "$OUT/v_be_$t" -o simv \
      --x-assign fast --x-initial 0 "$HERE/synth/stubs/ssbus_stub.sv" $S/m72_pkg.sv $S/ram.sv $S/dpramv.sv $S/kna6034201.v "$src" "$HERE/sim/mem/tb_layer_be.sv" >"$OUT/build_be.log" 2>&1 || { tail -20 "$OUT/build_be.log"; echo "FATAL: build be $t"; exit 1; }
    out=$("$OUT/v_be_$t/simv" | grep '^RESULT') || true
    if [ $t = ddr ]; then case "$out" in *PASS*) echo "S3 la: tile RAM byte writes: ok";; *) echo "S3 la: tile RAM byte writes: $out"; bad=1;; esac
    else case "$out" in *FAIL*) echo "S3 la: negative control (byte enables ignored) caught: ok";; *) echo "S3 la: byte-enable negative control NOT caught"; bad=1;; esac; fi
  done
  [ "$bad" = 0 ] && echo "S3 la verdict: PASS" || { echo "S3 la verdict: FAIL"; exit 1; }
}

cdc() {
  [ -f "$DDR" ] || { echo "FATAL: $DDR missing (set TRX=<MultiCore tree>)"; exit 1; }
  local n
  for n in 1 0; do
    rm -rf "$OUT/v_cdc$n"
    verilator --binary --timing --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-BLKANDNBLK --top-module tb_irem_cpu -Mdir "$OUT/v_cdc$n" -o simv \
      --x-assign fast --x-initial 0 -GCDC_EXTRA=$n "$HERE/sim/mem/tb_irem_cpu.v" $RTL "$DDR" >"$OUT/build_cdc$n.log" 2>&1 || { tail -20 "$OUT/build_cdc$n.log"; echo "FATAL: build cdc$n"; exit 1; }
  done
  local bad=0 cfg want name args out
  for cfg in "1 CLEAN new" "1 CLEAN new +CDCJ=1" "0 CLEAN old" "0 BROKEN old +CDCJ=1" "1 CLEAN new +CDCJ=1 +LATMIN=60 +LATRND=40" "1 CLEAN new +CDCJ=1 +FAST"; do
    read -r n want name args <<<"$cfg"
    out=$("$OUT/v_cdc$n/simv" $args | grep '^RESULT') || true
    case "$out" in *" $want:"*) echo "S3 cdc ok    $name ${args:-default}: ${out#RESULT }";; *) echo "S3 cdc WRONG $name ${args:-default} (want $want): ${out#RESULT }"; bad=1;; esac
  done
  # S15: a cache data RAM read of the address being written returns garbage (IREM_RAM_COLLIDE): the cache must never use such a word
  rm -rf "$OUT/v_cdccol"
  verilator --binary --timing --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-BLKANDNBLK --top-module tb_irem_cpu -Mdir "$OUT/v_cdccol" -o simv \
    --x-assign fast --x-initial 0 -DIREM_RAM_COLLIDE "$HERE/sim/mem/tb_irem_cpu.v" $RTL "$DDR" >"$OUT/build_cdccol.log" 2>&1 || { tail -20 "$OUT/build_cdccol.log"; echo "FATAL: build cdccol"; exit 1; }
  for args in "" "+FAST" "+LATMIN=60 +LATRND=40"; do
    out=$("$OUT/v_cdccol/simv" $args | grep '^RESULT') || true
    case "$out" in *" CLEAN:"*) echo "S3 cdc ok    ram-collide ${args:-default}: ${out#RESULT }";; *) echo "S3 cdc WRONG ram-collide ${args:-default} (want CLEAN): ${out#RESULT }"; bad=1;; esac
  done
  [ "$bad" = 0 ] && echo "S3 cdc verdict: ALL AS EXPECTED" || { echo "S3 cdc verdict: FAIL"; exit 1; }
}

res() {
  command -v yosys >/dev/null || { echo "FATAL: yosys not installed"; exit 1; }
  (cd "$HERE/rtl" && yosys -q -p "read_verilog -sv irem_mem.v irem_cache.v irem_touch.v irem_rows.v; hierarchy -top irem_mem; synth_xilinx -family xc7 -top irem_mem; tee -o $OUT/ys_hier.txt stat") >/dev/null 2>&1
  python3 - "$OUT/ys_hier.txt" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
for sec in t.split('=== ')[1:]:
    name = sec.split(' ===')[0]
    g = lambda pat: sum(int(m.group(1)) for m in re.finditer(pat, sec))
    lut = g(r'LUT[1-6]\s+(\d+)')
    lr = sum(int(m.group(2)) * {'RAM32M': 4, 'RAM64M': 4, 'RAM256X1S': 4, 'RAM128X1S': 2}.get(m.group(1), 1) for m in re.finditer(r'(RAM32M|RAM64M|RAM256X1S|RAM128X1S)\s+(\d+)', sec))
    print("S3 res: %-34s LUT %5d  LUTRAM-LUT %4d  FF %5d  RAMB18 %3d  RAMB36 %3d" % (name[:34], lut, lr, g(r'FD[RSCP]E?\s+(\d+)'), g(r'RAMB18E1\s+(\d+)'), g(r'RAMB36E1\s+(\d+)')))
PY
}

ooc() {
  command -v docker >/dev/null || { echo "FATAL: docker not found"; exit 1; }
  local img=${DOCKER_IMG:-vivado-env:2024.1}
  docker image inspect "$img" >/dev/null 2>&1 || { echo "FATAL: docker image $img not found"; exit 1; }
  docker ps --format '{{.Image}}' | grep -q vivado && { echo "FATAL: a Vivado run is already going (one at a time)"; exit 1; }
  local jt=${JT:-$HOME/jtcores}
  mkdir -p "$OUT/ooc"
  echo "S3 ooc: Vivado OOC of irem_mem + glue (log $OUT/ooc/synth.log)"
  docker run --init --rm -u "$(id -u):$(id -g)" -e HOME=/tmp \
    -e HERE_RTL="/h/${HERE#$HOME/}/rtl" -e JT="/h/${jt#$HOME/}" -e OUT="/h/${OUT#$HOME/}/ooc" ${TOPS:+-e TOPS="$TOPS"} \
    -v ~:/h -w /h "$img" \
    vivado -mode batch -nojournal -nolog -source "/h/${HERE#$HOME/}/synth/ooc_mem.tcl" > "$OUT/ooc/synth.log" 2>&1 || {
      grep -E "ERROR|CRITICAL" "$OUT/ooc/synth.log" | head -20; echo "FATAL: vivado failed, see $OUT/ooc/synth.log"; exit 1; }
  grep -E "^S3" "$OUT/ooc/synth.log"
}

first() {
  [ -f "$DDR" ] || { echo "FATAL: $DDR missing (set TRX=<MultiCore tree>)"; exit 1; }
  # fault injection (a copy): the data RAM ignores the set bits, every set in one place
  sed 's/\(dm[01]\)\[o_set\]/\1[0]/g; s/\(dm[01]\)\[rd_set\]/\1[0]/g' "$HERE/rtl/irem_cache.v" > "$OUT/irem_cache_alias.v"
  local n c out bad=0 args
  for n in good alias; do
    c=$HERE/rtl/irem_cache.v; [ $n = alias ] && c=$OUT/irem_cache_alias.v
    rm -rf "$OUT/v_first_$n"
    verilator --binary --timing --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-BLKANDNBLK --top-module tb_irem_first -Mdir "$OUT/v_first_$n" -o simv \
      --x-assign fast --x-initial 0 "$HERE/sim/mem/tb_irem_first.v" "$HERE/rtl/irem_mem.v" "$c" "$HERE/rtl/irem_touch.v" "$HERE/rtl/irem_rows.v" "$DDR" >"$OUT/build_first_$n.log" 2>&1 || { tail -20 "$OUT/build_first_$n.log"; echo "FATAL: build first $n"; exit 1; }
    for args in "" "+FAST" "+LATMIN=60 +LATRND=40"; do
      out=$("$OUT/v_first_$n/simv" $args | grep -E '^RESULT|board pattern') || true
      echo "$out" | sed "s/^ *\(RESULT \)\?/S3 first $n ${args:-default}: /"
      if [ $n = good ]; then case "$out" in *" CLEAN:"*) ;; *) bad=1;; esac; fi
    done
  done
  [ "$bad" = 0 ] && echo "S3 first verdict: the RTL reads right" || { echo "S3 first verdict: FAIL"; exit 1; }
}

case "${1:-all}" in
  prep) prep;; verdict) verdict;; la) la;; cdc) cdc;; first) first;; lint) lint;; quick) quick;; bench) bench;; res) res;; ooc) ooc;;
  all) prep; lint; bench; res; la; cdc; first;;
  *) echo "usage: $0 prep|lint|quick|bench|res|la|cdc|first|ooc|all"; exit 1;;
esac
