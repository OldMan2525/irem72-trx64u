#!/usr/bin/env bash
# S9: install the Irem M72/M84 core into the TRX tree (MultiCore v0.3.10): branch, vendored machine, our glue, layer 2, the flat host copy, descriptor, timing; checks; commit.
# Runs on the VM (host `multicore`, user `rix`); this repo is cloned there as ~/irem72-plan. Modelled on cps1-trx64u-dev scripts/s9.sh. Nothing here needs Vivado.
#   bash ~/irem72-plan/scripts/s9.sh branch    in $TRX: branch irem72-0.3.10 from the tag v0.3.10 (fetched when missing); refuses a dirty tree
#   bash ~/irem72-plan/scripts/s9.sh vendor    tools/vendor.py: the prepared M72 sources (prep_src.py --ddr) + former VHDL V30 + NOTICE + SHA256SUMS + patch + files.tcl into cores/irem72/rtl
#   bash ~/irem72-plan/scripts/s9.sh install   rtl/irem_* -> cores/irem72/trx, irem_timing.tcl -> cores/irem72, tools/gen_layer2.py -> layer2_irem72.v, tools/gen_mono.py -> cores/irem72/mono
#   bash ~/irem72-plan/scripts/s9.sh check     ports of layer2_irem72 (identical to layer2_neogeo, every output driven once, host top.v connects all), check_layer2_pins.py, core_toml.py --check,
#                                              files.tcl paths, checksums, boot ROM blob, pins, no ROM / build files, Verilator lint of layer2_irem72 with the whole machine
#   bash ~/irem72-plan/scripts/s9.sh commit    git add cores/irem72 (not app/) + one commit on irem72-0.3.10 (build_core.sh builds only committed state)
#   bash ~/irem72-plan/scripts/s9.sh all       branch vendor install check commit, then names the next step
# Environment: TRX (default ~/trx-irem72-0310, made by the branch stage as a clone of MultiCore), UP (default ~/Arcade-IremM72_MiSTer, at e54dee5), TAG (v0.3.10), BR (irem72-0.3.10), ORDER (core order, default 93), TRXUP (where the tag is fetched from
# if missing), KEEP=1 (check: keep the lint directory), NOGHDL=1 (check: lint with the VHDL CPU as a black box). Idempotent: every stage can be run again.
set -euo pipefail
PLAN=${PLAN:-$(cd "$(dirname "$0")/.." && pwd)}
TRX=${TRX:-$HOME/trx-irem72-0310}
UP=${UP:-$HOME/Arcade-IremM72_MiSTer}
TAG=${TAG:-v0.3.10}
BR=${BR:-irem72-0.3.10}
ORDER=${ORDER:-93}
TRXUP=${TRXUP:-git@github.com:Jondalar/TRX64U-MultiCore.git}
D=$TRX/cores/irem72
TPLTAG=v0.3.7      # the last tag with cores/snes and cores/neogeo: the host copy, the overlay stub and the layer 2 template come from it
TPL=${TPL:-$PLAN/s0310_out/tpl}
BOOT_BLOB=886c4cff075681ba3df1a55db1cf78de51772815
fatal() { echo "FATAL: $*"; exit 1; }
say() { echo "s9: $*"; }
glue() { ls "$PLAN"/rtl/irem_*.v "$PLAN"/rtl/irem_machine.sv; }

need_tree() { [ -d "$TRX/.git" ] && [ -f "$TRX/release/external_cores.txt" ] && [ -f "$TRX/host/bootrom_core_pkg.vhd" ] || fatal "$TRX is not a MultiCore v0.3.10 tree (no .git, release/external_cores.txt or host/bootrom_core_pkg.vhd)"; }
tag() { git -C "$TRX" rev-parse -q --verify "refs/tags/$1^{commit}" >/dev/null || git -C "$TRX" fetch -q "$TRXUP" "refs/tags/$1:refs/tags/$1" || fatal "fetch of the tag $1 from $TRXUP"; }
template() {   # the parts of v0.3.7 the generators read, out of the tree's own history; the object ids are those of the released v0.3.7 core
  tag "$TPLTAG"
  [ "$(git -C "$TRX" rev-parse "$TPLTAG:cores/snes/mono")" = e715e53f170fe401d309dd5090dff0bb1e87bc2a ] && [ "$(git -C "$TRX" rev-parse "$TPLTAG:cores/neogeo/layer2_neogeo.v")" = 8c31d98d4a55656fde4256bd2e37bd2636e5adb4 ] || fatal "$TPLTAG in $TRX is not the released v0.3.7"
  rm -rf "${TPL:?}"; mkdir -p "$TPL"
  git -C "$TRX" archive "$TPLTAG" cores/snes/mono cores/neogeo/layer2_neogeo.v cores/neogeo/mono/stubs | tar -x -C "$TPL" || fatal "templates of $TPLTAG"
}
need_branch() { need_tree; [ "$(git -C "$TRX" branch --show-current)" = "$BR" ] || fatal "$TRX is not on $BR (run: bash $PLAN/scripts/s9.sh branch)"; }
need_py() { command -v python3 >/dev/null || fatal "no python3"; }

