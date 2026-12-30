#!/usr/bin/env bash
# The Irem M72/M84 core on MultiCore v0.4.0 / SDK 0.10.0 for both FPGAs, in a build tree of its own (~/trx-irem72-040; no other core's tree is touched).
#   bash scripts/v0400.sh all      tree, app, build, pack (one Vivado run at a time: it refuses to start beside another)
#   bash scripts/v0400.sh tree     Arcade-IremM72_MiSTer at its pin (scripts/s0.sh fetch; ~/Arcade-IremM72_MiSTer when it is there and untouched), v0.4.0 + cores/irem72 (scripts/s9.sh, s10.sh), checked, committed on the branch irem72-0.4.0
#   bash scripts/v0400.sh app      the core's app from the published SDK 0.10.0 (the same for both FPGAs)
#   bash scripts/v0400.sh build    the XC7A100T's bitstream (Vivado); the XC7A50T's is the tested one of the release below (its gateware is unchanged, and that is checked)
#   bash scripts/v0400.sh pack     ~/trx64-artifacts/irem72-<commit>.cor and irem72_100T-<commit>.cor
#   bash scripts/v0400.sh test     optional: the app's checks and benches (s10_check.sh) against SDK 0.10.0's sources (a minute, no Vivado)
# Every step stops with "STOP:" and the reason. Safe to run again. scripts/both.sh has the steps every core shares.
# Env overrides: T (tree), UP / M72_URL (git URLs or local paths of MultiCore, Arcade-IremM72_MiSTer), M72 (its checkout), ART (output folder).
set -euo pipefail
ID=irem72; REPO=irem72-trx64u
W=$(cd "$(dirname "$0")/.." && pwd); T=${T:-$HOME/trx-$ID-040}; TAG=v0.4.0; BR=$ID-0.4.0
MCUP=${UP:-git@github.com:Jondalar/TRX64U-MultiCore.git}; M72_URL=${M72_URL:-git@github.com:MiSTer-devel/Arcade-IremM72_MiSTer.git}
M72_PIN=e54dee5387f41d05ef1ed77040105b9c31d54af0
REL50=v0.3.10; COM50=9457e995; COR50=4b1a79e5178603124d4da82e09336b2ece99f34883cf49e6fd8b911064427cbe; GW50=723d7a0fd96a426e
source "$W/scripts/both.sh"
clean() { [ -z "$(git -C "$1" status --porcelain)" ] || stop "$1 has uncommitted changes (git -C $1 status --short)"; }
run() { # run <log name> <what> <command...>: quiet, the end of the log on trouble
  local l=$OUT/$1.log w=$2; shift 2
  "$@" > "$l" 2>&1 || { tail -12 "$l"; stop "$w (log $l)"; }
}

pristine() { [ "$(git -C "$1" rev-parse HEAD 2>/dev/null)" = "$M72_PIN" ] && [ -z "$(git -C "$1" status --porcelain)" ]; }   # the checkout $1 is at the pin and nobody changed it
upstream() { # sets M72: ~/Arcade-IremM72_MiSTer when it can be used, else an own checkout beside it
  if [ -z "${M72:-}" ]; then
    M72=$HOME/Arcade-IremM72_MiSTer
    if [ -e "$M72" ] && ! pristine "$M72"; then M72=$M72-${M72_PIN:0:7}; echo "tree: ~/Arcade-IremM72_MiSTer is at another commit or has changes: using $M72"; fi
  fi
  run upstream "Arcade-IremM72_MiSTer: scripts/s0.sh fetch" env UP="$M72" UP_URL="$M72_URL" PLAN="$W" bash "$W/scripts/s0.sh" fetch
  pristine "$M72" || stop "$M72 is not Arcade-IremM72_MiSTer ${M72_PIN:0:7}, unchanged"
}

tree() {
  clean "$W"
  command -v g++ >/dev/null || stop "no g++: sudo apt install -y build-essential"
  command -v verilator >/dev/null || [ -x "$HOME/tools/oss-cad-suite/bin/verilator" ] || stop "no verilator (the lint of the installed core): the OSS CAD Suite in ~/tools, or sudo apt install -y verilator"
  upstream
  export TRX=$T TAG BR TRXUP=$MCUP UP=$M72      # s9.sh: UP = the machine's upstream, TRXUP = MultiCore
  run branch   "the MultiCore tree (s9.sh branch)" bash "$W/scripts/s9.sh" branch
  run vendor   "s9.sh vendor"   bash "$W/scripts/s9.sh" vendor
  run install  "s9.sh install"  bash "$W/scripts/s9.sh" install
  run app      "s10.sh install" bash "$W/scripts/s10.sh" install
  run check    "s9.sh check"    bash "$W/scripts/s9.sh" check
  grep -E 'boot ROM =|lint:|check: OK' "$OUT/check.log" | cut -c1-150
  run commit   "s9.sh commit"   bash "$W/scripts/s9.sh" commit
  run appc     "s10.sh commit"  bash "$W/scripts/s10.sh" commit
  cd "$T"
  run gates    "the tree's own checks" bash -c "python3 tools/core_toml.py --check && python3 tools/check_core_id.py && bash ci/layers_check.sh && python3 tools/check_large_copies.py"
  [ -z "$(git status --short --ignored "cores/$ID" | grep '^!!' || true)" ] || stop ".gitignore of $T hides a file of cores/$ID"
  clean "$T"; clean "$W"
  echo "tree: OK $(git log --oneline -1)"
}
tests() { # the tree's own coreapp/src is not SDK 0.10.0's: a scratch clone gets the base sources of the pinned SDK, the ones the app is linked from
  on_tree; get_sdk
  local X; X=$(mktemp -d); trap "rm -rf '$X'" EXIT
  git clone -q "$T" "$X/t" || stop "scratch clone"
  tar -xzf "$SDKFILE" -C "$X" || stop "unpacking $SDK"
  cp -r "$X/${SDK%.tar.gz}"/menusim/. "$X/t/" || stop "the SDK has no menusim"
  TRX=$X/t bash "$W/scripts/s10_check.sh" all || stop "a check is red"
  echo "test: OK"
}
if [ "${1:-}" = test ]; then tests; else main "$@"; fi
