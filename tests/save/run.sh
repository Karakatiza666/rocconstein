#!/usr/bin/env bash
# Saves, rollback and tapes of real games. `boink test`: rollback.roc (a rewind without physics
# repeats no cue) and examples/cove/saves_checks.roc. In headless Chromium: web.mjs (a save of
# examples/cove/saves.roc in IndexedDB), worker.mjs (a world in a Web Worker), gpu.mjs (a
# world on the GPU) and tape.mjs (a tape of examples/cove and of examples/dots gives equal hashes,
# and each game refuses the tape of the other).
# Usage: tests/save/run.sh [checkout]. The checkout is a roc-boink checkout with a built boink and
# web host (`zig build host`) and its tools/ (node, Playwright, Chromium). It defaults to
# .tmp/roc-boink; a given one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
mkdir -p .tmp/save .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" save
roc=${ROC:-$root/tools/roc/roc}
tool=$boink/zig-out/bin/boink
[ -d "$boink/platforms/web/targets/wasm32" ] && [ -x "$tool" ] || { echo "save: $boink has no built web host and boink (zig build host)" >&2; exit 2; }
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}

"$tool" test --roc="$roc" -j1 --no-cache tests/save/rollback.roc
"$tool" test --roc="$roc" -j1 --no-cache examples/cove/saves_checks.roc

# -j1: nightly-2026-12-16 can segfault when its threads lower with --specialize=yes.
build() {
	local out
	out=$("$tool" build --roc="$roc" -j1 --opt=speed --target=wasm32 "$1" 2>&1) || true
	built "$out" || { echo "$out" >&2; echo "save: $1 did not build" >&2; exit 1; }
	rm -rf ".tmp/save/$2"
	cp -r "$(dirname "$1")/dist" ".tmp/save/$2"
}
# saves.roc and app.roc of cove build into the same dist, so each build is copied at once.
build examples/cove/saves.roc saves
build tests/save/worker.roc worker
build tests/save/gpu.roc gpu
build examples/cove/app.roc cove
build examples/dots/app.roc dots

export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
failed=0
timeout 900 "$node" tests/save/web.mjs "$boink" .tmp/save/saves || failed=1
timeout 900 "$node" tests/save/worker.mjs "$boink" .tmp/save/worker || failed=1
timeout 900 "$node" tests/save/gpu.mjs "$boink" .tmp/save/gpu || failed=1
other=
for game in cove dots; do
	timeout 900 "$node" tests/save/tape.mjs "$boink" ".tmp/save/$game" "$game" ".tmp/save/$game.tape" $other || failed=1
	other=.tmp/save/$game.tape
done
exit $failed
