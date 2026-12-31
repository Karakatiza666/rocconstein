#!/usr/bin/env bash
# The flocks of examples/drove with no picture: 10,000 animals walk over the ridge while the ground
# and the animals are interrupted in seven ways. Each run must keep the limits of judge.mjs: they come
# home, do not tremble, do not overlap, and none stands on the way for more than 10 s. A step makes
# no list (copies/), and wasm32 gives the bits of x64.
#
#   tests/drove/run.sh [SEEDS] [JOBS]      (default: 1 seed of each interruption, 4 runs at a time)
#
# MESH=1 walks on `navmesh` in place of `navgrid`, with the copy of the program that mesh.py writes.
# MUTANTS=1 runs mutants.py after it. ROC, ZIG and NODE are those of tests/determinism/run.sh, whose
# hosts this needs, so it runs one scene of it first if they are not there.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
tool() { if [ -x "$root/$1" ]; then echo "$root/$1"; else echo "$2"; fi; }
export ROC=${ROC:-$(tool tools/roc/roc roc)} NODE=${NODE:-$(tool tools/node/bin/node node)}
seeds=${1:-1} jobs=${2:-4}
work=$root/.tmp/drove${MESH:+-mesh}
rm -rf "$work"
mkdir -p "$work"
app=tests/drove/app.roc
if [ -n "${MESH:-}" ]; then
	python3 -I tests/drove/mesh.py "$work/mesh"
	app=$work/mesh/app.roc
else
	CASES=tests/drove/copies tests/copies/run.sh x64 wasm32
fi
hosts=tests/determinism/platform/targets
[ -f $hosts/x64musl/libhost.a ] && [ -f $hosts/wasm32/host.wasm ] || SCENE=tests/ranks tests/determinism/run.sh x64 wasm32
build() { # <target> <output>
	"$ROC" build -j1 --opt=speed --target="$1" --output="$2" "$app" > "$work/build.log" 2>&1 || true
	grep -q '^0 errors' "$work/build.log" || { cat "$work/build.log" >&2; exit 1; }
}
build x64musl "$work/drove-x64"
build wasm32 "$work/drove.wasm"
# 310: rocks that fall on animals with no warning.
args=(310)
for seed in $(seq "$seeds"); do for kind in 0 1 2 3 4 5 6; do [ $((kind * 100 + seed)) = 310 ] || args+=($((kind * 100 + seed))); done; done
WORDS=$work/x64.txt "$NODE" tests/drove/judge.mjs "$work/drove-x64" "$jobs" "${args[@]}"
# The wolf, the rocks and the snow: fear, and each way in which the ground changes.
WORDS=$work/wasm32.txt "$NODE" tests/drove/judge.mjs "$work/drove.wasm" "$jobs" 101 301 501 > /dev/null
if ! diff <(grep -E '^(101|301|501) ' "$work/x64.txt") "$work/wasm32.txt"; then
	echo "FAIL drove: wasm32 and x64 have other places" >&2
	exit 1
fi
echo "PASS drove: wasm32 and x64 have the same places"
[ -z "${MUTANTS:-}" ] || python3 -I tests/drove/mutants.py --roc "$ROC" --node "$NODE"
