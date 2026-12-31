## terrain: the ground of a streamed world. A tile is 33 by 33 height samples in one cell of
## `stream`. `Terrain` makes the bytes of tiles, keeps their vertices in one GPU buffer and
## draws them into a `stage` with one draw, with no gap between levels of detail. Its heights
## are the heights of the collider of `phys`. `Ground` puts these colliders into a physics world.
package
	[Ground, Terrain, Water]
	{
		core: "../core/main.roc",
		gpu: "../gpu/main.roc",
		math: "../math/main.roc",
		phys: "../phys/main.roc",
		phys_cpu: "../phys-cpu/main.roc",
		stage: "../stage/main.roc",
		stream: "../stream/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