stage_branch() {
  if [ ! -d "$TRX/.git" ]; then      # every core has its own checkout
    say "branch: cloning $TRXUP into $TRX"
    git -c advice.detachedHead=false clone -q --branch "$TAG" "$TRXUP" "$TRX" || fatal "clone of $TRXUP into $TRX"
  fi
  need_tree; need_py
  cd "$TRX"
  local cur dirty; cur=$(git branch --show-current)
  if [ "$cur" = "$BR" ]; then dirty=$(git status --porcelain | grep -v -E ' cores/irem72/' || true); else dirty=$(git status --porcelain || true); fi
  [ -z "$dirty" ] || { echo "$dirty" | head -8; fatal "tree not clean: commit or stash first${cur:+ (on $cur)}"; }
  tag "$TAG"
  if git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then
    [ "$cur" = "$BR" ] || git checkout -q "$BR"
    say "branch: $BR exists, on it: $(git log --oneline -1)"
  else
    git checkout -q -b "$BR" "$TAG"
    say "branch: $BR made from $TAG ($(git rev-parse --short "$TAG^{commit}"))"
  fi
  git merge-base --is-ancestor "$TAG" HEAD || fatal "$BR does not contain $TAG"
  grep -qx 'host/build_mono_irem72/' .git/info/exclude 2>/dev/null || echo 'host/build_mono_irem72/' >> "$(git rev-parse --git-path info/exclude)"
}

stage_vendor() {
  need_branch; need_py
  [ -d "$UP/.git" ] || fatal "$UP is not an Arcade-IremM72_MiSTer checkout (bash $PLAN/scripts/s0.sh fetch)"
  python3 -I "$PLAN/tools/vendor.py" "$UP" "$D/rtl" || fatal "vendor.py failed"
}

stage_install() {
  need_branch; need_py
  [ -f "$D/rtl/files.tcl" ] && [ -d "$D/rtl/src" ] || fatal "$D/rtl is not vendored (run the vendor stage)"
  template
  mkdir -p "$D/trx"
  rm -f "$D"/trx/irem_*
  local f; for f in $(glue); do cp "$f" "$D/trx/"; done
  say "install: $(ls "$D"/trx | wc -l) glue files into cores/irem72/trx"
  cp "$PLAN/rtl/irem_timing.tcl" "$D/"
  local tmp; tmp=$(mktemp)
  python3 -I "$PLAN/tools/gen_layer2.py" "$TPL/cores/neogeo/layer2_neogeo.v" > "$tmp" || { rm -f "$tmp"; fatal "gen_layer2.py failed (the template changed?)"; }
  mv "$tmp" "$D/layer2_irem72.v"; chmod 644 "$D/layer2_irem72.v"
  say "install: cores/irem72/layer2_irem72.v generated from cores/neogeo/layer2_neogeo.v"
  python3 -I "$PLAN/tools/gen_mono.py" "$TRX" --tpl "$TPL" --order "$ORDER" || fatal "gen_mono.py failed (the template changed?)"
}

