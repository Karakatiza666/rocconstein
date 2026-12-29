# Sourced by the browser checks: built OUTPUT is true when the output of a Roc build reports no
# error and no warning other than `type shadowed`. That warning comes for each package type with
# the name of its module (`Vec3.Vec3`).
built() {
	local line shadowed
	line=$(grep -m1 -E '^0 errors and [0-9]+ warnings?' <<< "$1") || return 1
	shadowed=$(grep -c '^── ● type shadowed' <<< "$1") || true
	line=${line#0 errors and }
	[ "${line%% *}" = "$shadowed" ]
}
