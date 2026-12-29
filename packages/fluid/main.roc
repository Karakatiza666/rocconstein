## fluid: fluids that live in GPU streams (`gpu`). `Sph`: particles in a box of walls with
## density, pressure and viscosity (smoothed particle hydrodynamics), sphere and box colliders
## from the bodies of a physics world, and emitters into a ring of slots. The neighbours come
## from the uniform grid of `gpu-prims`. `Smoke`: a 2D grid fluid (stable fluids) with dye,
## for smoke and ink. Each graph also runs on the CPU executor of `gpu`. Nothing is read back,
## so gameplay never sees a fluid. `Dye` draws the dye of `Smoke` on a `Stage`, and
## `Streams.stream` of `draw` draws the particles of `Sph`.
package
	[Dye, Smoke, Sph]
	{
		math: "../math/main.roc",
		phys: "../phys/main.roc",
		prims: "../gpu-prims/main.roc",
		rbgpu: "../gpu/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
		stage: "../stage/main.roc",
	}
