#!/usr/bin/env bash
# The ground of `draw/Floor` with a road of 3 m at three zooms (Road.roc), against
# golden/{web,dvui,blitz}.png. UPDATE=1 writes the goldens.
# Usage: tests/areas/road/run.sh [checkout] [web|dvui|blitz...]. The checkout is a roc-boink checkout
# with `zig build host boink media-libs`, for dvui `zig build -Dgpu dvui-spec-host`, and for blitz
# the crates (scripts/blitz.sh host-deps). dvui and blitz need Linux x64 with the lavapipe of the
# machine.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$root"
boink=${1:-.tmp/roc-boink}
[ $# = 0 ] || shift
hosts=("$@")
[ ${#hosts[@]} -gt 0 ] || hosts=(web dvui blitz)
. tests/built.sh
. tests/checkout.sh
checkout "$boink" road
roc=${ROC:-$root/tools/roc/roc}
work=$root/.tmp/road
here=tests/areas/road
mkdir -p "$work" .tmp/cache
export XDG_CACHE_HOME=$root/.tmp/cache
export VK_ICD_FILENAMES=${VK_ICD_FILENAMES:-/usr/share/vulkan/icd.d/lvp_icd.json}

# run NAME PROGRAM ASSETS: the program passes all steps of $work/NAME.lines.
run() {
	env -u DISPLAY -u WAYLAND_DISPLAY XDG_DATA_HOME="$work/$1-data" BOINK_MEDIA_LIB="$boink/zig-out/media/x86_64-linux/libboink_media.so" \
		BOINK_GPU_LIB="$boink/zig-out/dvui-spec-host/libboink_gpu.so" BOINK_WGPU_LIB="$boink/zig-out/dvui-spec-host/libwgpu_native.so" \
		BOINK_ASSETS="$3" timeout 500 "$2" --boink-spec "$work/$1.lines" > "$work/$1.log" 2>&1 || true
	grep -q '^passed ' "$work/$1.log" || { tail -n 20 "$work/$1.log" | cut -c1-400 >&2; echo "road: $1 failed" >&2; return 1; }
}

status=0
for host in "${hosts[@]}"; do
	rm -f "$work/$host.png"
	case $host in
	web)
		out=$("$boink/zig-out/bin/boink" build --roc="$roc" -j1 --opt=speed --target=wasm32 "$here/app.roc" 2>&1) || true
		built "$out" || { echo "$out" >&2; echo "road: app.roc did not build" >&2; exit 1; }
		PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright" \
			"$node" $here/road_web.mjs "$boink" "$here/dist" "$work/web.png" || { status=1; continue; }
		;;
	dvui)
		{
			printf 'test "road"\nhost sim\nhost gpu-surface road 960 320\n'
			for _ in $(seq 1 100); do printf 'advance 32\nhost await-work\n'; done
			printf 'host picture-save road %s\n' "$work/dvui.ppm"
		} > "$work/dvui.lines"
		out=$(cd $here && "$boink/zig-out/bin/boink" build --roc="$roc" -j1 --opt=speed --target=x64glibc --output="$work/road-dvui.a" dvui.roc 2>&1) || true
		built "$out" || { echo "$out" >&2; echo "road: dvui.roc did not build" >&2; exit 1; }
		"$boink/tools/zig/zig" cc -o "$work/road-dvui" "$boink/zig-out/dvui-spec-host/host.o" "$work/road-dvui.a" -lm
		run dvui "$work/road-dvui" "$root/$here/.boink/dvui/assets" || { status=1; continue; }
		python3 -I tests/overhead/ppm2png.py "$work/dvui.ppm" "$work/dvui.png"
		;;
	blitz)
		"$boink/scripts/blitz.sh" spec-host > "$work/blitz-host.log" 2>&1 || { tail -n 30 "$work/blitz-host.log" >&2; exit 1; }
		{
			printf 'test "road"\nhost real\n'
			for _ in $(seq 1 40); do printf 'wait 100\n'; done
			printf 'host surface-png canvas[data-gpu="road"] %s\n' "$work/blitz.png"
		} > "$work/blitz.lines"
		out=$(cd $here && "$boink/zig-out/bin/boink" build --roc="$roc" -j1 --opt=speed --target=x64glibc --output="$work/road-blitz" --replace-dep ../../../.tmp/roc-boink/platforms/web/main.roc ../../../.tmp/roc-boink/platforms/blitz/spec.roc app.roc 2>&1) || true
		built "$out" || { echo "$out" >&2; echo "road: app.roc did not build for Blitz" >&2; exit 1; }
		run blitz "$work/road-blitz" "$root/$here/.boink/app/assets" || { status=1; continue; }
		;;
	*) echo "road: no host $host" >&2; exit 2 ;;
	esac
	if [ -n "${UPDATE:-}" ]; then
		mkdir -p $here/golden && cp "$work/$host.png" "$here/golden/$host.png"
		echo "road: golden/$host.png is written"
	else
		python3 -I "$boink/tests/dvui/gpu/pngdiff.py" "$work/$host.png" "$here/golden/$host.png" || status=1
	fi
done
[ "$status" = 0 ] && echo "road: ok"
exit "$status"
