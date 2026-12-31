#!/usr/bin/env bash
# examples/banners in headless Chromium with WebGPU: battle.mjs selects squads and gives orders in
# battle.roc, and menu.mjs begins the war of app.roc, which war_play.mjs plays.
#   tests/banners/play.sh [CHECKOUT] [battle|app]      (default: both)
# The checkout is a roc-boink checkout with a built boink, web host and plugin host (`zig build host`)
# and its tools/. It defaults to .tmp/roc-boink; a given one is linked there. BUILT=1 takes the last build.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
mkdir -p .tmp/cache
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" banners
roc=${ROC:-$root/tools/roc/roc}
export XDG_CACHE_HOME=${XDG_CACHE_HOME:-$root/.tmp/cache}
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
declare -A plays=([battle]=battle.mjs [app]="menu.mjs war_play.mjs")
for program in ${2:-battle app}; do
	dist=.tmp/banners-play/$program
	if [ -z "${BUILT:-}" ]; then
		# The tests in the modules of the picture and the panel. Code 2: only warnings.
		"$boink/zig-out/bin/boink" test --roc="$roc" -j1 "examples/banners/$program.roc" || [ $? = 2 ]
		out=$("$boink/zig-out/bin/boink" build --roc="$roc" -j1 --opt=speed --target=wasm32 "examples/banners/$program.roc" 2>&1) || true
		built "$out" || { echo "$out" >&2; echo "banners: examples/banners/$program.roc did not build" >&2; exit 1; }
		# Both programs build to the same folder.
		rm -rf "$dist"
		mkdir -p "$(dirname "$dist")"
		cp -R examples/banners/dist "$dist"
	fi
	for play in ${plays[$program]}; do
		timeout 1200 "$node" "tests/banners/$play" "$boink" "$dist"
	done
done
