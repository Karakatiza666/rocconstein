#!/usr/bin/env bash
# examples/prophunt3d, a match in `snapshots`: two pages in headless Chromium play over the real relay on
# slow lines (tests/prophunt3d/match.mjs). One joins while the match runs, its line breaks, it leaves and
# comes back, and the owner leaves. The rules have their tests in tests/prophunt3d/match/.
# Usage: tests/prophunt3d/match.sh [checkout] [seconds]. The checkout is a roc-boink checkout with built web
# hosts and boink (`zig build host boink`), with its tools/. It defaults to .tmp/roc-boink. A given one is
# linked there. DVUI=1 adds a third player in an app for the desktop, with no window. It builds the window
# host of the checkout with its GPU part, which takes minutes.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
seconds=${2:-20}
mkdir -p .tmp/cache .tmp/hunt
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" prophunt3d
export ROC=${ROC:-$root/tools/roc/roc} BOINK=$boink
export XDG_CACHE_HOME=$root/.tmp/cache
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="${PLAYWRIGHT_BROWSERS_PATH:-$boink/tools/ms-playwright}"
ZIG=${ZIG:-$boink/tools/zig/zig} relay/build.sh .tmp/hunt/relay
out=$(cd examples/prophunt3d && "$boink/zig-out/bin/boink" build --roc="$ROC" 2>&1) || true
built "$out" || { echo "$out" >&2; echo "prophunt3d match: the example did not build" >&2; exit 1; }
wasm=$(echo examples/prophunt3d/dist/_boink/app.*.wasm)
echo "prophunt3d match: $(wc -c < "$wasm") bytes of wasm, $(gzip -9c "$wasm" | wc -c) with gzip"
# tests/herd/run.sh and tests/rocco/web.sh of the checkout look for this text in games without `snapshots`.
grep -qaF 'the rows of a table must have the same count of numbers' "$wasm" || { echo "prophunt3d match: the text that marks the code of snapshots is not in the game" >&2; exit 1; }
program=
if [ -n "${DVUI:-}" ]; then
	dir=$boink/zig-out/dvui-dev-platform gpu=$boink/zig-out/dvui-release/window-gpu program=$root/.tmp/hunt/desktop/hunt
	mkdir -p "$root/.tmp/hunt/desktop"
	(cd "$boink" && scripts/package-dvui.sh dev-platform && tools/zig/zig build dvui-release -Ddvui -Dgpu) >&2
	cp "$gpu/libhost.a" "$dir/targets/x64glibc/libhost-gpu.a"
	sed 's/"libhost\.a"/"libhost-gpu.a"/' "$dir/main.roc" > "$dir/gpu.roc"
	cp --remove-destination "$gpu/libwgpu_native.so" "$root/.tmp/hunt/desktop/"
	rm -f "$program"
	# boink builds each .boink file of a folder, and the page of the phone is not for a desktop.
	tree=$root/.tmp/hunt/tree
	rm -rf "$tree" && mkdir -p "$tree/examples"
	for part in packages plugins .tmp; do ln -s "$root/$part" "$tree/$part"; done
	cp -R examples/prophunt3d "$tree/examples/"
	rm -rf "$tree"/examples/prophunt3d/{Phone.boink,android.roc,effects.roc,dist,.boink}
	out=$(cd "$tree/examples/prophunt3d" && "$boink/zig-out/bin/boink" build --roc="$ROC" --opt=speed --target=x64glibc \
		--replace-dep ../../.tmp/roc-boink/platforms/dvui/main.roc "$dir/gpu.roc" --output="$program" dvui.roc 2>&1) || true
	[ -x "$program" ] || { echo "$out" >&2; echo "prophunt3d match: the app for the desktop did not build" >&2; exit 1; }
fi
DVUI=$program "$node" tests/prophunt3d/match.mjs .tmp/hunt/relay/relay examples/prophunt3d/dist "$seconds"
echo "prophunt3d match: ok"
