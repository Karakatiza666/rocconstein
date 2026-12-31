## nav: paths for crowds on a 2D grid, on the CPU. `Grid` is the grid: a cost for each cell,
## walls, stamps for what is built, islands and the test of a straight line. `Flows` holds a
## flow field for each goal in use and computes them a limit of cells at a time, so a step of
## a game has a fixed share of the work. `Sight` keeps
## what each side of a game sees. All distances are integers: the same input gives the
## same bits on every target, so a simulation in lockstep can use them.
package
	[Flows, Grid, Sight]
	{
		roc: "nightly-2026-12-28-23ebd0a",
	}
