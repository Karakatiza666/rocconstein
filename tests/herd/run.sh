#!/usr/bin/env bash
# examples/herd, a match in lockstep: two pages in headless Chromium play over the real relay on slow
# lines (tests/herd/herd.mjs), then one bit of an order changes, a line breaks, a player leaves, and a
# replay runs.
# Usage: tests/herd/run.sh [checkout] [seconds]. The checkout is a roc-boink checkout with built web
# hosts and boink (`zig build host boink`), with its tools/. It defaults to .tmp/roc-boink; a given one
# is linked there. DVUI=1 adds a third player in an app for the desktop, with no window. It builds the
# window host of the checkout with its GPU part, which takes minutes.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/built.sh
seconds=${2:-30}
mkdir -p .tmp/cache .tmp/herd
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" herd
export ROC=${ROC:-$root/tools/roc/roc} BOINK=$boink
export XDG_CACHE_HOME=$root/.tmp/cache
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="${PLAYWRIGHT_BROWSERS_PATH:-$boink/tools/ms-playwright}"
ZIG=${ZIG:-$boink/tools/zig/zig} relay/build.sh .tmp/herd/relay
out=$(cd examples/herd && "$boink/zig-out/bin/boink" build --roc="$ROC" 2>&1) || true
built "$out" || { echo "$out" >&2; echo "herd: the example did not build" >&2; exit 1; }
wasm=$(echo examples/herd/dist/_boink/app.*.wasm)
echo "herd: $(wc -c < "$wasm") bytes of wasm, $(gzip -9c "$wasm" | wc -c) with gzip"
# tests/rocco/web.sh of the checkout looks for this text in a game without `net`.
grep -qaF 'the game left the room of the relay' "$wasm" || { echo "herd: the text that marks the code of net is not in the game" >&2; exit 1; }
# A game with `net` and without `snapshots` has no code of `snapshots`.
! grep -qaF 'the rows of a table must have the same count of numbers' "$wasm" || { echo "herd: the code of snapshots is in the game" >&2; exit 1; }
program=
if [ -n "${DVUI:-}" ]; then
	dir=$boink/zig-out/dvui-dev-platform gpu=$boink/zig-out/dvui-release/window-gpu program=$root/.tmp/herd/desktop/herd
	mkdir -p "$root/.tmp/herd/desktop"
	(cd "$boink" && scripts/package-dvui.sh dev-platform && tools/zig/zig build dvui-release -Ddvui -Dgpu) >&2
	cp "$gpu/libhost.a" "$dir/targets/x64glibc/libhost-gpu.a"
	sed 's/"libhost\.a"/"libhost-gpu.a"/' "$dir/main.roc" > "$dir/gpu.roc"
	cp --remove-destination "$gpu/libwgpu_native.so" "$root/.tmp/herd/desktop/"
	rm -f "$program"
	# boink builds each .boink file of a folder, and the page of the phone is not for a desktop.
	tree=$root/.tmp/herd/tree
	rm -rf "$tree" && mkdir -p "$tree/examples"
	for part in packages plugins .tmp; do ln -s "$root/$part" "$tree/$part"; done
	cp -R examples/herd "$tree/examples/"
	rm -rf "$tree"/examples/herd/{Phone.boink,android.roc,dist,.boink}
	out=$(cd "$tree/examples/herd" && "$boink/zig-out/bin/boink" build --roc="$ROC" --opt=speed --target=x64glibc \
		--replace-dep ../../.tmp/roc-boink/platforms/dvui/main.roc "$dir/gpu.roc" --output="$program" dvui.roc 2>&1) || true
	[ -x "$program" ] || { echo "$out" >&2; echo "herd: the app for the desktop did not build" >&2; exit 1; }
fi
DVUI=$program "$node" tests/herd/herd.mjs .tmp/herd/relay/relay examples/herd/dist "$seconds"
echo "herd: ok"
