## The WGSL texts that a game compiles (tests/shaders/run.py). Each `expect` of `Shaders`
## prints the source of each pipeline of one package, as the package joins it.
package
	[Shaders]
	{
		anim: "../../packages/anim/main.roc",
		areas: "../../packages/areas/main.roc",
		cloth: "../../packages/cloth/main.roc",
		crowd: "../../packages/crowd/main.roc",
		cull: "../../packages/cull/main.roc",
		field: "../../examples/rays/field/main.roc",
		fluid: "../../packages/fluid/main.roc",
		gpu: "../../packages/gpu/main.roc",
		library: "../../packages/assets/main.roc",
		particles: "../../packages/particles/main.roc",
		physgpu: "../../packages/phys-gpu/main.roc",
		prims: "../../packages/gpu-prims/main.roc",
		rbdraw: "../../packages/draw/main.roc",
		stage: "../../packages/stage/main.roc",
		terrain: "../../packages/terrain/main.roc",
		text: "../../packages/text/main.roc",
		troops: "../../packages/troops/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
	}
