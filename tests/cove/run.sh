#!/usr/bin/env bash
# examples/cove, a 3D game on `Kit` with baked packs: its steps in `boink test` (checks.roc: the
# steps, the raft, the crates and the ropes), then the pixel checks of web.mjs in headless Chromium
# with WebGPU (SwiftShader), on the scene of app.roc and on the built game.
# Usage: tests/cove/run.sh [checkout]. The checkout is a roc-boink checkout with a built boink and
# web host (`zig build host`) and its tools/ (node, Playwright, Chromium). It defaults to
# .tmp/roc-boink; a given one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
mkdir -p .tmp/cove .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" cove
roc=${ROC:-$root/tools/roc/roc}
tool=$boink/zig-out/bin/boink
[ -d "$boink/platforms/web/targets/wasm32" ] && [ -x "$tool" ] || { echo "cove: $boink has no built web host and boink (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}

"$tool" test --roc="$roc" -j1 --no-cache examples/cove/checks.roc

# -j1: nightly-2026-12-16 can segfault when its threads lower with --specialize=yes.
built() { grep -q '^0 errors and 0 warnings' <<< "$1" || { echo "$1" >&2; echo "cove: $2 did not build" >&2; exit 1; }; }
out=$(cd .tmp && "$roc" build -j1 --specialize=yes --opt=speed --target=wasm32 --wasm-stack-size=1048576 --no-cache --output="$root/.tmp/cove/scene.wasm" ../tests/cove/app.roc 2>&1) || true
built "$out" tests/cove/app.roc
out=$("$tool" build --roc="$roc" -j1 --opt=speed --target=wasm32 examples/cove/app.roc 2>&1) || true
built "$out" examples/cove

export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
timeout 500 "$node" tests/cove/web.mjs "$boink" .tmp/cove/scene.wasm examples/cove/dist
