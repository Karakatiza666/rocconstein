## gltf: `.glb` models, PNG images and sound files as asset packs of `assets`. `Bake` makes a
## pack from the files of a folder, `Gltf` reads one model file, and `Names` makes the names of
## the constants. The package imports no platform, so it also runs in a worker.
package
	[Bake, Gltf, Land, Names]
	{
		anim: "../anim/main.roc",
		assets: "../assets/main.roc",
		math: "../math/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
