#!/usr/bin/env bash
# The 2D game on `Kit` in headless Chromium: the texts of a book against the 2D canvas of the
# browser (words.mjs), sounds on their sample (sounds.mjs), and examples/dots played with a keyboard
# and a simulated gamepad (game.mjs), for 60 s with 1,000 moving sprites. Before them, the step of
# the game in the copy check (copies.roc).
# Usage: tests/dots/run.sh [checkout] [seconds]. The checkout is a roc-boink checkout with built web
# hosts and boink (`zig build host boink`), with its tools/. It defaults to .tmp/roc-boink; a given
# one is linked there. GPU=hw draws with the GPU of the machine, and then the frame rate counts.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
seconds=${2:-60}
mkdir -p .tmp/cache .tmp/dots
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" dots
export ROC=${ROC:-$root/tools/roc/roc} BOINK=$boink
export XDG_CACHE_HOME=$root/.tmp/cache
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="${PLAYWRIGHT_BROWSERS_PATH:-$boink/tools/ms-playwright}"
for app in tests/dots/words tests/dots/sounds examples/dots; do
	out=$(cd "$app" && "$boink/zig-out/bin/boink" build --roc="$ROC" 2>&1) || true
	built "$out" || { echo "$out" >&2; echo "dots: $app did not build" >&2; exit 1; }
	wasm=$(echo "$app"/dist/_boink/app.*.wasm)
	echo "dots: $app has $(wc -c < "$wasm") bytes of wasm, $(gzip -9c "$wasm" | wc -c) with gzip"
done
status=0
# The host of the copy check comes with a run of one of its cases.
tests/copies/run.sh wasm32 input > .tmp/dots/copies.log 2>&1 || { cat .tmp/dots/copies.log >&2; exit 1; }
cp tests/dots/copies.roc examples/dots/.boink/app/copies.roc
"$ROC" build -j1 --opt=speed --specialize=yes --target=wasm32 --output=.tmp/dots/copies.wasm examples/dots/.boink/app/copies.roc > .tmp/dots/copies.log 2>&1 || true
built "$(cat .tmp/dots/copies.log)" || { cat .tmp/dots/copies.log >&2; exit 1; }
"$node" tests/copies/run.mjs .tmp/dots/copies.wasm > .tmp/dots/copies.txt
python3 -I tests/copies/compare.py "dots wasm32" tests/dots/bounds.txt .tmp/dots/copies.txt || status=1
"$node" tests/dots/words.mjs tests/dots/words/dist || status=1
"$node" tests/dots/sounds.mjs tests/dots/sounds/dist || status=1
"$node" tests/dots/game.mjs examples/dots/dist "$seconds" || status=1
[ "$status" = 0 ] && echo "dots: ok"
exit "$status"