# the Verilator elaboration of layer2_irem72 with the whole machine from the VENDORED tree; the VHDL CPU is converted with ghdl when available, else a port-only black box
lint_full() {
  command -v verilator >/dev/null || { [ -x "$HOME/tools/oss-cad-suite/bin/verilator" ] && export PATH="$HOME/tools/oss-cad-suite/bin:$PATH"; }
  command -v verilator >/dev/null || fatal "verilator not installed (apt-get install -y verilator, or the OSS CAD Suite in ~/tools)"
  local R=$D/rtl w; w=$(mktemp -d)
  local args=() vh=() kind path
  while read -r kind path; do
    case "$kind" in
      sv|v) args+=("$R/$path");;
      vhdl) vh+=("$R/$path");;
    esac
  done < <(sed -n -E 's/^ *\[list (sv|v|vhdl) \$cr\/([^]]+)\].*/\1 \2/p' "$R/files.tcl")
  local cpu="$PLAN/sim/glue/v30_cpu_blackbox.v" note="VHDL V30 as a black box (no ghdl): its wiring to v30_vhdl_bus is port-checked only"
  if [ "${NOGHDL:-0}" != 1 ] && command -v ghdl >/dev/null; then
    if ( cd "$w" && ghdl -a --std=08 "${vh[@]}" && ghdl --synth --std=08 --out=verilog cpu > cpu_ghdl.v ) > "$w/ghdl.log" 2>&1; then
      sed -i 's/\$signed(\(n[0-9]*_o\)) >> /$signed(\1) >>> /' "$w/cpu_ghdl.v"
      cpu="$w/cpu_ghdl.v"; note="VHDL V30 converted by ghdl"
    else head -5 "$w/ghdl.log"; say "WARN: ghdl failed on the VHDL V30 (log $w/ghdl.log): using the black box"; fi
  fi
  ( cd "$w" && verilator --lint-only --sv -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-EOFNEWLINE -Wno-TIMESCALEMOD -Wno-BLKANDNBLK -Wno-MULTIDRIVEN --timescale 1ns/1ps \
      --top-module layer2_irem72 -UVERILATOR -DSYNTHESIS +incdir+"$R/src/rtl" +incdir+"$R/src/rtl/nu8051" \
      "${args[@]}" "$cpu" "$D"/trx/*.v "$D"/trx/*.sv "$D/layer2_irem72.v" "$PLAN/sim/glue/unisim_lint.v" > lint.log 2>&1 ) || true
  local errs bad warn_our
  # a finding = an error, or a warning in OUR files (trx/, layer2_irem72.v) other than unused template inputs / empty pins / unused parameters
  # (SIMILARNAME: irem_pixw X0/x0; SYNCASYNCNET: reviewed in the CPS-1 port, same pattern)
  bad=$(grep -E '^%Warning' "$w/lint.log" | grep -E "$D/trx/|$D/layer2_irem72.v" | grep -v -E '^%Warning-(UNUSEDSIGNAL|UNUSEDPARAM|PINCONNECTEMPTY|PROCASSINIT|SIMILARNAME|SYNCASYNCNET)' || true)
  errs=$({ grep '^%Error' "$w/lint.log" || true; } | { grep -v 'Exiting due to' || true; } | wc -l)
  warn_our=$(grep -E '^%Warning' "$w/lint.log" | grep -c -E "$D/trx/|$D/layer2_irem72.v" || true)
  if [ "$errs" != 0 ] || [ -n "$bad" ]; then
    { grep -E '^%Error' "$w/lint.log" || true; } | { grep -v 'Exiting due to' || true; } | head -10; echo "$bad" | head -10; echo "findings by class:"; echo "$bad" | sed -E "s/^%Warning-([A-Z0-9]+).*/\1/" | sort | uniq -c
    say "lint log: $w/lint.log"; fatal "Verilator: $errs errors, findings in our files above"
  fi
  say "lint: layer2_irem72 + whole machine (${#args[@]} machine files; $note): 0 errors, 0 findings in our files ($warn_our notes: unused template inputs, empty pins, unused parameters)"
  if [ "${KEEP:-0}" = 1 ]; then say "lint log kept: $w/lint.log"; else rm -rf "$w"; fi
}

