app [Model, main] {
	gpu: "../../packages/gpu/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../copies/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	stage: "../../packages/stage/main.roc",
}

import pf.App
import gpu.Gfx
import math.Camera
import stage.Stage

# What a game with no optional part does with `stage`, for run.py: the config for a device, the kit, the
# parts, a pipeline and a turn. The caps are known at run time only, so no branch of `Stage` is a constant.
Model : { stage : Stage, bytes : U32 }

main : App(Model)
main = App.{ cases: 1, init, turn }

init : U64, U64 -> Model
init = |_, n| {
	caps : Gfx.Caps
	caps = { bc: n > 1, astc: n > 2, rg11b10: n > 3, timestamps: Bool.False, texture_2d: n.to_u32_wrap() + 2048, layers: 256 }
	config = Stage.fit(Stage.solid, caps)
	kit = Stage.kit(config)
	made = { pipelines: kit.shapes.map(|_| n), buffers: kit.buffers.map(|_| n), textures: kit.textures.map(|_| n), samplers: [n], groups: kit.groups.map(|_| n) }
	fit = Stage.fit_of(config, Opaque, Replace)
	{ stage: Stage.new(config).install(Stage.parts(config, n, made)), bytes: (fit.prelude.count_utf8_bytes() + fit.group0.len()).to_u32_wrap() }
}

turn : Model, U64 -> Model
turn = |{ stage, bytes }, _| {
	s = stage.turn().begin(Deep(Camera.look_at({ x: 0, y: 2, z: -9 }, { x: 0, y: 0, z: 0 })), { width: 1600, height: 900, scale: 2 }).finish()
	{ stage: s, bytes: bytes + s.commands().len().to_u32_wrap() }
}
