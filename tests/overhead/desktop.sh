#!/usr/bin/env bash
# examples/overhead on the DVUI and Blitz spec hosts: the start picture against golden/dvui.png and
# golden/blitz.png. UPDATE=1 writes the goldens.
# Usage: tests/overhead/desktop.sh [checkout] [dvui|blitz...]. The checkout is a roc-boink checkout
# with `zig build host boink media-libs`, for dvui `zig build -Dgpu dvui-spec-host`, and for blitz
# the crates (scripts/blitz.sh host-deps). Linux x64, with the lavapipe of the machine.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
boink=${1:-.tmp/roc-boink}
[ $# = 0 ] || shift
hosts=("$@")
[ ${#hosts[@]} -gt 0 ] || hosts=(dvui blitz)
. tests/built.sh
. tests/checkout.sh
checkout "$boink" overhead
roc=${ROC:-$root/tools/roc/roc}
work=$root/.tmp/overhead
mkdir -p "$work" .tmp/cache
export XDG_CACHE_HOME=$root/.tmp/cache
export VK_ICD_FILENAMES=${VK_ICD_FILENAMES:-/usr/share/vulkan/icd.d/lvp_icd.json}

# DVUI: turns of the test clock, each with the answers of the tasks and the GPU.
dvui_lines() {
	printf 'test "camp"\nhost sim\nhost gpu-surface camp 960 600\n'
	for _ in $(seq 1 150); do printf 'advance 32\nhost await-work\n'; done
	printf 'host picture-save camp %s\n' "$work/dvui.ppm"
}

# Blitz: its GPU kinds need the real tasks and clock.
blitz_lines() {
	printf 'test "camp"\nhost real\n'
	for _ in $(seq 1 60); do printf 'wait 100\n'; done
	printf 'host surface-png canvas[data-gpu="camp"] %s\n' "$work/blitz.png"
}

# run NAME PROGRAM: the program passes all steps of $work/NAME.lines.
run() {
	env -u DISPLAY -u WAYLAND_DISPLAY XDG_DATA_HOME="$work/$1-data" BOINK_MEDIA_LIB="$boink/zig-out/media/x86_64-linux/libboink_media.so" \
		BOINK_GPU_LIB="$boink/zig-out/dvui-spec-host/libboink_gpu.so" BOINK_WGPU_LIB="$boink/zig-out/dvui-spec-host/libwgpu_native.so" \
		BOINK_ASSETS="$2" timeout 500 "$3" --boink-spec "$work/$1.lines" > "$work/$1.log" 2>&1 || true
	grep -q '^passed ' "$work/$1.log" || { tail -n 20 "$work/$1.log" | cut -c1-400 >&2; echo "overhead: $1 failed" >&2; return 1; }
}

status=0
for host in "${hosts[@]}"; do
	rm -f "$work/$host.png"
	case $host in
	dvui)
		dvui_lines > "$work/dvui.lines"
		out=$(cd examples/overhead && "$boink/zig-out/bin/boink" build --roc="$roc" -j1 --opt=speed --target=x64glibc --output="$work/camp-dvui.a" dvui.roc 2>&1) || true
		built "$out" || { echo "$out" >&2; echo "overhead: dvui.roc did not build" >&2; exit 1; }
		"$boink/tools/zig/zig" cc -o "$work/camp-dvui" "$boink/zig-out/dvui-spec-host/host.o" "$work/camp-dvui.a" -lm
		run dvui "$root/examples/overhead/.boink/dvui/assets" "$work/camp-dvui"
		python3 -I tests/overhead/ppm2png.py "$work/dvui.ppm" "$work/dvui.png"
		;;
	blitz)
		"$boink/scripts/blitz.sh" spec-host > "$work/blitz-host.log" 2>&1 || { tail -n 30 "$work/blitz-host.log" >&2; exit 1; }
		blitz_lines > "$work/blitz.lines"
		out=$(cd examples/overhead && "$boink/zig-out/bin/boink" build --roc="$roc" -j1 --opt=speed --target=x64glibc --output="$work/camp-blitz" --replace-dep ../../.tmp/roc-boink/platforms/web/main.roc ../../.tmp/roc-boink/platforms/blitz/spec.roc app.roc 2>&1) || true
		built "$out" || { echo "$out" >&2; echo "overhead: app.roc did not build for Blitz" >&2; exit 1; }
		run blitz "$root/examples/overhead/.boink/app/assets" "$work/camp-blitz"
		;;
	*) echo "overhead: no host $host" >&2; exit 2 ;;
	esac
	python3 -I "$boink/tests/dvui/gpu/pngdiff.py" "$work/$host.png" "tests/overhead/golden/$host.png" || status=1
done
[ "$status" = 0 ] && echo "overhead desktop: ok"
exit "$status"
