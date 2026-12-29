#!/usr/bin/env bash
# examples/trek, a walk over land that comes in cells:
# - its steps with cells that come at once, late and not at all (examples/trek/checks.roc),
# - the allocations of a step and of a turn (copies.roc),
# - the 2 km of app.roc in headless Chromium with WebGPU (web.mjs). GPU=hw takes the GPU of the
#   machine in place of SwiftShader, and only then the frame times are checked. SHOTS names the
#   folder of the pictures,
# - a tape of the walk, played on a new page (tape.mjs).
# Usage: tests/trek/run.sh [checkout] [part]. The part `steps` is the first two and the build of the
# test app, and `page` is the last two, on that build. Without it, both run. The checkout is a roc-boink checkout with a built boink and
# web host (`zig build host`) and its tools/ (node, Playwright, Chromium). It defaults to
# .tmp/roc-boink; a given one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
mkdir -p .tmp/trek .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" trek
roc=${ROC:-$root/tools/roc/roc}
tool=$boink/zig-out/bin/boink
[ -d "$boink/platforms/web/targets/wasm32" ] && [ -x "$tool" ] || { echo "trek: $boink has no built web host and boink (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}

if [ "${2:-}" != page ]; then
"$tool" test --roc="$roc" -j1 --no-cache examples/trek/checks.roc

# The test app takes the place of the app of the game, in a copy of it at the same depth.
rm -rf .tmp/trek-app
mkdir -p .tmp/trek-app
tar -C examples/trek --exclude=dist --exclude=.boink --exclude=checks.roc -cf - . | tar -C .tmp/trek-app -xf -
cp tests/trek/app.roc .tmp/trek-app/app.roc
# -j1: nightly-2026-12-16 can segfault when its threads lower with --specialize=yes.
out=$("$tool" build --roc="$roc" -j1 --opt=speed --target=wasm32 .tmp/trek-app/app.roc 2>&1) || true
grep -q '^0 errors and 0 warnings' <<< "$out" || { echo "$out" >&2; echo "trek: tests/trek/app.roc did not build" >&2; exit 1; }

# The host of the copy check of roc-boink comes with a run of one of its cases.
CASES=none SUITE=kit "$boink/tests/copies/run.sh" "$roc" x64 > .tmp/trek/copies.log 2>&1 || { cat .tmp/trek/copies.log >&2; exit 1; }
cp tests/trek/{copies,Fake}.roc .tmp/trek-app/.boink/app/
"$roc" build -j1 --opt=speed --specialize=yes --target=x64musl --output=.tmp/trek/copies .tmp/trek-app/.boink/app/copies.roc > .tmp/trek/copies.log 2>&1 || { cat .tmp/trek/copies.log >&2; exit 1; }
.tmp/trek/copies > .tmp/trek/copies.txt
python3 -I tests/copies/compare.py "trek x64" tests/trek/bounds.txt .tmp/trek/copies.txt
fi
[ "${2:-}" != steps ] || exit 0

export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
export BOINK=$boink
timeout 5000 "$node" tests/trek/web.mjs .tmp/trek-app/dist
timeout 2000 "$node" tests/trek/tape.mjs .tmp/trek-app/dist
