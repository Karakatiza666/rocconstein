#!/usr/bin/env bash
# Builds the IDE as .tmp/ide/ide. Linux only: elsewhere the host of a release of Boink is needed.
# Usage: ide/build.sh [BOINK_CHECKOUT]     default .tmp/roc-boink, with `boink` built
# The first build makes the window host of Boink, which takes minutes. HOST=1 makes it again.
set -euo pipefail
cd "$(dirname "$0")"
boink=$(cd "${1:-../.tmp/roc-boink}" && pwd)
platform=$boink/zig-out/dvui-dev-platform/main.roc
[ -f "$platform" ] && [ -z "${HOST:-}" ] || "$boink/scripts/package-dvui.sh" dev-platform
case $(uname -m) in aarch64) target=arm64glibc ;; *) target=x64glibc ;; esac
mkdir -p ../.tmp/ide
"$boink/zig-out/bin/boink" build --roc="$boink/tools/roc/roc" --target=$target --opt=speed --specialize=yes \
	--replace-dep ../.tmp/roc-boink/platforms/dvui/main.roc "$platform" --output=../.tmp/ide/ide app.roc
