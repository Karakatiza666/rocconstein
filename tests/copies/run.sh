#!/usr/bin/env bash
# The copy check: a turn updates the game state in place. Each package has a folder in cases/
# with a case program (app.roc) and its bounds (bounds.txt). For each target, build the program,
# run it, and compare its counts with the bounds (compare.py). Each case runs with 1,000 and
# 10,000 entities: after a warm-up, a turn makes no more Roc allocations than its bound, less the
# new box of the model, and both counts give the same numbers.
#
#   tests/copies/run.sh [x64] [wasm32] [PACKAGE...]    (no target: both. no package: all)
#
# A folder can have refused/*.roc: programs that `roc check` must refuse. The first line of each
# is "# refused: TEXT", and the messages of the compiler must have TEXT.
#
# ROC, ZIG and NODE name the tools (default: tools/roc/roc, tools/zig/zig, node). KEEP=<dir>
# keeps the outputs. CASES=<dir> has the cases of another folder (tests/banners/match.sh). The mutants of this check: tests/copies/mutants.py.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
cases=$(cd "${CASES:-$here/cases}" && pwd)

tool() { if [ -x "$root/$1" ]; then echo "$root/$1"; else echo "$2"; fi; }
ROC=${ROC:-$(tool tools/roc/roc roc)}
ZIG=${ZIG:-$(tool tools/zig/zig zig)}
NODE=${NODE:-$(tool tools/node/bin/node node)}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The hosts stay in platform/targets (ignored by git), because runs at the same time share them.
host() { # <zig kind> <zig triple> <output> [flags]
	local kind=$1 triple=$2 out=$here/platform/targets/$3 name
	name=$(basename "$out")
	shift 3
	[ ! "$out" -nt "$here/platform/host/host.zig" ] || return 0
	mkdir -p "$(dirname "$out")" "$work/$triple"
	"$ZIG" "$kind" "$here/platform/host/host.zig" -target "$triple" -O ReleaseSafe -fstrip -fcompiler-rt "$@" \
		--cache-dir "$work/zig-cache" -femit-bin="$work/$triple/$name"
	cp "$work/$triple/$name" "$out.$$"
	mv "$out.$$" "$out"
}

# --opt=speed: the bounds hold for speed builds (allocation counts differ in dev builds).
# -j1: nightly-2026-12-16 can segfault when its threads lower with --specialize=yes.
# roc exits with a non-zero code on warnings, so the error count decides.
build() { # <roc target> <output> <app>
	rm -f "$2"
	"$ROC" build -j1 --opt=speed --target="$1" --output="$2" "$3" >"$work/build.log" 2>&1 || true
	if [ ! -f "$2" ] || grep -qE '[1-9][0-9]* errors?\b' "$work/build.log"; then
		cat "$work/build.log" >&2
		return 1
	fi
}

counts() { # <target> <package>
	local app=$cases/$2/app.roc out=$work/$2-$1.txt
	case $1 in
	x64)
		build x64musl "$work/$2-x64" "$app" && "$work/$2-x64" >"$out"
		;;
	wasm32)
		build wasm32 "$work/$2.wasm" "$app" && "$NODE" "$here/run.mjs" "$work/$2.wasm" >"$out"
		;;
	esac
}

refused() { # <package>
	local file text
	for file in "$cases/$1/refused/"*.roc; do
		[ -f "$file" ] || continue
		text=$(sed -n '1s/^# refused: //p' "$file")
		"$ROC" check "$file" >"$work/refused.log" 2>&1 || true
		if [ -n "$text" ] && grep -qF -- "$text" "$work/refused.log"; then
			echo "PASS copies $1: refused $(basename "$file")"
		else
			echo "FAIL copies $1: $(basename "$file") is not refused with \"$text\""
			cat "$work/refused.log"
			return 1
		fi
	done
}

targets=() packages=()
for arg in "$@"; do
	case $arg in
	x64 | wasm32) targets+=("$arg") ;;
	*)
		[ -f "$cases/$arg/app.roc" ] || { echo "unknown target or package $arg" >&2; exit 2; }
		packages+=("$arg")
		;;
	esac
done
[ ${#targets[@]} -gt 0 ] || targets=(x64 wasm32)
if [ ${#packages[@]} -eq 0 ]; then
	for app in "$cases"/*/app.roc; do packages+=("$(basename "$(dirname "$app")")"); done
fi

status=0
for package in "${packages[@]}"; do
	refused "$package" || status=1
done
for target in "${targets[@]}"; do
	case $target in
	x64) host build-lib x86_64-linux-none x64musl/libhost.a -fPIC ;;
	wasm32) host build-obj wasm32-freestanding wasm32/host.wasm ;;
	esac
	for package in "${packages[@]}"; do
		if ! counts "$target" "$package"; then
			echo "FAIL copies $package $target: the case program does not build or run"
			status=1
			continue
		fi
		[ -z "${KEEP:-}" ] || cp "$work/$package-$target.txt" "$KEEP/"
		python3 -I "$here/compare.py" "$package $target" "$cases/$package/bounds.txt" "$work/$package-$target.txt" || status=1
	done
done
exit $status
