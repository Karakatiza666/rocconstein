#!/usr/bin/env bash
# Builds the relay: relay/build.sh [OUT] for this machine (OUT/relay), relay/build.sh OUT all for all systems.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:-.tmp/relay}
mkdir -p "$out"
export ZIG=${ZIG:-tools/zig/zig} ZIG_LOCAL_CACHE_DIR=${ZIG_LOCAL_CACHE_DIR:-$PWD/.tmp/zig-cache}
build() { # target, name
  "$ZIG" build-exe relay/main.zig -O ReleaseSafe -fstrip -target "$1" --name relay "-femit-bin=$out/$2"
}
if [ "${2:-}" = all ]; then
  build x86_64-linux-musl relay-linux-x64
  build aarch64-linux-musl relay-linux-arm64
  build x86_64-macos relay-macos-x64
  build aarch64-macos relay-macos-arm64
  build x86_64-windows relay-windows-x64.exe
else
  build native relay
fi
