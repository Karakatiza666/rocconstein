## sound: what a game wants to hear, as commands of the mixer of the host. `Sound`: a sound of
## a pack with its manner of play. `Mix`: the buses of the mixer. `Speakers`: the voices that
## play, which follow the cues of the simulation and the entities of each frame, and post one
## list of commands. The package imports no host. The layout of the commands is that of the
## `Audio` module of roc-boink core.
package
	[Mix, Sound, Speakers]
	{
		assets: "../assets/main.roc",
		core: "../core/main.roc",
		math: "../math/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
