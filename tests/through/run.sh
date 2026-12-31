#!/usr/bin/env bash
# Light through a leaf, wax and skin: the pixel checks of web.mjs on app.roc, in headless Chromium with WebGPU
# (SwiftShader). SHOTS=FOLDER also writes the pictures there.
# Usage: tests/through/run.sh [checkout]. The checkout is a roc-boink checkout with a built boink, web
# host and plugin host (`zig build host`) and its tools/ (node, Playwright, Chromium). It defaults to
# .tmp/roc-boink; a given one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
mkdir -p .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" through
roc=${ROC:-$root/tools/roc/roc}
tool=$boink/zig-out/bin/boink
[ -d "$boink/platforms/web/targets/wasm32" ] && [ -x "$tool" ] || { echo "through: $boink has no built web host and boink (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}
python3 -B -I tests/through/make.py tests/through/art > /dev/null
out=$("$tool" build --roc="$roc" -j1 --opt=speed --target=wasm32 tests/through/app.roc 2>&1) || true
built "$out" || { echo "$out" >&2; echo "through: tests/through/app.roc did not build" >&2; exit 1; }
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
timeout 500 "$node" tests/through/web.mjs "$boink" tests/through/dist
