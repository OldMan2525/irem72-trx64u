#!/usr/bin/env bash
# S10: the core's app (cores/irem72/app of the TRX tree): install the files of this repository, check them, link the app with the SDK, pack the .cor. Runs on the build machine;
# this repo is cloned there as ~/irem72-plan (docs/DEVELOPMENT.md). The TRX tree is ~/trx-irem72 on branch irem72-0.3.7 (S9 made it). Nothing here needs Vivado except what build_core.sh already did.
#   bash ~/irem72-plan/scripts/s10.sh install   gen_regs.py check, then app/{desc,sdk,ue2emu,gateware}.toml -> cores/irem72/app, app/lib/* + app/irem72_regs.h -> cores/irem72/app/lib, app/tests/* -> cores/irem72/app/tests
#   bash ~/irem72-plan/scripts/s10.sh check     scripts/s10_check.sh all against the TRX tree: desc.toml compiles, the driver table, irem72.cc / irem72load.cc compile (host g++, base headers),
#                                             the compiled-in descriptor equals the record, the native loader bench (needs g++ and python3 only, ~20 s)
#   bash ~/irem72-plan/scripts/s10.sh nolink    tools/sdk_core_app.sh ... --no-link with the SDK package of the last build_core.sh run: the real generation (record against [sizes], driver table,
#                                             library table, sources found in the package), no RISC-V compiler needed
#   bash ~/irem72-plan/scripts/s10.sh link      the real link in the build image (docker 1541u-build:latest, riscv32-unknown-elf-gcc): ~/irem72-app/irem72.app (+ .map, .elf, .desc.bin)
#   bash ~/irem72-plan/scripts/s10.sh pack      tools/pack_large_cor.sh with the flat bitstream of build_core.sh irem72 and ~/irem72-app/irem72.app -> ~/irem72-cor/irem72.cor (refuses a bitstream older than the gateware)
#   bash ~/irem72-plan/scripts/s10.sh commit    one commit "S10: ..." of cores/irem72/app in the TRX tree (branch irem72-0.3.7)
#   bash ~/irem72-plan/scripts/s10.sh all       install check nolink (then link / pack / commit by hand, see the printed commands)
# Environment: TRX (default ~/trx-irem72), SDKDIR (default /srv/trx64-build/app-src/.dev-out/trxapps: where build_core.sh leaves trx64-sdk-*.tar.gz), APPOUT (default ~/irem72-app), COROUT (default ~/irem72-cor),
# BIT (default /srv/trx64-build/cache/multicore/runs/local/large-irem72/irem72_mono.bit), BR (irem72-0.3.7).
# Idempotent: `install` rewrites exactly the files it owns. No ROM, no .rom, no MRA data is read or written (irem72dip.h holds the <switches default> numbers only).
set -euo pipefail
PLAN=${PLAN:-$(cd "$(dirname "$0")/.." && pwd)}
TRX=${TRX:-$HOME/trx-irem72}
BR=${BR:-irem72-0.3.7}
SDKDIR=${SDKDIR:-/srv/trx64-build/app-src/.dev-out/trxapps}
APPOUT=${APPOUT:-$HOME/irem72-app}
COROUT=${COROUT:-$HOME/irem72-cor}
BIT=${BIT:-/srv/trx64-build/cache/multicore/runs/local/large-irem72/irem72_mono.bit}
D=$TRX/cores/irem72
A=$D/app
fatal() { echo "FATAL: $*"; exit 1; }
say() { echo "s10: $*"; }

sdk_tgz() {
  local t
  t=$(ls -t "$SDKDIR"/trx64-sdk-*.tar.gz 2>/dev/null | head -1 || true)
  [ -n "$t" ] || fatal "no trx64-sdk-*.tar.gz in $SDKDIR: run 'time TRX_REPO=$TRX build_core.sh irem72' once from the tree (its app lane makes the SDK package), or set SDKDIR"
  echo "$t"
}

