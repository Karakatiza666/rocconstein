app [Model, main] {
	cloth: "../../../../packages/cloth/main.roc",
	gpu: "../../../../packages/gpu/main.roc",
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	roc: "nightly-2026-12-16-0107675",
}

import pf.App
import cloth.Cloth
import gpu.Rg
import math.Vec3
import phys.Phys
import phys.Sim
import phys.Wire

# The case of `cloth`: two curtains in a world of `n` bodies, as in a game. A turn gathers the
# bodies near each curtain into one list, mirrors them as colliders, sets a new wind and steps.

Sheet : Cloth(U64, U64)

Model : { sim : Sim(Echo), left : Sheet, right : Sheet, pen : Pen, near : List((Phys.Body, Phys.Shape)), turns : U64 }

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

## A backend with no solver: each result has a pose for every slot, a hit, and `Broke` for each
## joint that can break.
Echo :: { count : U32, out : Wire.Writer, step : U64 }.{
	new : U32 -> Echo
	new = |count| { count, out: Wire.Writer.new(count.to_u64() * 64 + 4096), step: 0 }

	caps : Echo -> Phys.Caps
	caps = |_| {
		name: "echo",
		version: 1,
		determinism: Exact,
		dims3: True,
		shapes: [Sphere, Capsule, Mesh],
		joints: [Hinge, Motor],
		geometry: [Triangles, Heights],
		character: True,
		bullet: True,
		history: 0,
		min_latency: 1,
		capacity: 100000,
		restore: False,
		readback_bytes: 0,
	}

	send : Echo, {}, U64, List(U8) -> (Echo, {})
	send = |b, pen, step, batch| {
		{ count, out, step: _ } = b
		var $out = out.clear().begin(step, 0, 0)
		var $slot = 0.U32
		while $slot < count {
			$out = $out.moving({ slot: $slot, grounded: $slot == 0 }, { ..Phys.identity, x: ($slot % 7).to_f32() * 0.3 + (step % 5).to_f32() * 0.01 }, Phys.still)
			$slot = $slot + 1
		}
		var $at = Wire.first_record
		var $more = True
		while $more {
			match Wire.next(batch, $at) {
				Next(record, end) => {
					$at = end
					match record {
						Join(j) =>
							if j.spec.break_at != Never {
								$out = $out.event(Broke(j.joint))
							}
						_ => {}
					}
				}
				_ => {
					$more = False
				}
			}
		}
		hit = Hit({ a: Phys.Body.make(0, 0), b: Phys.Body.make(1, 0), impulse: 1, at: Vec3.zero, normal: Vec3.one })
		({ count, out: $out.event(hit).end(), step }, pen)
	}

	take : Echo, {}, a, (a, Wire.Arrival, Wire.Bytes -> a) -> (Echo, a)
	take = |b, _, acc, f| {
		{ count, out, step } = b
		if step == 0 {
			({ count, out, step }, acc)
		} else {
			bytes = out.bytes()
			seen = f(acc, { stamp: step, status: 200, at: 0, len: bytes.len().to_u32_wrap() }, Wire.Bytes.new(bytes))
			({ count, out, step: 0 }, seen)
		}
	}
}

sheet : Cloth.Config -> Sheet
sheet = |cfg| {
	spec = Cloth.spec(cfg)
	graph = Cloth.graph(cfg)
	made = (Rg.layout(spec) ?? crash "cloth: layout").map_with_index(|_, i| { buf: 100 + i, id: 100 + i })
	store = Rg.from_buffers(spec, made) ?? crash "cloth: buffers"
	pipelines = graph.kernels.map_with_index(|_, i| 200 + i)
	compiled = Rg.compile(store, graph, Rg.default_limits, pipelines) ?? crash "cloth: graph"
	Cloth.from(cfg, store, compiled, { a: { buf: 100, id: 100 }, b: { buf: 101, id: 101 } })
}

shape_of : U32 -> Phys.Shape
shape_of = |i|
	match i % 3 {
		0 => Sphere({ r: 0.5 })
		1 => Box({ hx: 0.5, hy: 0.4, hz: 0.3 })
		_ => Capsule({ r: 0.3, half: 0.4 })
	}

init : U64, U64 -> Model
init = |_, n| {
	count = n.to_u32_wrap()
	config = { ..Phys.config(count + 8), out: { poses: All, velocities: False } }
	sim = Sim.start(config, Echo.new(count)) ?? crash "refused"
	full = (0.U32).to(count - 1).fold(sim, |s, i| s.add(Phys.solid(shape_of(i), Phys.identity)).0)
	cfg = { ..Cloth.config(24, 24), substeps: 8, ground: Ground(0) }
	pen = Pen.new(1048576)
	left = sheet(cfg)
	right = sheet(cfg)
	ready = left.init(right.init(pen))
	{ sim: full, left, right, pen: ready, near: List.with_capacity(16), turns: 0 }
}

# The first 12 bodies.
gather : List((Phys.Body, Phys.Shape)), Sim(Echo) -> List((Phys.Body, Phys.Shape))
gather = |near, world|
	world.fold_bodies(
		near.clear(),
		|acc, body, _|
			if acc.len() < 12 {
				match world.shape(body) {
					Ok(shape) => acc.append((body, shape))
					Err(_) => acc
				}
			} else {
				acc
			},
	)

turn : Model, U64 -> Model
turn = |{ sim, left, right, pen, near, turns }, _| {
	(world, _) = sim.turn(Vsync).take({}).gate()
	wind = { x: (turns % 7).to_f32() * 0.1, y: 0, z: 1 }
	near1 = gather(near, world)
	(left1, pen1) = left.mirror_all(world, near1).set_wind(wind).step(pen.cleared(), 0.016)
	near2 = gather(near1, world)
	(right1, pen2) = right.mirror_all(world, near2).set_wind(wind).step(pen1, 0.016)
	(sealed, _) = world.seal({})
	{ sim: sealed, left: left1, right: right1, pen: pen2, near: near2, turns: turns + 1 }
}
