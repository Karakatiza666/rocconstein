#!/usr/bin/env bash
# examples/drove in headless Chromium with WebGPU: the checks and the times of web.mjs.
# Usage: [GPU=hw] [FLAGS="3 1700 215 255 190"] tests/drove/web.sh [checkout]. GPU=hw takes the graphics card and prints
# the times. The checkout is as in tests/muster/run.sh.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
mkdir -p .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" drove
roc=${ROC:-$root/tools/roc/roc}
tool=$boink/zig-out/bin/boink
[ -d "$boink/platforms/web/targets/wasm32" ] && [ -x "$tool" ] || { echo "drove: $boink has no built web host and boink (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}
if [ -z "${BUILT:-}" ]; then
	out=$("$tool" build --roc="$roc" -j1 --opt=speed --target=wasm32 examples/drove/app.roc 2>&1) || true
	built "$out" || { echo "$out" >&2; echo "drove: examples/drove/app.roc did not build" >&2; exit 1; }
fi
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
timeout 500 "$node" tests/drove/web.mjs "$boink" examples/drove/dist
