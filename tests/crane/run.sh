#!/usr/bin/env bash
# examples/crane in headless Chromium with WebGPU (SwiftShader): the checks of web.mjs.
# Usage: tests/crane/run.sh [checkout]. The checkout is a roc-boink checkout with a built boink and
# web host (`zig build host`) and its tools/ (node, Playwright, Chromium). It defaults to
# .tmp/roc-boink; a given one is linked there. SHOTS=<folder> keeps screenshots.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
mkdir -p .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" crane
roc=${ROC:-$root/tools/roc/roc}
tool=$boink/zig-out/bin/boink
[ -d "$boink/platforms/web/targets/wasm32" ] && [ -x "$tool" ] || { echo "crane: $boink has no built web host and boink (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}

out=$("$tool" build --roc="$roc" -j1 --opt=speed --target=wasm32 examples/crane/app.roc 2>&1) || true
built "$out" || { echo "$out" >&2; echo "crane: examples/crane did not build" >&2; exit 1; }

export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
timeout 500 "$node" tests/crane/web.mjs "$boink" examples/crane/dist ${SHOTS:+"$SHOTS"}
