#!/usr/bin/env bash
# examples/overhead in headless Chromium with WebGPU (SwiftShader), with a mouse and with touches
# of one and two fingers (tests/overhead/overhead_web.mjs). Then the time of a pick of 10,000
# entities (pick.mjs).
# Usage: tests/overhead/run.sh [checkout] [folder for pictures]. The checkout is a roc-boink checkout
# whose web hosts are built (`zig build host`), with its tools/ (node, Playwright, Chromium). It
# defaults to .tmp/roc-boink; a given one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
mkdir -p .tmp/overhead .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" overhead
roc=${ROC:-$root/tools/roc/roc}
[ -d "$boink/platforms/web/targets/wasm32" ] || { echo "overhead: $boink has no built web host (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=$root/.tmp/cache
out=$(cd .tmp && "$roc" build -j1 --specialize=yes --opt=speed --target=wasm32 --wasm-stack-size=1048576 --output="$root/.tmp/overhead/overhead.wasm" ../examples/overhead/app.roc 2>&1) || true
built "$out" || { echo "$out" >&2; echo "overhead: the example did not build" >&2; exit 1; }
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
"$node" tests/overhead/overhead_web.mjs "$boink" .tmp/overhead/overhead.wasm "${2:-}"
# The copy check of the view tools also builds the host that the pick runs on.
NODE=$node ROC=$roc ZIG=${ZIG:-$boink/tools/zig/zig} tests/copies/run.sh wasm32 view
out=$("$roc" build -j1 --opt=speed --target=wasm32 --output="$root/.tmp/overhead/pick.wasm" tests/overhead/pick/app.roc 2>&1) || true
built "$out" || { echo "$out" >&2; echo "overhead: the pick did not build" >&2; exit 1; }
"$node" tests/overhead/pick.mjs .tmp/overhead/pick.wasm
