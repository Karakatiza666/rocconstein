#!/usr/bin/env bash
# Builds the IDE as .tmp/ide/ide. Linux only: elsewhere the host of a release of Boink is needed.
# Usage: ide/build.sh [BOINK_CHECKOUT]     default .tmp/roc-boink, with `boink` built
# The first build makes the window host of Boink, which takes minutes. HOST=1 makes it again.
# The world panel draws with the GPU, so the program is on the GPU host and has wgpu-native beside it.
set -euo pipefail
cd "$(dirname "$0")"
boink=$(cd "${1:-../.tmp/roc-boink}" && pwd)
case $(uname -m) in aarch64) target=arm64glibc made=dvui-release/aarch64-linux ;; *) target=x64glibc made=dvui-release ;; esac
dir=$boink/zig-out/dvui-dev-platform platform=$boink/zig-out/dvui-dev-platform/gpu.roc gpu=$boink/zig-out/$made/window-gpu
if [ ! -f "$platform" ] || [ -n "${HOST:-}" ]; then
	"$boink/scripts/package-dvui.sh" dev-platform
	flags=(-Ddvui -Dgpu)
	[ $target = x64glibc ] || flags+=(-Ddvui-target=aarch64-linux-gnu)
	(cd "$boink" && tools/zig/zig build dvui-release "${flags[@]}")
	cp "$gpu/libhost.a" "$dir/targets/$target/libhost-gpu.a"
	sed 's/"libhost\.a"/"libhost-gpu.a"/' "$dir/main.roc" > "$platform"
fi
mkdir -p ../.tmp/ide
# A program that runs keeps its old library.
cp --remove-destination "$gpu/libwgpu_native.so" "$gpu/wgpu-native.md" ../.tmp/ide/
"$boink/zig-out/bin/boink" build --roc="$boink/tools/roc/roc" --target=$target --opt=speed --specialize=yes \
	--replace-dep ../.tmp/roc-boink/platforms/dvui/main.roc "$platform" --output=../.tmp/ide/ide app.roc
