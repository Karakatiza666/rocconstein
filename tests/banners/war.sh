#!/usr/bin/env bash
# The war of examples/banners with no picture: a battle and two towns in one world, and the
# computer that rules a side. Small cases (war/trials.roc), then a whole match of two hard
# computers with the hashes and the result of war/golden.txt on each target. A step of a large war
# makes no list (war/copies.roc).
#
#   tests/banners/war.sh [x64] [arm64] [wasm32]      (default: x64 wasm32)
#   tests/banners/war.sh bench                       (the time of a step in wasm)
#   tests/banners/war.sh matches [seeds]             (who wins: 4 matches for each of 20 seeds)
#   tests/banners/war.sh long [x64] [arm64] [wasm32] (20 minutes over `lockstep`, war/long.roc)
#
# It needs the checkout of scripts/fetch-roc-boink.sh with a built `boink`, which makes the modules
# of the tables and of the figures. ROC, ZIG and NODE are those of tests/determinism/run.sh. After a
# change of the rules or of a plan, run `matches`, then copy the new words (KEEP=<dir>) to
# golden.txt.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
roc=${ROC:-$([ -x tools/roc/roc ] && echo "$root/tools/roc/roc" || command -v roc)}
# Two folders below the root, as examples/banners, so that the paths of the headers stay.
work=$root/.tmp/banners-war-test
rm -rf "$work"
mkdir -p "$work"
[ -n "${BUILT:-}" ] || .tmp/roc-boink/zig-out/bin/boink check --roc="$roc" examples/banners/app.roc > "$work/check.log" 2>&1 || { tail -40 "$work/check.log" >&2; exit 1; }
cp examples/banners/.boink/app/*.roc "$work"
# The program with a picture need not import all of these.
cp examples/banners/{War,Rival,Town,Deed,Work,Guns,Records,Online}.roc "$work"
rm -f "$work"/{app,checks,Banners}.roc
cp tests/banners/war/*.roc "$work"
cp tests/banners/war/golden.txt "$work" 2>/dev/null || touch "$work/golden.txt"
build() { # <roc target> <output> <program>
	# `roc build` ends with code 2 when there are only warnings.
	"$roc" build -j1 --opt=speed --target="$1" --output="$2" "$3" > "$work/build.log" 2>&1 || true
	grep -q '^0 errors' "$work/build.log" || { cat "$work/build.log" >&2; return 1; }
}

case ${1:-} in
bench)
	zig=${ZIG:-$([ -x tools/zig/zig ] && echo "$root/tools/zig/zig" || command -v zig)}
	node=${NODE:-$([ -x tools/node/bin/node ] && echo "$root/tools/node/bin/node" || command -v node)}
	targets=$root/tests/determinism/platform/targets/wasm32
	mkdir -p "$targets"
	"$zig" build-obj tests/determinism/platform/host/host.zig -target wasm32-freestanding -O ReleaseSafe -fstrip -fcompiler-rt -femit-bin="$work/host.wasm"
	cp "$work/host.wasm" "$targets/host.wasm"
	build wasm32 "$work/bench.wasm" "$work/bench.roc"
	"$node" tests/banners/war/bench.mjs "$work/bench.wasm"
	exit 0
	;;
long)
	shift
	scene=$root/.tmp/banners-war-long
	rm -rf "$scene"
	mkdir -p "$scene"
	cp "$work"/*.roc "$scene"
	cp "$work/long.roc" "$scene/app.roc"
	cp tests/banners/war/long.txt "$scene/golden.txt" 2>/dev/null || touch "$scene/golden.txt"
	SCENE=$scene tests/determinism/run.sh "$@"
	exit
	;;
matches)
	# The host of the determinism platform for x64 is that of the last run of run.sh.
	build x64musl "$work/war" "$work/app.roc"
	seq 0 $((${2:-20} * 4 - 1)) | xargs -P "${JOBS:-4}" -I{} python3 tests/banners/war/matches.py one "$work/war" {} > "$work/matches.txt"
	python3 tests/banners/war/matches.py sum "$work/matches.txt"
	exit
	;;
esac

"$roc" test "$work/trials.roc" || [ $? = 2 ]
"$roc" test "$work/online.roc" || [ $? = 2 ]
[ $# -gt 0 ] || set -- x64 wasm32
mkdir -p "$work/cases/war"
cp "$work"/*.roc tests/banners/war/bounds.txt "$work/cases/war"
rm "$work"/cases/war/{app,trials,online,long,bench,copies,Table,Records,Online}.roc
cp tests/banners/war/copies.roc "$work/cases/war/app.roc"
rm "$work/copies.roc"
targets=()
for target in "$@"; do [ "$target" = arm64 ] || targets+=("$target"); done
[ ${#targets[@]} = 0 ] || CASES=$work/cases tests/copies/run.sh "${targets[@]}" war
SCENE=$work tests/determinism/run.sh "$@"
