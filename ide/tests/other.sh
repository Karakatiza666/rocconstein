#!/usr/bin/env bash
# Stands in for `boink` in the tests (BOINK): the other program that changes files while the IDE
# runs. It runs the next line of `.steps` in the folder of the game, one line for each check, and
# when no line is left it passes. F9 in a script starts it.
#
# Run starts `boink dev` with it: a game with `.dev` runs that file, any other one the real program.
if [ "$1" = dev ]; then
	if [ -f .dev ]; then exec bash .dev; fi
	exec "$IDE_BOINK" "$@"
fi
[ -s .steps ] || exit 0
line=$(head -n 1 .steps)
sed -i 1d .steps
eval "$line"
