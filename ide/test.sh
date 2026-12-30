#!/usr/bin/env bash
# The tests of the IDE, with no window on the screen.
# Usage: ide/test.sh [NAME ...]     all, or the scripts tests/NAME.txt only
#
# | Part | Test |
# | --- | --- |
# | session/, world/, Command.roc | `roc test` |
# | tests/NAME.txt | a script for the IDE on a copy of a game, with real files. `.steps`: what the other program does at each check. `.after`: commands that must pass in the folder of the game at the end. NAME-2.txt: a second start |
# | tests/key.sh | the time of a key in a file of 50 KB, only when no NAME is given |
#
# The scripts world-*.txt have the level Yard.rocl and an app.roc in the folder too, and preview-*.txt
# also assets of each kind with the packs that a real `boink check` makes of them.
#
# Needs ide/build.sh. IDE is another program than .tmp/ide/ide. The work files are in .tmp/ide-test/. The world is drawn by SwiftShader, or by
# the driver in VK_ICD_FILENAMES.
set -euo pipefail
cd "$(dirname "$0")/.."
ide=$PWD/ide work=$PWD/.tmp/ide-test boink=$PWD/.tmp/roc-boink app=${IDE:-$PWD/.tmp/ide/ide}
[ -x "$app" ] || { echo "ide/test.sh: run ide/build.sh first" >&2; exit 2; }

# The IDE needs a GPU. A software one is refused without BOINK_GPU_FALLBACK.
if [ -z "${VK_ICD_FILENAMES:-}" ]; then
	VK_ICD_FILENAMES=$(find "$(readlink -f "$boink")/tools/ms-playwright/" -name vk_swiftshader_icd.json 2>/dev/null | head -1)
	[ -n "$VK_ICD_FILENAMES" ] || { echo "ide/test.sh: no SwiftShader (scripts/fetch-tools.sh of Boink). Set VK_ICD_FILENAMES" >&2; exit 2; }
fi
export VK_ICD_FILENAMES BOINK_GPU_FALLBACK=1 ROC=$boink/tools/roc/roc

# The header is all that the world needs of an app.
world_game() { # FOLDER
	cp "$boink/tests/rocl/yard/Yard.rocl" "$1/"
	cp "$1/Yard.rocl" "$1/.Yard.rocl"
	printf 'app [main] {\n' > "$1/app.roc"
	local pkg
	for pkg in assets math phys save scene; do printf "\t%s: \"%s\",\n" "$pkg" "$PWD/packages/$pkg/main.roc" >> "$1/app.roc"; done
	printf '\tpf: platform "%s",\n}\n' "$boink/platforms/dvui/main.roc" >> "$1/app.roc"
}

preview_game() { # FOLDER
	local made=$work/preview-game
	if [ ! -d "$made/.boink/app/assets" ]; then
		rm -rf "$made"
		mkdir -p "$made"/{shaders,art/{props,knight,ui,sounds}}
		world_game "$made"
		cp ide/tests/preview/Build.roc "$made/"
		cp examples/cove/art/props/kit.glb "$made/art/props/"
		cp examples/cove/art/knight/knight.glb "$made/art/knight/"
		cp examples/cove/art/sounds/coin.wav "$made/art/sounds/"
		cp examples/dots/art/ship.png "$made/art/ui/"
		: > "$made/shaders/empty.png"
		cp "$boink/platforms/blitz/host/fonts/NotoSans-Bold-subset.ttf" "$made/art/ui/Bold.ttf"
		cp examples/rays/field/boxes.wgsl "$made/shaders/"
		# The app has no code, so the check fails after the packs are there.
		(cd "$made" && "$boink/zig-out/bin/boink" check --roc="$ROC" > check.log 2>&1) || [ -f "$made/.boink/app/assets/packs.index" ] || { cat "$made/check.log" >&2; exit 1; }
	fi
	cp -r "$made/." "$1/"
}

play() { # NAME SCRIPT FOLDER
	XDG_DATA_HOME=$work/$1-data XDG_STATE_HOME=$work/$1-data BOINK=$ide/tests/other.sh SDL_VIDEO_DRIVER=offscreen BOINK_LOG=0 BOINK_CHECK=1 \
		timeout 90 "$app" --input "$2" "$3" > "$work/$1.log" 2>&1
}

names=("$@")
if [ $# = 0 ]; then
	scripts/roc-ok.sh "$boink/tools/roc/roc" test --specialize=yes ide/session/main.roc
	scripts/roc-ok.sh "$boink/tools/roc/roc" test ide/world/main.roc
	scripts/roc-ok.sh "$boink/tools/roc/roc" test ide/preview/main.roc
	scripts/roc-ok.sh "$boink/tools/roc/roc" test ide/Command.roc
	# Each key of Command.all has its line in the window.
	diff <(sed -n 's/.*keys: \[\(..*\)\].*/\1/p' ide/Command.roc | tr -d '" ' | tr , '\n' | sort) <(sed -n 's/.*keys="\([^"]*\)".*press!("\1".*/\1/p' ide/Window.boink | sort)
	ide/tests/key.sh
	for f in ide/tests/*.txt; do case $f in *-2.txt) ;; *) names+=("$(basename "$f" .txt)") ;; esac; done
fi
failed=0
for name in "${names[@]}"; do
	game=$work/$name
	rm -rf "$game" "$game-data"
	mkdir -p "$game" "$game-data"
	# The list of files shows 11 with no scroll, so the preview has a game of its own.
	case $name in
		preview-*) preview_game "$game" ;;
		*)
			cp "$boink"/tests/rocl/arena/{Arena.rocl,Same.roc} "$game/"
			cp -r examples/prophunt3d/hunt3 "$game/"
			for f in Arena.rocl Same.roc; do cp "$game/$f" "$game/.$f"; done
			;;
	esac
	case $name in world-*) world_game "$game" ;; esac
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
