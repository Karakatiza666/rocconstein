## debug: what a developer sees and changes in a running game. `Debug` has the panel: the
## counters of a turn, the phase that allocates, numbers of the world, knobs and groups of debug
## drawing. `Setting` is a number with its limits, for knobs and settings. `Survey` shows the ground under the
## pointer: its speed, its triangles or cells and a way.
package
	[Debug, Setting, Survey]
	{
		draw: "../draw/main.roc",
		math: "../math/main.roc",
		rb: "../core/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
		text: "../text/main.roc",
	}
