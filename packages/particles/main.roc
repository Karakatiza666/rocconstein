## particles: cosmetic particle populations that live in GPU streams (`gpu`), in 3D or in a
## plane. A ring of slots, styles with colours and sizes over the life, gravity, drag, walls,
## mirrors of gameplay bodies as moving balls, contacts in the plane through the grid of
## `gpu-prims`, and one draw on a `Stage`. The same graph runs on the CPU executor of `gpu`.
## Nothing is read back, so gameplay never sees a particle.
package
	[Particles, Steps]
	{
		gpu: "../gpu/main.roc",
		math: "../math/main.roc",
		phys: "../phys/main.roc",
		prims: "../gpu-prims/main.roc",
		stage: "../stage/main.roc",
		roc: "nightly-2026-12-16-0107675",
	}
