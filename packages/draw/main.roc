## draw: what a game puts into the picture of a `Stage`. `Draw` has the batches of sprites and
## text, and `Pen` is what a drawing function writes with. The texts and images come from the
## `Book` of the package `text`. `Models` draws the models of entities, `Streams` draws from
## buffers that the GPU fills, and `Gizmo` draws debug lines.
## `Marks` draws flat pictures on the ground, and `Canvas` a picture that the game writes.
## `Floor` draws a 2D ground with a paint function, such as the areas of a map.
## `Buckets` is the sort of a renderer with many instances.
package
	[Buckets, Canvas, Draw, Floor, Gizmo, Marks, Models, Pen, Streams]
	{
		anim: "../anim/main.roc",
		assets: "../assets/main.roc",
		gpu: "../gpu/main.roc",
		math: "../math/main.roc",
		rb: "../core/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
		stage: "../stage/main.roc",
		text: "../text/main.roc",
	}
