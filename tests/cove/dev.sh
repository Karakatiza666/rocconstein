#!/usr/bin/env bash
# A copy of examples/cove under `boink dev` in headless Chromium with WebGPU: saves of a texture, and of
# a broken file (dev.mjs has the table).
# Usage: tests/cove/dev.sh [checkout]. The checkout is a roc-boink checkout with `zig build host boink
# plugin-host` and its tools/. It defaults to .tmp/roc-boink; a given one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
mkdir -p .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" cove-dev
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}
app=.tmp/cove-dev
rm -rf "$app"
cp -R examples/cove "$app"
rm -rf "$app/.boink" "$app/dist"
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
timeout 900 "$node" tests/cove/dev.mjs "$boink" "${ROC:-$root/tools/roc/roc}" "$app"
