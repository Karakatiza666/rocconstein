## anim: the animation state of an entity, and the kernel that turns it into the joints of a
## skeleton. `Anim` is the state: clips, fades, markers and one overlay. `Pose` is the kernel as
## a Roc function, and `PoseGpu` has the files that `gpu.Gen` makes of it. `draw` runs the kernel
## and draws the models (`Models.actors`). The package imports no platform.
package
	[Anim, Pose, PoseGpu]
	{
		assets: "../assets/main.roc",
		rbgpu: "../gpu/main.roc",
		roc: "nightly-2026-12-16-0107675",
	}
