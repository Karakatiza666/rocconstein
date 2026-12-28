#!/usr/bin/env bash
# examples/cove/town: its steps in `boink test` (checks.roc), then the pixel checks of web.mjs in
# headless Chromium with WebGPU on walls.roc and on the built town. GPU=hw draws with the GPU of
# the machine, and then the frame rate counts.
# Usage: examples/cove/town/run.sh [checkout]. The checkout is a roc-boink checkout with a built
# boink and web host (`zig build host boink`) and its tools/. It defaults to .tmp/roc-boink.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$root"
mkdir -p .tmp/town .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" town
roc=${ROC:-$root/tools/roc/roc}
tool=$boink/zig-out/bin/boink
[ -d "$boink/platforms/web/targets/wasm32" ] && [ -x "$tool" ] || { echo "town: $boink has no built web host and boink (zig build host boink)" >&2; exit 2; }
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}

"$tool" test --roc="$roc" -j1 --no-cache examples/cove/town/checks.roc

# Both apps build to the folder dist, one after the other.
for app in walls app; do
	out=$("$tool" build --roc="$roc" -j1 --opt=speed --target=wasm32 "examples/cove/town/$app.roc" 2>&1) || true
	grep -q '^0 errors and 0 warnings' <<< "$out" || { echo "$out" >&2; echo "town: $app.roc did not build" >&2; exit 1; }
	rm -rf ".tmp/town/$app"
	cp -r examples/cove/town/dist ".tmp/town/$app"
done

export BOINK=$boink PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="${PLAYWRIGHT_BROWSERS_PATH:-$boink/tools/ms-playwright}"
timeout 1200 "$node" examples/cove/town/web.mjs .tmp/town/walls .tmp/town/app .tmp/town
