#!/usr/bin/env bash
# The checks of `areas`: faults of constants at their line, equal bits on x64 and wasm32, no
# allocation in a query, the time of 10,000 `at`, examples/depot builds, and the picture of a road.
# Usage: tests/areas/run.sh [checkout]. The checkout is a roc-boink checkout with built boink, for
# the example and for the errors of a wrong `.rocl` file. Without one these are skipped.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
mkdir -p .tmp/areas .tmp/cache
export XDG_CACHE_HOME=$root/.tmp/cache
tool() { if [ -x "$root/$1" ]; then echo "$root/$1"; else echo "$2"; fi; }
export ROC=${ROC:-$(tool tools/roc/roc roc)} ZIG=${ZIG:-$(tool tools/zig/zig zig)} NODE=${NODE:-$(tool tools/node/bin/node node)}
python3 -I tests/areas/faults.py "$ROC"
SCENE=tests/areas tests/determinism/run.sh x64 wasm32
SCENE=tests/areas/save tests/determinism/run.sh x64 wasm32
# The copy check also builds the host that the time is taken on.
tests/copies/run.sh wasm32 areas
out=$("$ROC" build -j1 --opt=speed --target=wasm32 --output="$root/.tmp/areas/speed.wasm" tests/areas/speed/app.roc 2>&1) || true
built "$out" || { echo "$out" >&2; echo "areas: the program of the time did not build" >&2; exit 1; }
"$NODE" tests/areas/speed.mjs .tmp/areas/speed.wasm
if [ -n "${1:-}" ]; then
	. tests/checkout.sh
	checkout "$1" areas
	out=$(cd examples/depot && "$boink/zig-out/bin/boink" build --roc="$ROC" 2>&1) || true
	built "$out" || { echo "$out" >&2; echo "areas: examples/depot did not build" >&2; exit 1; }
	echo "PASS areas: examples/depot builds"
	python3 -I tests/areas/rocl.py "$boink/zig-out/bin/boink" "$ROC"
	# The ground of the picture at three zooms (tests/areas/road/run.sh also checks DVUI and Blitz).
	tests/areas/road/run.sh "$1" web
fi