stage_check() {
  need_branch; need_py; template
  local bad=0 f
  for f in layer2_irem72.v irem_timing.tcl mono/core.toml mono/build_mono.tcl mono/build.sh mono/synth_ooc.tcl mono/host/top.v mono/host/pins.xdc mono/host/bootrom_pkg.vhd mono/stubs/overlay_stub.v \
           mono/avid_pins.xdc rtl/files.tcl rtl/NOTICE rtl/LICENSE.upstream rtl/SHA256SUMS rtl/m72-trx.patch trx/irem_core.v trx/irem_machine.sv trx/irem_mem.v; do
    [ -f "$D/$f" ] || { say "FATAL: cores/irem72/$f missing"; bad=1; }
  done
  [ "$bad" = 0 ] || exit 1
  local n=0 q missing=0
  while read -r q; do n=$((n+1)); [ -f "$D/rtl/$q" ] || { say "FATAL: files.tcl names $q: missing"; missing=1; }; done < <(sed -n -E 's/^ *\[list (sv|v|vhdl) \$cr\/([^]]+)\].*/\2/p' "$D/rtl/files.tcl")
  [ "$missing" = 0 ] && [ "$n" -gt 40 ] || fatal "files.tcl: $n paths, missing $missing"
  ( cd "$D/rtl" && sha256sum --quiet -c SHA256SUMS ) || fatal "cores/irem72/rtl: SHA256SUMS does not match (hand edit? run vendor)"
  say "check: files.tcl: $n paths exist, SHA256SUMS ok"
  for f in $(glue); do cmp -s "$f" "$D/trx/$(basename "$f")" || { say "FATAL: trx/$(basename "$f") differs from rtl/ of the work repo (run install)"; bad=1; }; done
  cmp -s "$PLAN/rtl/irem_timing.tcl" "$D/irem_timing.tcl" || { say "FATAL: irem_timing.tcl differs from rtl/ (run install)"; bad=1; }
  python3 -I "$PLAN/tools/gen_layer2.py" "$TPL/cores/neogeo/layer2_neogeo.v" | cmp -s - "$D/layer2_irem72.v" || { say "FATAL: layer2_irem72.v is not what gen_layer2.py makes (run install)"; bad=1; }
  [ "$bad" = 0 ] || exit 1
  python3 -I "$PLAN/tools/check_layer2.py" "$TPL/cores/neogeo/layer2_neogeo.v" "$D/layer2_irem72.v" "$D/trx/irem_core.v" "$D/mono/host/top.v" || fatal "check_layer2.py"
  if [ -f "$TRX/tools/check_layer2_pins.py" ]; then
    ( cd "$TRX" && HOSTDIR=cores/irem72/mono/host python3 tools/check_layer2_pins.py cores/irem72/layer2_irem72.v layer2_irem72 irem_core | tail -2 ) || fatal "check_layer2_pins.py"
  fi
  ( cd "$TRX" && python3 tools/core_toml.py --check | tail -1 && echo "s9: check: core_toml.py: irem72 id=$(python3 tools/core_toml.py get irem72 id) order=$(python3 tools/core_toml.py get irem72 order) delivery=$(python3 tools/core_toml.py get irem72 delivery) lane list: $(python3 tools/core_toml.py list cfw | grep -c -x irem72)" ) || fatal "core_toml.py --check"
  local got; got=$(git -C "$TRX" hash-object "$D/mono/host/bootrom_pkg.vhd")
  [ "$got" = "$BOOT_BLOB" ] || fatal "mono/host/bootrom_pkg.vhd is blob ${got:0:10}, expected $BOOT_BLOB (host/bootrom_core_pkg.vhd of $TAG)"
  say "check: boot ROM = host/bootrom_core_pkg.vhd, git blob ${got:0:10} (not the fast-start ROM fbd3547c)"
  grep -q 'set_property CONFIG_MODE SPIx1 \[current_design\]' "$D/mono/host/pins.xdc" && grep -q 'BITSTREAM.CONFIG.CONFIGRATE 16' "$D/mono/host/pins.xdc" || fatal "pins.xdc: SPIx1 / CONFIGRATE 16 missing"
  grep -q -E '\btrng\b' "$D/mono/host/top.v" && fatal "host/top.v has trng"
  grep -q '\.av_v60(av_v60)' "$D/mono/host/top.v" || fatal "host/top.v does not connect av_v60"
  say "check: pins.xdc SPIx1 + CONFIGRATE 16, no trng, av_v60 connected"
  local hdiff; hdiff=$({ LC_ALL=C diff -rq "$TPL/cores/snes/mono/host" "$D/mono/host" || true; } | sed -E 's/.*irem72\/mono\/host\/?([^ ]*) .*/\1/' | LC_ALL=C sort | tr '\n' ' ')
  [ "$hdiff" = "FROM av_rgb.v bootrom_pkg.vhd overlay.v " ] || fatal "host copy: files that differ from cores/snes/mono/host: $hdiff(expected FROM av_rgb.v bootrom_pkg.vhd overlay.v)"
  grep -q "f87_n = s60 && c_h == 11'd256" "$D/mono/host/av_rgb.v" || fatal "av_rgb.v: the 256 line fit is missing"
  say "check: host copy = cores/snes/mono/host except FROM, av_rgb.v (256 lines into 224 rows at 60 Hz), bootrom_pkg.vhd, overlay.v"
  grep -q 'irem_raster raster' "$D/trx/irem_core.v" && grep -q '\.av_v60(av_v60)' "$D/trx/irem_core.v" && grep -q 'vmode60' "$D/trx/irem_core.v" || fatal "irem_core.v: raster / av_v60 / vmode60 wiring missing"
  for f in 'source $irem/rtl/files.tcl' 'irem_read' 'source $irem/irem_timing.tcl' 'irem72_mono.bit' 'read_xdc ../cores/irem72/mono/avid_pins.xdc'; do
    grep -qF -- "$f" "$D/mono/build_mono.tcl" || fatal "build_mono.tcl: missing: $f"
  done
  say "check: build_mono.tcl reads files.tcl, layer2_irem72.v, irem_timing.tcl"
  local bad_files; bad_files=$(find "$D" \( -name '*.rom' -o -name '*.zip' -o -name '*.7z' -o -name '*.mra' -o -name '*.bit' -o -name '*.dcp' -o -name '*.cfw' -o -name '*.cor' -o -name '*.rbf' \) | head -5)
  [ -z "$bad_files" ] || { echo "$bad_files"; fatal "game data or build output under cores/irem72"; }
  say "check: no .rom / .zip / .mra / .bit / .dcp / .cfw / .cor under cores/irem72"
  lint_full
  say "check: OK"
}

