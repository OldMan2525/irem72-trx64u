#!/usr/bin/env bash
# S0 feasibility for the Irem M72/M84 core (irem72). Lives in this repo, cloned on the VM as ~/irem72-plan.
#   bash ~/irem72-plan/scripts/s0.sh fetch   shallow clone of MiSTer-devel/Arcade-IremM72_MiSTer at e54dee5 into ~/Arcade-IremM72_MiSTer (SSH)
#   bash ~/irem72-plan/scripts/s0.sh prep    the two source copies the OOC run reads (~/irem72-work/src-base, src-trim) + Python/hash checks
#   bash ~/irem72-plan/scripts/s0.sh synth   OOC synth of the board `m72`, variants base (upstream values) and trim (BRAM trims), one after the other
#   bash ~/irem72-plan/scripts/s0.sh all     fetch, prep, synth
#   VARIANT=base|trim bash .../s0.sh synth   one variant only
#   bash ~/irem72-plan/scripts/s0.sh fit     S2: variant fit (trim + former VHDL V30 behind v30_vhdl_bus + HAS_MCU=0 + one-pole filters), prep + OOC synth; prints the same
#                                            `S0 synth:` lines and hierarchy as the other variants (synth/prep_src.py --fit, docs/S2-fit.md). `synth`/`all` stay base + trim.
# Idempotent: every stage skips or redoes cleanly. Needs the docker image vivado-env:2024.1 (stage synth). ONE Vivado run at a time:
#   docker ps --format '{{.Image}} {{.Status}}' | grep vivado || echo 'no Vivado running'
# Output (never committed): ~/irem72-work/out-<variant>/{util.rpt,util_hier.rpt,ram.rpt,timing_synth.rpt,m72_ooc.dcp,synth.log}
set -euo pipefail

PLAN=${PLAN:-$HOME/irem72-plan}      # synth needs it there (the container sees ~ as /h)
UP=${UP:-$HOME/Arcade-IremM72_MiSTer}
WORK=${WORK:-$HOME/irem72-work}
UP_URL=${UP_URL:-git@github.com:MiSTer-devel/Arcade-IremM72_MiSTer.git}
UP_SHA=e54dee5
UP_SHA_FULL=e54dee5387f41d05ef1ed77040105b9c31d54af0      # a fetch by commit needs the whole hash
IMG=vivado-env:2024.1

stage_fetch() {
  if [ -d "$UP/.git" ]; then
    echo "fetch: $UP exists"
  else
    # depth 1 of the default branch; e54dee5 is its head at the time of S0 (2026-12-12). If upstream moved, fetch the commit itself.
    git clone --depth 1 "$UP_URL" "$UP" || { echo "FATAL: clone failed (ssh key to github?)"; exit 1; }
  fi
  local head; head=$(git -C "$UP" rev-parse --short=7 HEAD)
  if [ "$head" != "$UP_SHA" ]; then
    echo "fetch: HEAD is $head, S0 was analysed at $UP_SHA: fetching it"
    git -C "$UP" fetch --depth 1 origin "$UP_SHA_FULL" || { echo "FATAL: cannot fetch $UP_SHA"; exit 1; }
    git -C "$UP" checkout -q FETCH_HEAD
    head=$(git -C "$UP" rev-parse --short=7 HEAD)
  fi
  [ "$head" = "$UP_SHA" ] || { echo "FATAL: upstream is at $head, not $UP_SHA"; exit 1; }
  [ -z "$(git -C "$UP" status --porcelain)" ] || { echo "FATAL: $UP is not clean (upstream stays pristine)"; exit 1; }
  echo "fetch: OK upstream $head, $(find "$UP/rtl" -type f | wc -l) files under rtl/"
}

stage_prep() {
  mkdir -p "$WORK"
  [ -d "$UP/rtl" ] || { echo "FATAL: no upstream checkout, run fetch"; exit 1; }
  local v
  for v in ${VARIANT:-base trim}; do
    local extra=""; [ "$v" = trim ] && extra="--trim"; [ "$v" = fit ] && extra="--fit"
    # the container sees ~ as /h: HEXDIR must be the container path of the copy
    python3 "$PLAN/synth/prep_src.py" "$UP" "$WORK/src-$v" $extra --hexdir="/h/irem72-work/src-$v/rtl/v30/"
    [ -f "$WORK/src-$v/rtl/v30/ucrom.hex" ] && [ -f "$WORK/src-$v/rtl/v30/ucdecode.hex" ] || { echo "FATAL: V30 microcode .hex missing in src-$v"; exit 1; }
    echo "prep: src-$v ok (ucrom.hex $(wc -l < "$WORK/src-$v/rtl/v30/ucrom.hex") lines, ucdecode.hex $(wc -l < "$WORK/src-$v/rtl/v30/ucdecode.hex") lines)"
  done
  # every file of the resolved list (<src>/files.lst, written by prep_src.py) must exist
  for v in ${VARIANT:-base trim}; do
    while read -r kind path; do
      case "$kind" in ''|\#*) continue;; esac
      if [ "$kind" = stub ]; then f="$PLAN/$path"; else f="$WORK/src-$v/$path"; fi
      [ -f "$f" ] || { echo "FATAL: files.lst ($v): $f missing"; exit 1; }
    done < "$WORK/src-$v/files.lst"
  done
  echo "prep: file lists complete"
}

