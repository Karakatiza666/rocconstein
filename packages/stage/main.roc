## stage: the frame of a game. `Stage` owns the render passes, the camera, the lights and the
## one buffer that holds the data of a frame. Drawing packages write records into that buffer
## and add draws to a phase. `Stage` sorts the draws and gives one command list.
## It imports no platform. The bind groups, the buffer layouts and the WGSL prelude for shaders
## of other packages are in the README.
package
	[Stage]
	{
		gpu: "../gpu/main.roc",
		math: "../math/main.roc",
		roc: "nightly-2026-12-16-0107675",
	}
