#!/usr/bin/env bash
# The filter of a material in a rectangle of a page, in headless Chromium with WebGPU: filter.mjs.
# Usage: tests/sets/filter.sh [checkout]. The checkout is a roc-boink checkout with its tools/. It defaults to
# .tmp/roc-boink. GPU=hw takes the graphics card of the machine.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. tests/checkout.sh
checkout "${1:-.tmp/roc-boink}" sets
export PW="$boink/tools/playwright/node_modules/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$boink/tools/ms-playwright"
timeout 100 "$node" tests/sets/filter.mjs "$boink"
