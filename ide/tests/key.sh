#!/usr/bin/env bash
# The time of a key in the editor of the IDE, in a level of 50 KB: at most 16 ms of CPU time of the
# thread, on average of 50 keys. Another program on the machine does not count in it.
# Usage: ide/tests/key.sh
# It links the IDE with the host of Boink's tests, which has no window. The first run builds that
# host, which takes minutes. HOST=1 builds it again.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD boink=$PWD/.tmp/roc-boink work=$PWD/.tmp/ide-test/key
host=$boink/zig-out/dvui-walk/libdvui-host-walk.a
case $(uname -m) in aarch64) target=arm64glibc ;; *) target=x64glibc ;; esac
if [ ! -f "$host" ] || [ -n "${HOST:-}" ]; then
	(cd "$boink" && tools/zig/zig build dvui-test-walk -Ddvui -Ddvui-only=none)
fi
rm -rf "$work"
mkdir -p "$work/game"
(cd ide && "$boink/zig-out/bin/boink" build --roc="$boink/tools/roc/roc" --target=$target --opt=speed --specialize=yes --output="$work/ide.a" app.roc)
"$boink/tools/zig/zig" cc -o "$work/ide" "$host" "$work/ide.a" -lm -ldl -lpthread

# The items of the arena again and again, each time with other names.
python3 -I - "$boink/tests/rocl/arena/Arena.rocl" "$work/game/Big.rocl" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
first, last = text.index("\tfixed(12, 0.5"), text.index("built :")
items, out, i = text[first:last], text[:first], 0
while len(out) < 50 * 1024:
    out += re.sub(r"\b(lamp|divider|pillar|hider|hunter)\b", lambda m: m[1] + str(i), items)
    i += 1
open(sys.argv[2], "w").write(out + text[last:])
PY
cat > "$work/key.txt" <<E
args "$work/game"
real
until 5000 expect count .file 1
wait 200
bench 3
click .file @0
until 3000 expect count #editor 1
wait 200
expect text #summary "No problems"
bench_key "y" 50
expect key_us 16000
E
if ! XDG_DATA_HOME=$work XDG_STATE_HOME=$work timeout 120 "$work/ide" --script "$work/key.txt" > "$work/log" 2>&1; then
	grep -A2 "^FAIL" "$work/log" || tail -5 "$work/log"
	exit 1
fi
grep "^bench_key" "$work/log"
