#!/usr/bin/env bash
# The figures of a crowd against `Models.actors` in the same poses, in headless
# Chromium with WebGPU (SwiftShader): the pixel checks of web.mjs on app.roc.
# Usage: tests/troops/run.sh [checkout]. The checkout is a roc-boink checkout with a built boink, web
# host and plugin host (`zig build host`) and its tools/ (node, Playwright, Chromium). It defaults to
# .tmp/roc-boink; a given one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
mkdir -p .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" troops
roc=${ROC:-$root/tools/roc/roc}
tool=$boink/zig-out/bin/boink
[ -d "$boink/platforms/web/targets/wasm32" ] && [ -x "$tool" ] || { echo "troops: $boink has no built web host and boink (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}
python3 -B -I examples/banners/make/figures.py tests/troops/art > /dev/null
out=$("$tool" build --roc="$roc" -j1 --opt=speed --target=wasm32 tests/troops/app.roc 2>&1) || true
built "$out" || { echo "$out" >&2; echo "troops: tests/troops/app.roc did not build" >&2; exit 1; }
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
timeout 500 "$node" tests/troops/web.mjs "$boink" tests/troops/dist
