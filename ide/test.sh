#!/usr/bin/env bash
# The tests of the IDE, with no window on the screen.
# Usage: ide/test.sh [NAME ...]     all, or the scripts tests/NAME.txt only
#
# | Part | Test |
# | --- | --- |
# | session/, Command.roc | `roc test` |
# | tests/NAME.txt | a script for the IDE on a copy of a game, with real files. `.steps`: what the other program does at each check. `.after`: commands that must pass in the folder of the game at the end. NAME-2.txt: a second start |
#
# Needs ide/build.sh. The work files are in .tmp/ide-test/.
set -euo pipefail
cd "$(dirname "$0")/.."
ide=$PWD/ide work=$PWD/.tmp/ide-test boink=$PWD/.tmp/roc-boink app=$PWD/.tmp/ide/ide
[ -x "$app" ] || { echo "ide/test.sh: run ide/build.sh first" >&2; exit 2; }

play() { # NAME SCRIPT FOLDER
	XDG_DATA_HOME=$work/$1-data XDG_STATE_HOME=$work/$1-data BOINK=$ide/tests/other.sh SDL_VIDEO_DRIVER=offscreen BOINK_LOG=0 BOINK_CHECK=1 \
		timeout 90 "$app" --input "$2" "$3" > "$work/$1.log" 2>&1
}

names=("$@")
if [ $# = 0 ]; then
	"$boink/tools/roc/roc" test --specialize=yes ide/session/main.roc
	"$boink/tools/roc/roc" test ide/Command.roc
	# Each key of Command.all has its line in the window.
	diff <(sed -n 's/.*keys: \[\(..*\)\].*/\1/p' ide/Command.roc | tr -d '" ' | tr , '\n' | sort) <(sed -n 's/.*keys="\([^"]*\)".*press!("\1".*/\1/p' ide/Window.boink | sort)
	for f in ide/tests/*.txt; do case $f in *-2.txt) ;; *) names+=("$(basename "$f" .txt)") ;; esac; done
fi
failed=0
for name in "${names[@]}"; do
	game=$work/$name
	rm -rf "$game" "$game-data"
	mkdir -p "$game" "$game-data"
	cp "$boink"/tests/rocl/arena/{Arena.rocl,Same.roc} "$game/"
	cp -r examples/prophunt3d/hunt3 "$game/"
	for f in Arena.rocl Same.roc; do cp "$game/$f" "$game/.$f"; done
	[ ! -f "ide/tests/$name.steps" ] || cp "ide/tests/$name.steps" "$game/.steps"
	ok=1
	if [ -f "ide/tests/$name-2.txt" ]; then
		play "$name" "ide/tests/$name.txt" "$game" || ! grep "^FAIL" "$work/$name.log" || ok=0 # The first run can be killed.
		play "$name" "ide/tests/$name-2.txt" "$game" || ok=0
	else
		play "$name" "ide/tests/$name.txt" "$game" || ok=0
	fi
	if [ -f "ide/tests/$name.after" ] && ! (cd "$game" && bash -e "$ide/tests/$name.after"); then
		echo "$name: the files are wrong after the script (tests/$name.after)"
		ok=0
	fi
	if [ $ok = 1 ]; then echo "ok $name"; else failed=1; echo "FAIL $name, see .tmp/ide-test/$name.log"; grep -A4 "^FAIL" "$work/$name.log" || true; fi
done
exit $failed