stage_synth() {
  command -v docker >/dev/null || { echo "FATAL: docker missing"; exit 1; }
  if docker ps --format '{{.Image}} {{.Status}}' | grep -q vivado; then echo "FATAL: a Vivado container is running (one run at a time)"; exit 1; fi
  local v
  for v in ${VARIANT:-base trim}; do
    [ -d "$WORK/src-$v" ] || { echo "FATAL: no $WORK/src-$v, run prep"; exit 1; }
    echo "synth: variant $v (about 5-15 min)"
    mkdir -p "$WORK/out-$v"
    docker run --init --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v ~:/h -w /h "$IMG" \
      vivado -mode batch -nojournal -nolog -source /h/irem72-plan/synth/ooc.tcl -tclargs "$v" > "$WORK/out-$v/synth.log" 2>&1 || true
    if grep -qE "^ERROR:|^FATAL" "$WORK/out-$v/synth.log" && ! grep -q "^S0 synth: LUT" "$WORK/out-$v/synth.log"; then
      echo "FATAL: synth $v failed, first errors:"; grep -E "^ERROR:|^FATAL" "$WORK/out-$v/synth.log" | head -12; exit 1
    fi
    grep -E "^S0 synth:" "$WORK/out-$v/synth.log"
    echo "---- $v: hierarchical utilisation (top lines) ----"
    grep -A60 "hierarchical utilisation" "$WORK/out-$v/synth.log" | sed -n 2,40p | cut -c1-150
    echo "---- $v: critical / warnings worth a look ----"
    grep -cE "^CRITICAL WARNING" "$WORK/out-$v/synth.log" | sed 's/^/critical warnings: /'
    grep -E "^CRITICAL WARNING" "$WORK/out-$v/synth.log" | sort | uniq -c | sort -rn | head -8 | cut -c1-200
  done
}

case "${1:-}" in
  fetch) stage_fetch ;;
  prep)  stage_prep ;;
  synth) stage_prep; stage_synth ;;   # always re-prep: a stale src copy gave the old 8-2577 errors (2026-12-21)
  deep)  docker run --init --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v ~:/h -w /h "$IMG" vivado -mode batch -nojournal -nolog -source /h/irem72-plan/synth/deep.tcl 2>&1 | grep '^S0d' | sed 's/^S0d //' | head -70; true ;;
  oldcpu) up=~/Arcade-IremM72_MiSTer; od=~/irem72-work/oldcpu; mkdir -p "$od"
          git -C "$up" cat-file -e 06fcfaf1d0358cb380d492e6610ee65320263e8d 2>/dev/null || git -C "$up" fetch -q --depth 1 origin 06fcfaf1d0358cb380d492e6610ee65320263e8d || { echo "FATAL: fetch of 06fcfaf failed"; exit 1; }
          for f in registerpackage export bus_savestates reg_savestates divider cpu; do git -C "$up" show 06fcfaf1d0358cb380d492e6610ee65320263e8d:rtl/v30/$f.vhd > "$od/$f.vhd" || { echo "FATAL: $f.vhd"; exit 1; }; done
          docker run --init --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v ~:/h -w /h "$IMG" vivado -mode batch -nojournal -nolog -source /h/irem72-plan/synth/oldcpu.tcl > "$od/synth.log" 2>&1 || { grep -E "^ERROR" "$od/synth.log" | head -10; echo "FATAL: oldcpu synth failed"; exit 1; }
          grep '^S0c' "$od/synth.log" ;;
  fit)   VARIANT=fit; stage_prep; stage_synth ;;
  all)   stage_fetch; stage_prep; stage_synth ;;
  *) echo "usage: s0.sh fetch|prep|synth|fit|all"; exit 2 ;;
esac
