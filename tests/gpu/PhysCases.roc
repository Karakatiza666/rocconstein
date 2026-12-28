import conf.Rig
import conf.Scenes
import rbgpu.Cpu
import rbphys.Phys
import rbphys.Sim
import physgpu.GpuBack
import Holds
import Rec

## The cases of phys-gpu: two 2D and two 3D piles with rays, overlaps and a kinematic pusher,
## every 2D scene of phys-conformance, and its 3D scenes with a kinematic body that moves, a
## cube on slopes (static and sliding friction) and a flat landing (Move3).
PhysCases :: [].{}

# The drives and asks of one step, on a world after `gate`.
Play(s) : Sim(s), U64 -> Sim(s)

xy : F32, F32 -> Phys.Pose
xy = |x, y| { ..Phys.identity, x, y }

body : Phys.Kind, Phys.Shape, F32, F32, Bool -> Phys.Spec
body = |kind, shape, x, y, report| { kind, shape, material: 0, layer: 1, mask: 1, report, bullet: Bool.False, at: xy(x, y) }

# The records of all bodies for `Holds`, from their x. A slot with no body has the lowest F32.
bodies : GpuBack(Cpu.Buf, U32) -> Holds.Records
bodies = |back| {
	layout = GpuBack.body_layout(back.plan_of())
	{
		buffer: (back.store().current(GpuBack.stream_body) ?? crash "bodies").id,
		stride: layout.stride,
		first: 0,
		count: back.plan_of().capacity,
		at: 0,
		words: if (layout.stride == 76) 3 else 2,
		live: Float({ at: 0, low: -1.0e30, high: 1.0e30 }),
	}
}

# A turn stays a unit quaternion.
turns : Holds.Records -> List(Str)
turns = |r| if (r.stride == 76) [Holds.length("a turn has the length 1", { ..r, at: 12, words: 4 }, 0.99999, 1.00001)] else []

# Each body of a short scene is where it is on the CPU, to a centimetre.
in_place : Holds.Records -> List(Str)
in_place = |r| turns(r).append(Holds.place("the place of a body", r, 0.01))

# A pile does not sink into its floor, its walls or itself, and nothing flies off. Its bodies come
# after `first` others and get the radii `sizes`, for a box that of the ball inside it.
# `low` and `high`: the least and the most for the centres, on x and then on y.
Bin : { first : U32, sizes : List(F32), low : (F32, F32), high : (F32, F32), overlap : F32 }

in_bin : Holds.Records, Bin -> List(Str)
in_bin = |all, bin| {
	r = { ..all, first: bin.first, count: bin.sizes.len().to_u32_wrap() }
	speeds = { ..r, at: if (r.stride == 76) 28 else 8 }
	turns(all).concat([
		Holds.range("a body is between the walls", { ..r, words: 1 }, bin.low.0, bin.high.0),
		Holds.range("a body is above the floor", { ..r, at: 4, words: 1 }, bin.low.1, bin.high.1),
		Holds.gaps("bodies overlap", r, bin.sizes, bin.overlap),
		Holds.mean("the centre of the pile", r, 0.02),
		Holds.energy("the energy of the pile", speeds, 0.8, 1.2),
	])
}

# A world of `config` on the CPU executor, `steps` steps of `play`, and the case of them.
# `rules`: what the bodies keep after each step.
world : Str, Phys.Config, GpuBack.Options, U64, List(Phys.Spec), Play(GpuBack(Cpu.Buf, U32)), (Holds.Records -> List(Str)) -> Str
world = |name, config, options, steps, adds, play, rules| {
	r = GpuBack.cpu(config, options) ?? crash "cpu"
	handles = r.back.store().handles()
	var $s = Sim.start(config, r.back) ?? crash "start"
	for a in adds {
		(s1, _) = $s.add(a)
		$s = s1
	}
	var $rec = Rec.new(r.cpu)
	var $arrivals = Cpu.Arrivals.from_bytes([1, 0, 0, 0])
	var $frames = []
	var $step = 0.U64
	while $step < steps {
		(s1, _) = $s.turn(Vsync).take($arrivals).gate()
		(s2, rec) = play(s1, $step).seal($rec.cleared())
		(cpu, arrivals) = rec.executor().end_frame()
		$arrivals = arrivals
		$rec = rec.with_cpu(cpu)
		$frames = $frames.append($rec.frame_with(handles, rules(bodies(s2.backend_of()))))
		$s = s2
		$step = $step + 1
	}
	graph = GpuBack.graph(GpuBack.plan(config, options) ?? crash "plan")
	cpu = $rec.executor()
	Rec.case({ name: "phys-gpu ${name}", faults: cpu.faults().len(), kernels: graph.kernels, buffers: Rec.zeroed(cpu, handles), frames: $frames, extra: "" })
}

upto : U32 -> List(U32)
upto = |n| List.repeat({}, n.to_u64()).map_with_index(|_, i| i.to_u32_wrap())

