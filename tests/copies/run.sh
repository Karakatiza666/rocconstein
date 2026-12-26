#!/usr/bin/env bash
# The copy check (T1 of the perf-010 review): game state is updated in place. Build the case
# program (app.roc) for each target, run it, and compare its counts with bounds.txt
# (compare.py). Each case runs with 1,000 and 10,000 entities: after a warm-up, a turn makes no
# Roc allocation but the new box of the model, and both counts give the same numbers.
#
#   tests/copies/run.sh [x64] [wasm32]    (no argument: both)
#
# ROC, ZIG and NODE name the tools (default: tools/roc/roc, tools/zig/zig, node). KEEP=<dir>
# keeps the outputs. The mutants of this check: tests/copies/mutants.py.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)

tool() { if [ -x "$root/$1" ]; then echo "$root/$1"; else echo "$2"; fi; }
ROC=${ROC:-$(tool tools/roc/roc roc)}
ZIG=${ZIG:-$(tool tools/zig/zig zig)}
NODE=${NODE:-$(tool tools/node/bin/node node)}

work=$(mktemp -d)
targets=$here/platform/targets
trap 'rm -rf "$work" "$targets"' EXIT

host() { # <zig kind> <zig triple> <output> [flags]
	local kind=$1 triple=$2 out=$3
	shift 3
	mkdir -p "$(dirname "$out")"
	"$ZIG" "$kind" "$here/platform/host/host.zig" -target "$triple" -O ReleaseSafe -fstrip -fcompiler-rt "$@" \
		--cache-dir "$work/zig-cache" -femit-bin="$out"
}

# --opt=speed: the bars hold for speed builds (allocation counts differ in dev builds).
# -j1: nightly-2026-12-16 can segfault when its threads lower with --specialize=yes.
build() { # <roc target> <output>
	"$ROC" build -j1 --opt=speed --target="$1" --output="$2" "$here/app.roc" >"$work/build.log" 2>&1 ||
		{ cat "$work/build.log" >&2; return 1; }
	grep -q '^0 errors' "$work/build.log" || { cat "$work/build.log" >&2; return 1; }
}

status=0
[ $# -gt 0 ] || set -- x64 wasm32
for target in "$@"; do
	case $target in
	x64)
		host build-lib x86_64-linux-none "$targets/x64musl/libhost.a" -fPIC
		build x64musl "$work/copies-x64"
		"$work/copies-x64" >"$work/$target.txt"
		;;
	wasm32)
		host build-obj wasm32-freestanding "$targets/wasm32/host.wasm"
		build wasm32 "$work/copies.wasm"
		"$NODE" "$here/run.mjs" "$work/copies.wasm" >"$work/$target.txt"
		;;
	*)
		echo "unknown target $target" >&2
		exit 2
		;;
	esac
	[ -z "${KEEP:-}" ] || cp "$work/$target.txt" "$KEEP/$target.txt"
	python3 -I "$here/compare.py" "$target" "$here/bounds.txt" "$work/$target.txt" || status=1
done
exit $status
