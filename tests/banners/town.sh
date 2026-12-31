#!/usr/bin/env bash
# The town of examples/banners with no picture: its rules in small cases (town/trials.roc), then a
# plan from 18 peasants to the second era, with equal words on every target (town/golden.txt).
#
#   tests/banners/town.sh [x64] [arm64] [wasm32]      (default: x64 wasm32)
#   tests/banners/town.sh bench                       (the time of a step in wasm)
#
# A step of a large town makes no list (town/copies.roc).
#
# It needs the program `rocl` of the checkout of scripts/fetch-roc-boink.sh. ROC, ZIG and NODE are
# those of tests/determinism/run.sh.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
roc=${ROC:-$([ -x "$root/tools/roc/roc" ] && echo "$root/tools/roc/roc" || command -v roc)}
# Two folders below the root, as examples/banners, so that the paths of the headers stay.
work=$root/.tmp/banners-town
rm -rf "$work"
mkdir -p "$work"
cp "$root"/examples/banners/{Deed,Work,Town,Stats,Rule,Land,Going,Ground,Nation,Soil}.roc "$root"/examples/banners/{Rules,Nations,Heath}.rocl "$work"
cp "$root"/tests/banners/town/*.roc "$work"

# `roc build` ends with code 2 when there are only warnings.
"$roc" build --opt=dev "$root/.tmp/roc-boink/programs/rocl/main.roc" --output="$work/rocl" || [ $? = 2 ]
(cd "$work" && for file in Rules Nations Heath; do
	./rocl check --roc "$roc" "$file.rocl"
	cp ".boink/rocl/$file.roc" .
done)
"$roc" test "$work/trials.roc" || [ $? = 2 ]

if [ "${1:-}" = bench ]; then
	zig=${ZIG:-$([ -x "$root/tools/zig/zig" ] && echo "$root/tools/zig/zig" || command -v zig)}
	node=${NODE:-$([ -x "$root/tools/node/bin/node" ] && echo "$root/tools/node/bin/node" || command -v node)}
	targets=$root/tests/determinism/platform/targets/wasm32
	mkdir -p "$targets"
	"$zig" build-obj "$root/tests/determinism/platform/host/host.zig" -target wasm32-freestanding -O ReleaseSafe -fstrip -fcompiler-rt -femit-bin="$work/host.wasm"
	cp "$work/host.wasm" "$targets/host.wasm"
	"$roc" build -j1 --opt=speed --target=wasm32 --output="$work/bench.wasm" "$work/bench.roc" || [ $? = 2 ]
	"$node" "$root/tests/banners/town/bench.mjs" "$work/bench.wasm"
	exit 0
fi

mkdir -p "$work/cases/banners-town"
cp "$work"/*.roc "$root/tests/banners/town/bounds.txt" "$work/cases/banners-town"
rm "$work"/cases/banners-town/{app,trials,bench}.roc
cp "$root/tests/banners/town/copies.roc" "$work/cases/banners-town/app.roc"
rm "$work/copies.roc"
cp "$root/tests/banners/town/golden.txt" "$work" 2>/dev/null || touch "$work/golden.txt"
[ $# -gt 0 ] || set -- x64 wasm32
targets=()
for target in "$@"; do [ "$target" = arm64 ] || targets+=("$target"); done
[ ${#targets[@]} = 0 ] || CASES=$work/cases "$root/tests/copies/run.sh" "${targets[@]}" banners-town
SCENE=$work "$root/tests/determinism/run.sh" "$@"
