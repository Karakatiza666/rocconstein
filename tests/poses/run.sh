#!/usr/bin/env bash
# Actors of two stores in one turn, with a `Models.draw` for each store and with one for both, in
# headless Chromium with WebGPU (SwiftShader): the pixel checks of web.mjs on app.roc.
# Usage: tests/poses/run.sh [checkout]. The checkout is a roc-boink checkout with a built boink, web
# host and plugin host (`zig build host`) and its tools/ (node, Playwright, Chromium). It defaults to
# .tmp/roc-boink; a given one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
mkdir -p .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" poses
roc=${ROC:-$root/tools/roc/roc}
tool=$boink/zig-out/bin/boink
[ -d "$boink/platforms/web/targets/wasm32" ] && [ -x "$tool" ] || { echo "poses: $boink has no built web host and boink (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}
out=$("$tool" build --roc="$roc" -j1 --opt=speed --target=wasm32 tests/poses/app.roc 2>&1) || true
grep -q '^0 errors and 0 warnings' <<< "$out" || { echo "$out" >&2; echo "poses: tests/poses/app.roc did not build" >&2; exit 1; }
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
timeout 500 "$node" tests/poses/web.mjs "$boink" tests/poses/dist
