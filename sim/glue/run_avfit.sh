#!/usr/bin/env bash
# S18: the A/V port's 60 Hz fit (256 lines into 224 rows) of the generated cores/irem72/mono/host/av_rgb.v against the unchanged file of the host release (cores/snes/mono/host/av_rgb.v).
#   TRX=<MultiCore tree after s9.sh install> bash sim/glue/run_avfit.sh      (Verilator 5: a minute or two)
# Two runs: the generated file must PASS, the unchanged file in its place must FAIL (negative control).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TRX=${TRX:-$HOME/trx-irem72-0310}
CAD=$HOME/tools/oss-cad-suite
[ -d "$CAD/bin" ] && export PATH="$CAD/bin:$PATH"
NEW=$TRX/cores/irem72/mono/host/av_rgb.v; OLD=${TPL:-$(cd "$(dirname "$0")/../.." && pwd)/s0310_out/tpl}/cores/snes/mono/host/av_rgb.v      # the template s9.sh took out of the tag v0.3.7
for f in "$NEW" "$OLD"; do [ -f "$f" ] || { echo "FATAL: $f missing (TRX=$TRX; s9.sh install first)"; exit 1; }; done
out=${OUT:-$(mktemp -d)}; mkdir -p "$out"
sed 's/^module av_rgb /module av_rgb_ref /' "$OLD" > "$out/av_rgb_ref.v"
grep -q '^module av_rgb_ref ' "$out/av_rgb_ref.v"
for v in new old; do
  [ $v = new ] && dut=$NEW || dut=$OLD
  verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-TIMESCALEMOD --top-module tb -Mdir "$out/$v" "$HERE/tb_avfit.v" "$dut" "$out/av_rgb_ref.v" "$TRX/cores/common/av_port.v" \
    > "$out/build_$v.log" 2>&1 || { tail -20 "$out/build_$v.log"; echo "FATAL: build $v"; exit 1; }
  "$out/$v/Vtb" | grep -E '^(ok|FAIL|PASS)' > "$out/$v.log" || true
done
cat "$out/new.log"
echo "-- the unchanged file in the same bench (must fail):"; grep -E '^FAIL' "$out/old.log" || true
grep -q '^PASS avfit' "$out/new.log" || { echo "avfit: FAIL"; exit 1; }
grep -q '^FAIL avfit' "$out/old.log" || { echo "avfit: FAIL (the unchanged file was not caught)"; exit 1; }
echo "avfit: PASS (new passes, unchanged file caught)"
