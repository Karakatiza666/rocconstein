#!/usr/bin/env bash
# examples/sparks in headless Chromium (WebGPU on SwiftShader), on a check build of the roc-boink
# web host (tests/sparks/sparks_web.mjs): the particles move and draw on the GPU, a frame makes at
# most 2 allocations, and the command list keeps its place. Before it, tests/sparks/steps_web.mjs:
# several steps in one turn give the same sparks as one step in each turn.
# Usage: tests/sparks/run.sh [checkout] [frames]. The checkout is a roc-boink checkout of the
# commit in .roc-boink-version whose web hosts are built (`zig build host`), with its tools/ (node,
# Playwright, Chromium). It defaults to .tmp/roc-boink; a given one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
boink=${1:-.tmp/roc-boink}
frames=${2:-600}
mkdir -p .tmp/sparks .tmp/cache
. tests/checkout.sh
checkout "$boink" sparks
roc=${ROC:-$root/tools/roc/roc}
[ -d "$boink/platforms/web/targets/wasm32" ] || { echo "sparks: $boink has no built web host (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=$root/.tmp/cache
# The checks build a copy with 2,048 sparks: the counts of the example are for a hardware GPU.
# steps_web.mjs needs a second copy that can run 5 steps in a turn. The allocations are counted
# with the steps of the example.
trap 'rm -f examples/sparks/ci.roc' EXIT
build() {
	sed -e 's/Particles.config(8192, /Particles.config(2048, /' -e 's/^\tcount: 48,$/\tcount: 8,/' -e "s/^\tmax_steps: 4,\$/\tmax_steps: $1,/" examples/sparks/app.roc > examples/sparks/ci.roc
	grep -q "max_steps: $1,\$" examples/sparks/ci.roc || { echo "sparks: the copy has no max_steps: $1" >&2; exit 1; }
	# -j1: nightly-2026-12-16 can segfault when its threads lower with --specialize=yes.
	out=$(cd .tmp && "$roc" build -j1 --specialize=yes --opt=speed --target=wasm32 --wasm-stack-size=1048576 --no-cache --output="$root/.tmp/sparks/$2.wasm" ../examples/sparks/ci.roc 2>&1) || true
	grep -q '^0 errors and 0 warnings' <<< "$out" || { echo "$out" >&2; echo "sparks: the example did not build" >&2; exit 1; }
}
build 5 steps
build 4 sparks
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
"$node" tests/sparks/steps_web.mjs "$boink" .tmp/sparks/steps.wasm
"$node" tests/sparks/sparks_web.mjs "$boink" .tmp/sparks/sparks.wasm "$frames"
