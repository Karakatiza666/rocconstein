## stream: which cells of a large world exist, and when they take effect in the simulation.
## `Grid`: the names of cells. `Zone`: the cells where the simulation runs, as simulation state.
## `Cells`: the cache of the bytes of cells. `Lane`: a maker of those bytes, for a worker
## service or inline. `Land`: the index of a world whose cells are in files.
package
	[Cells, Grid, Land, Lane, Zone]
	{
		core: "../core/main.roc",
		math: "../math/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