stage_install() {
  [ -d "$D" ] || fatal "$D does not exist: S9 first (bash $PLAN/scripts/s9.sh all)"
  python3 -I "$PLAN/tools/gen_regs.py" check | tail -2 || fatal "tools/gen_regs.py check is red: the generated app/gateware.toml / app/irem72_regs.h are not the table's"
  mkdir -p "$A/lib" "$A/tests"
  for f in desc.toml sdk.toml ue2emu.toml gateware.toml; do install -m 644 "$PLAN/app/$f" "$A/$f"; done
  for f in "$PLAN"/app/lib/*; do install -m 644 "$f" "$A/lib/$(basename "$f")"; done
  install -m 644 "$PLAN/app/irem72_regs.h" "$A/lib/irem72_regs.h"
  python3 -I "$PLAN/tools/gen_icon.py" "$D/logo/icon.rgb565"
  for f in "$PLAN"/app/tests/*; do install -m 644 "$f" "$A/tests/$(basename "$f")"; done
  say "installed $(find "$A" -type f | wc -l) files in $A"
  git -C "$TRX" status --short -- cores/irem72/app cores/irem72/logo | head -20 || true
}

stage_check() {
  command -v g++ >/dev/null || fatal "no g++: sudo apt install -y build-essential"
  TRX="$TRX" bash "$PLAN/scripts/s10_check.sh" all
}

stage_nolink() {
  [ -f "$A/sdk.toml" ] || fatal "$A/sdk.toml missing: s10.sh install"
  local t; t=$(sdk_tgz)
  say "SDK package $(basename "$t")"
  mkdir -p "$APPOUT"
  ( cd "$TRX" && bash tools/sdk_core_app.sh "$t" irem72 "$APPOUT" --no-link ) || fatal "tools/sdk_core_app.sh --no-link failed (the first lines of its output say which file)"
  say "nolink OK: record, driver table, library table generated from the SDK package alone"
}

stage_link() {
  [ -f "$A/sdk.toml" ] || fatal "$A/sdk.toml missing: s10.sh install"
  command -v docker >/dev/null || fatal "no docker"
  docker ps --format '{{.Image}} {{.Status}}' | grep vivado >/dev/null 2>&1 && say "NOTE: a Vivado container is running; the app link is light, but do not start a second build"
  local t; t=$(sdk_tgz)
  mkdir -p "$APPOUT"
  docker run --rm --entrypoint /bin/bash --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$TRX":/w -v "$SDKDIR":/sdk:ro -v "$APPOUT":/out -w /w 1541u-build:latest \
    -c "RV_PREFIX=riscv32-unknown-elf- bash tools/sdk_core_app.sh /sdk/$(basename "$t") irem72 /out" || fatal "the link of the app failed (see above)"
  ls -l "$APPOUT"/irem72.app "$APPOUT"/irem72.desc.bin
  python3 -I "$TRX/tools/check_app_size.py" "$APPOUT/irem72.app" || say "WARNING: check_app_size.py is not happy (above)"
  say "link OK: $APPOUT/irem72.app"
}

stage_pack() {
  [ -s "$APPOUT/irem72.app" ] || fatal "$APPOUT/irem72.app missing: s10.sh link"
  [ -s "$BIT" ] || fatal "no flat bitstream $BIT: time TRX_REPO=$TRX build_core.sh irem72 first (or set BIT)"
  # a stale bitstream (packing trap, notes/large-core-60hz-menu-recipe.md): the .bit has to be newer than the last commit that changed the gateware
  local gw bt
  gw=$(git -C "$TRX" log -1 --format=%ct -- cores/irem72/rtl cores/irem72/trx cores/irem72/mono cores/irem72/layer2_irem72.v cores/irem72/irem_timing.tcl 2>/dev/null || echo 0)
  bt=$(stat -c %Y "$BIT")
  [ "$bt" -ge "$gw" ] || fatal "$BIT (written $(date -d @"$bt" '+%F %T')) is older than the last gateware commit ($(date -d @"$gw" '+%F %T')): stale bitstream, build again"
  local desc="$D/mono/core.toml" bsha asha
  bsha=$(git -C "$TRX" log -1 --format=%h --abbrev=8 -- cores/irem72/rtl cores/irem72/trx cores/irem72/mono cores/irem72/layer2_irem72.v cores/irem72/irem_timing.tcl)
  asha=$(git -C "$TRX" rev-parse --short=8 HEAD)
  mkdir -p "$COROUT"
  ( cd "$TRX" && tools/pack_large_cor.sh --id irem72 \
      --name "$(TRX_CORE_DESC="$desc" python3 tools/core_toml.py get irem72 name)" \
      --version "$(TRX_CORE_DESC="$desc" python3 tools/core_toml.py get irem72 version)" \
      --short "$(TRX_CORE_DESC="$desc" python3 tools/core_toml.py get irem72 short)" \
      --bit "$BIT" --app-bin "$APPOUT/irem72.app" --heap 0 --sizes cores/irem72/app/sdk.toml \
      --bit-commit "$bsha" --app-commit "$asha" --out "$COROUT" ) || fatal "tools/pack_large_cor.sh failed"
  ls -l "$COROUT"/*.cor
  ( cd "$COROUT" && sha256sum ./*.cor | tail -3 )
}

stage_commit() {
  cd "$TRX"
  [ "$(git branch --show-current)" = "$BR" ] || fatal "$TRX is not on $BR"
  git add cores/irem72/app cores/irem72/logo
  git diff --cached --quiet && { say "nothing to commit"; return; }
  git commit -q -m "irem72: core app (desc.toml, sdk.toml, gateware.toml, lib: .rom loader, DIP defaults, pads, Video system)"
  git log --oneline -1
}

case "${1:-}" in
  install) stage_install ;;
  check)   stage_check ;;
  nolink)  stage_nolink ;;
  link)    stage_link ;;
  pack)    stage_pack ;;
  commit)  stage_commit ;;
  all)     stage_install; stage_check; stage_nolink
           echo "next, one at a time (one Vivado run at a time: docker ps --format '{{.Image}} {{.Status}}' | grep vivado || echo 'no Vivado running'):"
           echo "  bash $PLAN/scripts/s10.sh commit        (the app files in the tree: build_core.sh builds only committed state)"
           echo "  cd $TRX && time TRX_REPO=$TRX build_core.sh irem72     (gateware + shared app; skip if irem72_mono.bit is current)"
           echo "  bash $PLAN/scripts/s10.sh link && bash $PLAN/scripts/s10.sh pack" ;;
  *) fatal "usage: s10.sh install|check|nolink|link|pack|commit|all" ;;
esac
