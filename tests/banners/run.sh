#!/usr/bin/env bash
# The tables of examples/banners: its checks.roc, and faults in its `.rocl` files, each of which
# `rocl check` must report at its own line (faults.py).
#
#   tests/banners/run.sh [ROC]      (default: tools/roc/roc, else roc)
#
# It needs the checkout of scripts/fetch-roc-boink.sh, which has the program `rocl`.
# `rocl` writes the Roc modules of the `.rocl` files, and checks.roc runs beside them.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
roc=${1:-$([ -x "$root/tools/roc/roc" ] && echo "$root/tools/roc/roc" || command -v roc)}
# Two folders below the root, as examples/banners, so that the paths of the headers stay.
work=$root/.tmp/banners-test
rm -rf "$work"
cp -R "$root/examples/banners" "$work"
rm -rf "$work/.boink"

# `roc build` ends with code 2 when there are only warnings.
"$roc" build --opt=dev "$root/.tmp/roc-boink/programs/rocl/main.roc" --output="$work/rocl" || [ $? = 2 ]

cd "$work"
for file in Rules Nations Shapes Maps Plans Keys; do
	./rocl check --roc "$roc" "$file.rocl"
	cp ".boink/rocl/$file.roc" .
done
"$roc" test checks.roc || [ $? = 2 ]
python3 -I "$root/tests/banners/faults.py" "$root" "$work/rocl" "$roc"
