#!/usr/bin/env bash
# The CPU world gives the same bits on every target: build the scene program (app.roc) for
# each target, run it, and compare its words with golden.txt.
#
#   tests/determinism/run.sh [x64] [arm64] [wasm32]    (no argument: all three)
#
# SCENE=<dir> runs the program and golden.txt of another folder on this platform (tests/navgrid).
# OPT=size builds for size, not speed. OPT=dev SPECIALIZE=yes is the reference for a new golden.txt: nightly-2026-12-28 can
# compute wrong values with speed and size (a list that a name still holds changes).
# ROC, ZIG and NODE name the tools (default: tools/roc/roc, tools/zig/zig, node).
# arm64 runs under qemu-aarch64 on a host that is not aarch64. A change of the scene or of
# the world's results: run x64, look at the difference, then copy the new words to golden.txt
# (KEEP=<dir> keeps the outputs).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
scene=$(cd "${SCENE:-$here}" && pwd)

tool() { if [ -x "$root/$1" ]; then echo "$root/$1"; else echo "$2"; fi; }
ROC=${ROC:-$(tool tools/roc/roc roc)}
ZIG=${ZIG:-$(tool tools/zig/zig zig)}
NODE=${NODE:-$(tool tools/node/bin/node node)}

work=$(mktemp -d)
targets=$here/platform/targets
trap 'rm -rf "$work"' EXIT

# The hosts stay in platform/targets (ignored by git), because runs at the same time share them.
host() { # <zig kind> <zig triple> <output> [flags]
	local kind=$1 triple=$2 out=$3
	shift 3
	[ ! "$out" -nt "$here/platform/host/host.zig" ] || return 0
	mkdir -p "$(dirname "$out")" "$work/$triple"
	"$ZIG" "$kind" "$here/platform/host/host.zig" -target "$triple" -O ReleaseSafe -fstrip -fcompiler-rt "$@" \
		--cache-dir "$work/zig-cache" -femit-bin="$work/$triple/$(basename "$out")"
	cp "$work/$triple/$(basename "$out")" "$out.$$"
	mv "$out.$$" "$out"
}

# -j1: nightly-2026-12-16 can segfault when its threads lower with --specialize=yes.
build() { # <roc target> <output>
	# roc exits with a non-zero code on warnings, so the error count decides.
	"$ROC" build -j1 --opt="${OPT:-speed}" ${SPECIALIZE:+--specialize="$SPECIALIZE"} --target="$1" --output="$2" "$scene/app.roc" >"$work/build.log" 2>&1 || true
	grep -q '^0 errors' "$work/build.log" || { cat "$work/build.log" >&2; return 1; }
}

status=0
[ $# -gt 0 ] || set -- x64 arm64 wasm32
for target in "$@"; do
	case $target in
	x64)
		host build-lib x86_64-linux-none "$targets/x64musl/libhost.a" -fPIC
		build x64musl "$work/det-x64"
		"$work/det-x64" >"$work/$target.txt"
		;;
	arm64)
		host build-lib aarch64-linux-none "$targets/arm64musl/libhost.a" -fPIC
		build arm64musl "$work/det-arm64"
		run=()
		[ "$(uname -m)" = aarch64 ] || run=(qemu-aarch64)
		"${run[@]}" "$work/det-arm64" >"$work/$target.txt"
		;;
	wasm32)
		host build-obj wasm32-freestanding "$targets/wasm32/host.wasm"
		build wasm32 "$work/det.wasm"
		"$NODE" "$here/run.mjs" "$work/det.wasm" >"$work/$target.txt"
		;;
	*)
		echo "unknown target $target" >&2
		exit 2
		;;
	esac
	[ -z "${KEEP:-}" ] || cp "$work/$target.txt" "$KEEP/$target.txt"
	if [ ! -s "$scene/golden.txt" ] || [ ! -s "$work/$target.txt" ]; then
		echo "$target: no words to compare: $(wc -l < "$work/$target.txt") from the program, $(cat "$scene/golden.txt" 2>/dev/null | wc -l) in $scene/golden.txt"
		status=1
	elif [ "$scene" = "$here" ]; then
		python3 -I "$here/compare.py" "$target" "$scene/golden.txt" "$work/$target.txt" || status=1
	elif cmp -s "$scene/golden.txt" "$work/$target.txt"; then
		echo "$target: the words equal $scene/golden.txt"
	else
		echo "$target: DIFFERS from $scene/golden.txt"
		diff "$scene/golden.txt" "$work/$target.txt" || true
		status=1
	fi
done
exit $status
