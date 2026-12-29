app [Model, main] {
	fluid: "../../../../packages/fluid/main.roc",
	gpu: "../../../../packages/gpu/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	stage: "../../../../packages/stage/main.roc",
}

import pf.App
import fluid.Dye
import fluid.Smoke
import gpu.Rg
import stage.Stage

# The case of `fluid`: two splats, a step of a `Smoke` with `n` cells, and its dye in the world
# and on the screen.

Fx : Smoke(U64, U64)

Model : { fx : Fx, pen : Pen, stage : Stage, handles : Dye.Handles }

# A command list with the methods of `core.Encoder` that a population calls.
Pen :: { words : List(U32) }.{
	new : U64 -> Pen
	new = |words| { words: List.with_capacity(words) }

	cleared : Pen -> Pen
	cleared = |{ words }| { words: words.clear() }

	len : Pen -> U64
	len = |pen| pen.words.len()

	u32 : Pen, U32 -> Pen
	u32 = |{ words }, w| { words: words.append(w) }

	write_header : Pen, U64, U64, U32 -> Pen
	write_header = |pen, buffer, offset, count| pen.u32(buffer.to_u32_wrap()).u32(offset.to_u32_wrap()).u32(count)

	dispatch_groups : Pen, U64, { x : U32, y : U32, z : U32 }, U32 -> Pen
	dispatch_groups = |pen, pipeline, groups, count| pen.u32(pipeline.to_u32_wrap()).u32(groups.x).u32(groups.y).u32(groups.z).u32(count)

	dispatch_indirect : Pen, U64, U64, U64, U32 -> Pen
	dispatch_indirect = |pen, pipeline, args, offset, count| pen.u32(pipeline.to_u32_wrap()).u32(args.to_u32_wrap()).u32(offset.to_u32_wrap()).u32(count)

	bind_at : Pen, U64, U64, U64 -> Pen
	bind_at = |pen, id, offset, size| pen.u32(id.to_u32_wrap()).u32(offset.to_u32_wrap()).u32(size.to_u32_wrap())

	padded : Pen, List(U8) -> Pen
	padded = |pen, entries| pen.u32(entries.len().to_u32_wrap())

	copy_buffer : Pen, U64, U64, U64, U64, U64 -> Pen
	copy_buffer = |pen, from, _, to, _, _| pen.u32(from.to_u32_wrap()).u32(to.to_u32_wrap())

	clear_buffer : Pen, U64, U64, U64 -> Pen
	clear_buffer = |pen, buffer, _, _| pen.u32(buffer.to_u32_wrap())

	read_buffer : Pen, U64, U64, U32, { tag : U32, stamp : U64 } -> Pen
	read_buffer = |pen, buffer, _, _, _| pen.u32(buffer.to_u32_wrap())
}

main : App(Model)
main = App.{ cases: 1, init, turn }

init : U64, U64 -> Model
init = |_, n| {
	cfg = Smoke.config((n // 10).to_u32_wrap(), 10)
	{
		fx: smoke(cfg),
		pen: Pen.new(8192),
		stage: Stage.new(Stage.light_solid).install(Stage.no_parts),
		handles: { world: 1, over: 2, records: 3, a: 4, b: 5 },
	}
}

smoke : Smoke.Config -> Fx
smoke = |cfg| {
	spec = Smoke.spec(cfg)
	graph = Smoke.graph(cfg)
	made = (Rg.layout(spec) ?? crash "fluid: layout").map_with_index(|_, i| { buf: 100 + i, id: 100 + i })
	store = Rg.from_buffers(spec, made) ?? crash "fluid: buffers"
	pipelines = graph.kernels.map_with_index(|_, i| 200 + i)
	compiled = Rg.compile(store, graph, Rg.default_limits, pipelines) ?? crash "fluid: graph"
	Smoke.from(cfg, store, compiled, { a: { buf: 100, id: 100 }, b: { buf: 101, id: 101 } }, 108)
}

turn : Model, U64 -> Model
turn = |{ fx, pen, stage, handles }, _| {
	(fx1, pen1) = fx.splat(pen.cleared(), { x: 3, y: 4, radius: 2, vx: 0, vy: 5, r: 1, g: 0, b: 0 })
	(fx2, pen2) = fx1.splat(pen1, { x: 6, y: 4, radius: 2, vx: 0, vy: 5, r: 0, g: 1, b: 0 })
	(fx3, pen3) = fx2.step(pen2, 0.016)
	if pen3.len() < 20 {
		crash "fluid: a turn wrote nothing"
	}
	eye = Deep({ eye: { x: 0, y: 0, z: -10 }, target: { x: 0, y: 0, z: 0 }, up: { x: 0, y: 1, z: 0 }, fovy: 1, near: 0.1, far: 1000 })
	sheet = { at: { x: 0, y: 0, z: 0 }, right: { x: 1, y: 0, z: 0 }, down: { x: 0, y: -1, z: 0 }, gain: 1, cover: 1 }
	drawn = stage.turn().begin(eye, { width: 100, height: 100, scale: 1 })
		|> Dye.draw(handles, fx3, Blend(1), sheet)
		|> Dye.draw(handles, fx3, Screen, sheet)
	{ fx: fx3, pen: pen3, stage: drawn.finish(), handles }
}