register() {   # host/layers.txt, section ignore: every tracked file of cores/ is in exactly one section (ci/layers_check.sh); a large core is in no layer key. Idempotent.
  grep -qx cores/irem72 "$TRX/host/layers.txt" && return 0
  [ "$(grep -cx cores/diag "$TRX/host/layers.txt")" = 1 ] || fatal "host/layers.txt: the line cores/diag is not there exactly once"
  sed -i 's#^cores/diag$#cores/diag\ncores/irem72#' "$TRX/host/layers.txt"
  say "commit: host/layers.txt: cores/irem72 registered"
}

stage_commit() {
  need_branch
  cd "$TRX"
  local extra; extra=$(git status --porcelain | grep -v -E ' (cores/irem72/|host/layers.txt$)' || true)
  [ -z "$extra" ] || { echo "$extra" | head; fatal "changes outside cores/irem72: not ours (commit or stash them)"; }
  local ign; ign=$(git status --porcelain --ignored -- cores/irem72 | grep '^!!' || true)
  [ -z "$ign" ] || { echo "$ign" | head; fatal "files under cores/irem72 are ignored by git: they would be missing from the build"; }
  register
  git add host/layers.txt cores/irem72 ':!cores/irem72/app'          # the app is S10's own commit (scripts/s10.sh commit)
  if git diff --cached --quiet; then say "commit: nothing to commit"; else
    git -c user.name=OldMan2525 -c user.email=81668787+OldMan2525@users.noreply.github.com commit -q -F - <<'MSG'
S9: Irem M72/M84 core on MultiCore v0.3.10: layer 2, glue, flat host copy, descriptor

cores/irem72: rtl/ (Arcade-IremM72_MiSTer e54dee5 prepared copies + former VHDL V30 of 06fcfaf, NOTICE, SHA256SUMS, patch, files.tcl), trx/ (irem_core, irem_machine, DDR2 bridge,
frame writer, audio, pads, registers, BRAM loader, clocks), layer2_irem72.v (generated from layer2_neogeo.v), irem_timing.tcl, mono/ (host copy of the SNES's with the core boot ROM,
build_mono.tcl, build.sh, core.toml: id irem72, experimental). The app is S10's (cores/irem72/app). No ROM, no game data. Licence question on cpu.vhd: rtl/NOTICE.
MSG
  fi
  git log --oneline -1
  say "commit: OK ($(git ls-files cores/irem72 | wc -l) tracked files under cores/irem72)"
}

stage_help() { echo "s9: next: bash $PLAN/scripts/s10.sh install, commit; then bash $PLAN/scripts/v0310.sh build, pack (v0310.sh all does everything)"; }

case "${1:-}" in
  branch)  stage_branch;;
  vendor)  stage_vendor;;
  install) stage_install;;
  check)   stage_check;;
  commit)  stage_commit;;
  all)     stage_branch; stage_vendor; stage_install; stage_check; stage_commit; stage_help;;
  help)    stage_help;;
  *) sed -n '2,16p' "$0"; exit 2;;
esac
