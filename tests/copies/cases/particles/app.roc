app [Model, main] {
	gpu: "../../../../packages/gpu/main.roc",
	particles: "../../../../packages/particles/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
	stage: "../../../../packages/stage/main.roc",
}

import pf.App
import gpu.Rg
import particles.Particles
import stage.Stage

# The cases of `particles`, in the order of bounds.txt. A population has `n` slots.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | deep | a burst of `n` / 10 that wraps, 8 mirrors, a step, a draw |
# | 1 | contacts | the same in the plane with contacts |
# | 2 | picture | 4 steps with no burst and no mirror, and a draw over the picture |

Fx : Particles(U64, U64)

Model : { fx : Fx, pen : Pen, stage : Stage, handles : Particles.Handles, count : U32, seed : U32 }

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
main = App.{ cases: 3, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	base = { ..Particles.config(n.to_u32_wrap(), [Particles.style, { ..Particles.style, drag: 0.5 }]), walls: Walls({ low: { x: -5, y: -5, z: -5 }, high: { x: 5, y: 5, z: 5 } }) }
	cfg = if (case == 1) { ..base, space: Flat, contacts: Contacts({ stiffness: 0.2 }) } else base
	{
		fx: population(cfg),
		pen: Pen.new(8 * n + 4096),
		stage: Stage.new(Stage.flat).install(Stage.no_parts),
		handles: { world: 1, over: 2, records: 3, pages: 4, a: 5, b: 6 },
		count: (n // 10).to_u32_wrap(),
		seed: 0,
	}
}

population : Particles.Config -> Fx
population = |cfg| {
	spec = Particles.spec(cfg)
	graph = Particles.graph(cfg)
	made = (Rg.layout(spec) ?? crash "particles: layout").map_with_index(|_, i| { buf: 100 + i, id: 100 + i })
	store = Rg.from_buffers(spec, made) ?? crash "particles: buffers"
	pipelines = graph.kernels.map_with_index(|_, i| 200 + i)
	Particles.from(cfg, store, Rg.compile(store, graph, Rg.default_limits, pipelines) ?? crash "particles: graph")
}

turn : Model, U64 -> Model
turn = |{ fx, pen, stage, handles, count, seed }, case| {
	(fx1, pen1) = if (case == 2) steps(fx, pen.cleared(), 3) else shower(fx, pen.cleared(), count, seed)
	(fx2, pen2) = fx1.step(pen1, 0.016)
	if pen2.len() < 20 {
		crash "particles: a turn wrote nothing"
	}
	s0 = stage.turn().begin(Field({ width: 10, height: 10 }), { width: 100, height: 100, scale: 1 })
	drawn = Particles.draw(s0, handles, fx2, if (case == 2) Over else Blend(0)).finish()
	{ fx: fx2, pen: pen2, stage: drawn, handles, count, seed: seed + 1 }
}

steps : Fx, Pen, U32 -> (Fx, Pen)
steps = |fx, pen, left|
	if left == 0 {
		(fx, pen)
	} else {
		(fx1, pen1) = fx.step(pen, 0.016)
		steps(fx1, pen1, left - 1)
	}

shower : Fx, Pen, U32, U32 -> (Fx, Pen)
shower = |fx, pen, count, seed| {
	burst = {
		at: { x: 0, y: 1, z: 0 },
		toward: { x: 0, y: 1, z: 0 },
		spread: 0.5,
		speed: { min: 1, max: 4 },
		life: { min: 1, max: 2 },
		style: seed % 2,
		count: count + 1,
		seed,
	}
	(fx1, pen1) = fx.emit(pen, burst)
	(balls(fx1.clear_mirrors(), 0), pen1)
}

balls : Fx, U32 -> Fx
balls = |fx, i| if (i == 8) fx else balls(fx.mirror_at({ x: i.to_f32(), y: 0, z: 0, r: 0.5, vx: 0, vy: 1, vz: 0 }), i + 1)
