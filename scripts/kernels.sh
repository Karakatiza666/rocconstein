#!/usr/bin/env bash
# The kernels that come from Roc functions: each packages/*/kernels.roc writes its .wgsl files
# and its Roc module (packages/gpu/Gen.roc). This is a tool for authors of kernels. Builds and CI
# use the committed files, and `roc test` of the package fails when they do not fit their source.
#
#   scripts/kernels.sh [--check] [PACKAGE...]     (no package: all)
#
# --check compares the committed files with the output and writes nothing. ROC_REIFY names the
# reify compiler (nightly-reify-2026-12-17-5d267c7). The translator `packages/wgsl` comes from the
# roc-boink checkout at .tmp/roc-boink (scripts/fetch-roc-boink.sh).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
roc=${ROC_REIFY:?set ROC_REIFY to the path of the reify compiler}
check=no
if [ "${1:-}" = --check ]; then
	check=yes
	shift
fi
[ $# -gt 0 ] || set -- $(cd "$root/packages" && ls */kernels.roc | cut -d/ -f1)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
status=0
for package in "$@"; do
	out=$work/$package
	mkdir -p "$out"
	# The app imports its own folder, so it runs there.
	if ! (cd "$root/packages/$package" && "$roc" --no-cache kernels.roc) > "$out.txt" 2> "$out.log" || grep -q '^//!! ' "$out.txt"; then
		cat "$out.log" "$out.txt" >&2
		echo "kernels: $package has no output" >&2
		exit 1
	fi
	awk -v dir="$out" '/^\/\/== / { file = dir "/" $2; next } { print > file }' "$out.txt"
	for file in "$out"/*; do
		name=$(basename "$file")
		committed=$root/packages/$package/$name
		if [ $check = no ]; then
			cmp -s "$file" "$committed" || { cp "$file" "$committed"; echo "kernels: wrote packages/$package/$name"; }
		elif ! diff -u "$committed" "$file"; then
			echo "kernels: packages/$package/$name is not the output of kernels.roc" >&2
			status=1
		fi
	done
done
exit $status
