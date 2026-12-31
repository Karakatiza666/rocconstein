#!/usr/bin/env bash
# examples/muster in headless Chromium with WebGPU: the checks and the times of web.mjs.
# Usage: [GPU=hw] [FLAGS="10000 6000 middle"] tests/muster/run.sh [checkout]. GPU=hw takes the graphics card and
# prints the times of its passes. The checkout is a roc-boink checkout with a built boink, web host and plugin
# host (`zig build host`) and its tools/ (node, Playwright, Chromium). It defaults to .tmp/roc-boink; a given
# one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
mkdir -p .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" muster
roc=${ROC:-$root/tools/roc/roc}
tool=$boink/zig-out/bin/boink
[ -d "$boink/platforms/web/targets/wasm32" ] && [ -x "$tool" ] || { echo "muster: $boink has no built web host and boink (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}
python3 -B -I examples/banners/make/figures.py examples/muster/art > /dev/null
if [ -z "${BUILT:-}" ]; then
	out=$("$tool" build --roc="$roc" -j1 --opt=speed --target=wasm32 examples/muster/app.roc 2>&1) || true
	built "$out" || { echo "$out" >&2; echo "muster: examples/muster/app.roc did not build" >&2; exit 1; }
fi
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
timeout 500 "$node" tests/muster/web.mjs "$boink" examples/muster/dist
