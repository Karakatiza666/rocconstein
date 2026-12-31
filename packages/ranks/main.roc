## ranks: formations of units that walk, on a grid of `navgrid`. A shape gives each number its
## place, `march` moves the pose of a squad, `steer` moves one unit toward its place around
## walls, `close` and `free` give the units their numbers, and a `Desk` says who takes which
## place of a new shape. It has no orders, no
## combat and no morale: those are rules of a game.
package
	[Desk, Ranks]
	{
		navgrid: "../navgrid/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
