#!/usr/bin/env bash
# The relay: its unit tests, then the program against WebSocket clients, browsers' requests and bytes that are none.
# tests/relay/run.sh. It listens on 127.0.0.1 only.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export ZIG=${ZIG:-tools/zig/zig} ZIG_LOCAL_CACHE_DIR=${ZIG_LOCAL_CACHE_DIR:-$PWD/.tmp/zig-cache}
"$ZIG" test relay/main.zig
relay/build.sh "$work"
# The relay makes its own certificate, so the client must not ask for an authority.
NODE_TLS_REJECT_UNAUTHORIZED=0 NODE_NO_WARNINGS=1 node tests/relay/relay.mjs "$work/relay" "$work"
