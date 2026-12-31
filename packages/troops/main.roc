## troops: crowds of animated figures. `Troop` is what an entity keeps: a figure, its clip and the
## time when it started. `Fallen` is the list of the bodies on the field, which no step reads.
## `Troops` draws both into a `stage` with one draw for each figure and level of detail. The GPU
## finds the pose of a figure from the clips of a pack that `gltf` baked with the option `crowd`.
package
	[Fallen, Troop, Troops]
	{
		assets: "../assets/main.roc",
		draw: "../draw/main.roc",
		gpu: "../gpu/main.roc",
		math: "../math/main.roc",
		rb: "../core/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
		stage: "../stage/main.roc",
	}
