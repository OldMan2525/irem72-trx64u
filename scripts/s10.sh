#!/usr/bin/env bash
# S10: the core's app (cores/irem72/app of the TRX tree): install the files of this repository, check them, commit them. Runs on the VM (host `multicore`, user `rix`);
# this repo is cloned there as ~/irem72-plan. The TRX tree is ~/trx-irem72-0310 on branch irem72-0.3.10 (S9 made it). Nothing here needs Vivado except what build_core.sh already did.
#   bash ~/irem72-plan/scripts/s10.sh install   gen_regs.py check, then app/{desc,sdk,ue2emu,gateware}.toml -> cores/irem72/app, app/lib/* + app/irem72_regs.h -> cores/irem72/app/lib, app/tests/* -> cores/irem72/app/tests
#   bash ~/irem72-plan/scripts/s10.sh check     scripts/s10_check.sh all against the TRX tree: desc.toml compiles, the driver table, irem72.cc / irem72load.cc compile (host g++, base headers),
#                                             the compiled-in descriptor equals the record, the native loader bench (needs g++ and python3 only, ~20 s)
#   bash ~/irem72-plan/scripts/s10.sh commit    one commit "S10: ..." of cores/irem72/app in the TRX tree (branch irem72-0.3.10)
# The link against the SDK package and the packing of the .cor are scripts/v0310.sh pack.
# Environment: TRX (default ~/trx-irem72-0310), BR (irem72-0.3.10).
# Idempotent: `install` rewrites exactly the files it owns. No ROM, no .rom, no MRA data is read or written (irem72dip.h holds the <switches default> numbers only).
set -euo pipefail
PLAN=${PLAN:-$(cd "$(dirname "$0")/.." && pwd)}
TRX=${TRX:-$HOME/trx-irem72-0310}
BR=${BR:-irem72-0.3.10}
D=$TRX/cores/irem72
A=$D/app
fatal() { echo "FATAL: $*"; exit 1; }
say() { echo "s10: $*"; }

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

stage_commit() {
  cd "$TRX"
  [ "$(git branch --show-current)" = "$BR" ] || fatal "$TRX is not on $BR"
  git add cores/irem72/app cores/irem72/logo
  git diff --cached --quiet && { say "nothing to commit"; return; }
  git -c user.name=OldMan2525 -c user.email=81668787+OldMan2525@users.noreply.github.com commit -q -m "irem72: core app (desc.toml, sdk.toml, gateware.toml, lib: .rom loader, DIP defaults, pads, Video system)"
  git log --oneline -1
}

case "${1:-}" in
  install) stage_install ;;
  check)   stage_check ;;
  commit)  stage_commit ;;
  *) fatal "usage: s10.sh install|check|commit" ;;
esac
