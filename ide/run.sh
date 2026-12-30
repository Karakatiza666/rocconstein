#!/usr/bin/env bash
# Opens the folder of a game in the IDE, and builds the IDE when it is not built.
# Usage: ide/run.sh [FOLDER]     without a folder, the one of the last run
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
[ -x "$root/.tmp/ide/ide" ] || "$root/ide/build.sh"
folder=${1:+$(cd "$1" && pwd)}
export BOINK=${BOINK:-$root/.tmp/roc-boink/zig-out/bin/boink} ROC=${ROC:-$root/.tmp/roc-boink/tools/roc/roc}
exec "$root/.tmp/ide/ide" ${folder:+"$folder"}