# A pile of circles and boxes on a floor between two walls.
pile : Str, U32, U64 -> Str
pile = |name, count, steps| {
	config = { ..Phys.config(count + 4), dims: D2, gravity: { x: 0.0, y: -10.0, z: 0.0 }, step_ns: 16666667, events_cap: 64, asks_cap: 4, out: { poses: All, velocities: Bool.True } }
	options = { ..GpuBack.options, cell: 1.0, grid: { w: 16, h: 16 }, iterations: 6 }
	var $adds = [
		body(Static, Box({ hx: 8.0, hy: 0.5, hz: 1.0 }), 8.0, 0.0, Bool.True),
		body(Static, Box({ hx: 0.4, hy: 4.0, hz: 1.0 }), 0.5, 4.0, Bool.False),
		body(Static, Box({ hx: 0.4, hy: 4.0, hz: 1.0 }), 15.5, 4.0, Bool.False),
		{ ..body(Kinematic, Sphere({ r: 0.4 }), 2.0, 1.0, Bool.True), at: { ..xy(2.0, 1.0), qz: 0.3, qw: 0.954 } },
	]
	var $i = 0.U32
	while $i < count {
		x = 2.0 + (($i % 11).to_f32()) * 1.05 + (($i // 11) % 2).to_f32() * 0.3
		y = 1.5 + ($i // 11).to_f32() * 0.9
		shape = if ($i % 3 == 0) Box({ hx: 0.35, hy: 0.3, hz: 0.3 }) else Sphere({ r: 0.35 + ($i % 4).to_f32() * 0.03 })
		turned = { ..xy(x, y), qz: ($i % 5).to_f32() * 0.1, qw: 1.0 }
		$adds = $adds.append({ ..body(Dynamic, shape, x, y, $i % 2 == 0), at: turned })
		$i = $i + 1
	}
	sizes = upto(count).map(|i| if (i % 3 == 0) 0.3 else 0.35 + (i % 4).to_f32() * 0.03)
	world(name, config, options, steps, $adds, push_and_ask, |r| in_bin(r, { first: 4, sizes, low: (1.1, 0.7), high: (14.9, 12), overlap: 0.15 }))
}

# The kinematic body goes right through the pile; a ray and an overlap ask in every step.
push_and_ask : Sim(s), U64 -> Sim(s)
push_and_ask = |sim, step| {
	pusher = Phys.Body.make(3, 1)
	s1 = sim.drive(pusher, Place({ ..xy(2.0 + 0.025 * step.to_f32(), 1.0), qz: 0.3, qw: 0.954 }))
	(s2, _) = s1.ask({ what: Ray({ dx: 1.0, dy: -0.2, dz: 0.0, len: 30.0 }), from: xy(0.95, 6.0), mask: 1, at: Now })
	(s3, _) = s2.ask({ what: Overlap({ r: 0.5 }), from: xy(8.0, 1.2), mask: 1, at: Now })
	s3
}

at3 : F32, F32, F32, F32, F32, F32, F32 -> Phys.Pose
at3 = |x, y, z, qx, qy, qz, qw| {
	m = (qx * qx + qy * qy + qz * qz + qw * qw).sqrt()
	{ x, y, z, qx: qx / m, qy: qy / m, qz: qz / m, qw: qw / m }
}

box_at : Phys.Kind, Phys.Pose, F32, F32, F32, Bool -> Phys.Spec
box_at = |kind, at, hx, hy, hz, report| { kind, shape: Box({ hx, hy, hz }), material: 0, layer: 1, mask: 1, report, bullet: Bool.False, at }

# A 3D pile of turned boxes and spheres in a bin.
pile3d : Str, U32, U64 -> Str
pile3d = |name, count, steps| {
	config = { ..Phys.config(count + 6), gravity: { x: 0.0, y: -10.0, z: 0.0 }, step_ns: 16666667, events_cap: 64, asks_cap: 4, out: { poses: All, velocities: Bool.True } }
	options = { ..GpuBack.options, cell: 1.0, grid: { w: 8, h: 8 }, depth: 8, origin: { x: -4.0, y: -1.0 }, origin_z: -4.0, substeps: 8 }
	var $adds = [
		box_at(Static, at3(0.0, -0.5, 0.0, 0.0, 0.0, 0.0, 1.0), 4.0, 0.5, 4.0, Bool.True),
		box_at(Static, at3(-2.6, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0), 0.3, 1.5, 3.0, Bool.False),
		box_at(Static, at3(2.6, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0), 0.3, 1.5, 3.0, Bool.False),
		box_at(Static, at3(0.0, 1.0, -2.6, 0.0, 0.0, 0.0, 1.0), 3.0, 1.5, 0.3, Bool.False),
		box_at(Static, at3(0.0, 1.0, 2.6, 0.0, 0.0, 0.0, 1.0), 3.0, 1.5, 0.3, Bool.False),
		box_at(Kinematic, at3(-1.8, 0.4, 0.0, 0.0, 0.2, 0.0, 1.0), 0.3, 0.3, 0.3, Bool.True),
	]
	var $i = 0.U32
	while $i < count {
		x = -1.6 + (($i % 5).to_f32()) * 0.8 + (($i // 25) % 2).to_f32() * 0.2
		z = -1.6 + ((($i // 5) % 5).to_f32()) * 0.8
		y = 0.5 + ($i // 25).to_f32() * 0.75 + ($i % 3).to_f32() * 0.05
		turned = at3(x, y, z, ($i % 5).to_f32() * 0.1, ($i % 7).to_f32() * 0.07, ($i % 3).to_f32() * 0.15, 1.0)
		base = box_at(Dynamic, turned, 0.3, 0.2, 0.25, $i % 2 == 0)
		$adds = $adds.append(if ($i % 3 == 0) base else { ..base, shape: Sphere({ r: 0.25 + ($i % 4).to_f32() * 0.03 }) })
		$i = $i + 1
	}
	sizes = upto(count).map(|i| if (i % 3 == 0) 0.2 else 0.25 + (i % 4).to_f32() * 0.03)
	world(name, config, options, steps, $adds, push_and_ask3, |r| in_bin(r, { first: 6, sizes, low: (-2.12, 0.18), high: (2.12, 4), overlap: 0.02 }))
}

# The kinematic box moves and turns by `Place`; a ray with a z part and an overlap in every step.
push_and_ask3 : Sim(s), U64 -> Sim(s)
push_and_ask3 = |sim, step| {
	t = step.to_f32() * 0.03
	s1 = sim.drive(Phys.Body.make(5, 1), Place(at3(-1.8 + t, 0.4, 0.0, 0.0, 0.2 + t, 0.0, 1.0)))
	(s2, _) = s1.ask({ what: Ray({ dx: 1.0, dy: -0.3, dz: 0.2, len: 30.0 }), from: { ..Phys.identity, x: -2.2, y: 2.5, z: -0.5 }, mask: 1, at: Now })
	(s3, _) = s2.ask({ what: Overlap({ r: 0.4 }), from: { ..Phys.identity, x: 0.0, y: 0.5, z: 0.0 }, mask: 1, at: Now })
	s3
}

scene : Scenes.Scene -> Str
scene = |s| world("scene ${Scenes.name(s)}", Scenes.config(s), Rig.options, Scenes.steps(s), [], |sim, _| Scenes.play(sim, s), in_place)

# A 3D scene, with the grid that `Rig` gives it.
scene3 : Scenes.Scene -> Str
scene3 = |s| world("scene ${Scenes.name(s)}", Scenes.config(s), Rig.options_of(Scenes.config(s)), Scenes.steps(s), [], |sim, _| Scenes.play(sim, s), in_place)

# Two circles or spheres, and one in a small box, at one point or 1e-20 apart. A ray as short as
# that and an overlap ask at the same place. The square of such a distance is a denormal number,
# which a GPU can flush to 0.
meet : Str, Phys.Config, GpuBack.Options, F32 -> Str
meet = |name, base, options, off| {
	config = { ..base, gravity: { x: 0.0, y: 0.0, z: 0.0 }, step_ns: 16666667, events_cap: 16, asks_cap: 4, out: { poses: All, velocities: Bool.True } }
	ball = Sphere({ r: 0.3 })
	speck = 1.0e-20
	adds = [
		body(Dynamic, ball, 0.0, 0.0, Bool.True),
		body(Dynamic, ball, 0.0, off, Bool.True),
		body(Static, Box({ hx: speck, hy: speck, hz: speck }), 2.0, 0.0, Bool.True),
		body(Dynamic, ball, 2.0, off * 2, Bool.True),
	]
	asks = |sim, _| {
		(s1, _) = sim.ask({ what: Ray({ dx: 0.0, dy: off, dz: 0.0, len: 5.0 }), from: xy(0.0, -2.0), mask: 1, at: Now })
		(s2, _) = s1.ask({ what: Overlap({ r: 0.5 }), from: xy(2.0, off), mask: 1, at: Now })
		s2
	}
	world(name, config, options, 2, adds, asks, |r| turns(r).append(Holds.range("a body is finite", { ..r, live: All, words: r.stride // 4 }, -100, 100)))
}

meet2 : Str, F32 -> Str
meet2 = |name, off| meet("2D ${name}", { ..Phys.config(4), dims: D2 }, { ..GpuBack.options, cell: 1.0, grid: { w: 8, h: 8 } }, off)

meet3 : Str, F32 -> Str
meet3 = |name, off| meet("3D ${name}", Phys.config(4), { ..GpuBack.options, cell: 1.0, grid: { w: 8, h: 8 }, depth: 8, origin: { x: -4.0, y: -4.0 }, origin_z: -4.0 }, off)

expect {
	dbg meet2("on one point", 0)
	dbg meet2("1e-20 apart", 1.0e-20)
	dbg meet3("on one point", 0)
	dbg meet3("1e-20 apart", 1.0e-20)
	dbg pile("pile 24", 24, 40)
	dbg pile("pile 60", 60, 20)
	dbg pile3d("pile3d 30", 30, 40)
	dbg pile3d("pile3d 60", 60, 30)
	for s in Scenes.flat.concat(Scenes.gaps) {
		dbg scene(s)
	}
	dbg scene3(Crate3)
	dbg scene3(Carry3)
	dbg scene3(Slope3)
	dbg scene3(Move3)
	Bool.True
}
