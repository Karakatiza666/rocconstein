#!/usr/bin/env bash
# The rules of examples/banners with no picture: small fights (match/trials.roc), then a whole battle
# of two computers. A step of a battle makes no list (match/copies.roc). The hashes of the whole
# battle, its winner and its losses are those of match/golden.txt on each target.
#
#   tests/banners/match.sh [x64] [arm64] [wasm32]      (default: x64 wasm32)
#
# It needs the checkout of scripts/fetch-roc-boink.sh with a built `boink`, which makes the modules
# of the tables and of the figures. ROC, ZIG and NODE are those of tests/determinism/run.sh. After a
# change of the rules, look at the difference and copy the new words (KEEP=<dir>) to golden.txt.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
roc=${ROC:-$([ -x tools/roc/roc ] && echo "$root/tools/roc/roc" || command -v roc)}
# Two folders below the root, as examples/banners, so that the paths of the headers stay.
work=$root/.tmp/banners-match
rm -rf "$work"
mkdir -p "$work"
[ -n "${BUILT:-}" ] || .tmp/roc-boink/zig-out/bin/boink check --roc="$roc" examples/banners/app.roc > "$work/check.log" 2>&1 || { tail -40 "$work/check.log" >&2; exit 1; }
cp examples/banners/.boink/app/*.roc "$work"
rm "$work"/{app,checks,Banners}.roc
cp tests/banners/match/{app.roc,trials.roc,golden.txt} "$work"
"$roc" test "$work/trials.roc" || [ $? = 2 ]
[ $# -gt 0 ] || set -- x64 wasm32
mkdir -p "$work/cases/banners"
cp "$work"/*.roc tests/banners/match/bounds.txt "$work/cases/banners"
rm "$work"/cases/banners/{app,trials}.roc
cp tests/banners/match/copies.roc "$work/cases/banners/app.roc"
targets=()
for target in "$@"; do [ "$target" = arm64 ] || targets+=("$target"); done
[ ${#targets[@]} = 0 ] || CASES=$work/cases tests/copies/run.sh "${targets[@]}" banners
SCENE=$work tests/determinism/run.sh "$@"
