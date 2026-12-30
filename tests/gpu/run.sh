#!/usr/bin/env bash
# The GPU twin check: every WGSL kernel of a case runs on WebGPU (SwiftShader, headless
# Chromium) and gives the buffers of its Roc twin on the CPU executor. The Roc modules here
# print the cases (roc test), run.mjs replays them.
# GPU=hw checks the Vulkan GPU of the machine, by other rules than equal words (run.mjs). It
# needs about 4 minutes. ONLY='regex' runs the cases with such a name.
# Usage: tests/gpu/run.sh [checkout]. The checkout is the roc-boink checkout with its tools/
# (node, Playwright, Chromium); it needs no built host. It defaults to .tmp/roc-boink; a given
# one is linked there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
boink=${1:-.tmp/roc-boink}
mkdir -p .tmp/gpu .tmp/cache
. tests/checkout.sh
checkout "$boink" gpu
roc=${ROC:-$root/tools/roc/roc}
export XDG_CACHE_HOME=$root/.tmp/cache
# -j1: roc can crash when it uses several threads (roc-lang/roc#14885). nightly-2026-12-16 also
# crashed at random with -j1: one retry then.
for attempt in 1 2; do
	status=0
	scripts/roc-ok.sh "$roc" test -j1 --specialize=yes --no-cache tests/gpu/main.roc > .tmp/gpu/dump.txt 2>&1 || status=$?
	[ "$attempt" = 1 ] && grep -q 'in the Roc compiler' .tmp/gpu/dump.txt || break
done
# A case that crashes, or a module that does not compile, must not pass as fewer cases.
[ "$status" = 0 ] || { grep -v 'CASE {' .tmp/gpu/dump.txt | tail -40 >&2; echo "gpu: roc test of tests/gpu failed ($status)" >&2; exit 1; }
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
"$node" tests/gpu/run.mjs "$boink" .tmp/gpu/dump.txt
