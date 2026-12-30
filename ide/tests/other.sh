#!/usr/bin/env bash
# Stands in for `boink` in the tests (BOINK): the other program that changes files while the IDE
# runs. It runs the next line of `.steps` in the folder of the game, one line for each check, and
# when no line is left it passes. F9 in a script starts it.
[ -s .steps ] || exit 0
line=$(head -n 1 .steps)
sed -i 1d .steps
eval "$line"
