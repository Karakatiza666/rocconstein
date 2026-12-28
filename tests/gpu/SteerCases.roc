import rbgpu.Cpu
import rbgpu.Rg
import crowd.Field
import crowd.Steer
import Holds
import Rec

## The cases of crowd steering: agents that follow the flow field of `Field` over a maze.
SteerCases :: [].{}

maze : U32, U32 -> List(U32)
maze = |width, height| {
	var $out = []
	var $y = 0.U32
	while $y < height {
		var $x = 0.U32
		while $x < width {
			gap = if (($x // 4) % 2 == 0) $y + 3 > height else $y < 3
			cost = if ($x % 4 == 3 and !gap) Field.wall else 1
			goals =
				if $x == 1 and $y == 1 {
					1
				} else if $x + 2 == width and $y + 2 == height {
					2
				} else {
					0
				}
			$out = $out.append(Field.cell(cost, goals))
			$x = $x + 1
		}
		$y = $y + 1
	}
	$out
}

agents : U32, U32, U32 -> List(Steer.Agent)
agents = |n, width, height| {
	var $out = []
	var $i = 0.U32
	while $i < n {
		x = ($i * 7) % (width * 4)
		y = ($i * 11) % (height * 4)
		$out = $out.append({ x: x.to_f32() / 4 + 0.13, y: y.to_f32() / 4 + 0.17, vx: 0, vy: 0, goal: $i % 3, look: $i })
		$i = $i + 1
	}
	$out
}

# No live agent leaves the field, passes the speed limit or walks over another one, and each is where
# it is on the CPU.
rules : Rg.Store(Cpu.Buf), Steer.Config, U32 -> List(Str)
rules = |store, c, count| {
	buffer = (store.current(Steer.agents_stream(c)) ?? crash "agents").id
	positions = { buffer, stride: 24, first: 0, count, at: 0, words: 2, live: Whole({ at: 16, low: 0, high: c.field.sets - 1 }) }
	[
		Holds.range("an agent is in the field, x", { ..positions, words: 1 }, c.radius, c.field.width.to_f32() - c.radius),
		Holds.range("an agent is in the field, y", { ..positions, at: 4, words: 1 }, c.radius, c.field.height.to_f32() - c.radius),
		Holds.length("the speed limit", { ..positions, at: 8 }, 0, c.speed * 1.000001),
		Holds.gaps("agents overlap", positions, List.repeat(c.radius, count.to_u64()), 0.4),
		Holds.place("the way of the agents", positions, 0.001),
	]
}

# `spare`: slots for more agents than `count`, which the agent passes do not run for.
steer : Str, U32, U32, U32, F32, F32, U64 -> Str
steer = |name, width, height, count, align, cohere, steps| steer_spare(name, width, height, count, 0, align, cohere, steps)

steer_spare : Str, U32, U32, U32, U32, F32, F32, U64 -> Str
steer_spare = |name, width, height, count, spare, align, cohere, steps|
	walk(name, width, height, agents(count, width, height), spare, align, cohere, steps, |store, c| rules(store, c, count))

walk : Str, U32, U32, List(Steer.Agent), U32, F32, F32, U64, (Rg.Store(Cpu.Buf), Steer.Config -> List(Str)) -> Str
walk = |name, width, height, all, spare, align, cohere, steps, holds| {
	count = all.len().to_u32_wrap()
	c = {
		field: { width, height, sets: 2, iterations: 8, count: Bool.True, latency: Fixed(1), max_steps: 4, tag: 9 },
		agents: count + spare,
		cell: 1,
		radius: 0.25,
		near: 1,
		speed: 4,
		response: 8,
		separation: 10,
		alignment: align,
		cohesion: cohere,
	}
	p = Steer.plan(c) ?? crash "plan"
	r = Cpu.start(p.spec, p.graph) ?? crash "start"
	ids = r.store.handles()
	var $store = r.store
	cells = Field.put_cells(r.store, Rec.new(r.cpu), maze(width, height))
	var $rec = Steer.put_agents(r.store, cells, c, 0, all)
	var $arrivals = Cpu.Arrivals.from_bytes([1, 0, 0, 0])
	var $frames = []
	var $step = 0.U64
	while $step < steps {
		(s1, _) = $store.turn(Vsync).take($arrivals).gate()
		written = Field.params(s1, Steer.params(s1, $rec, c, { count, dt: 1.0 / 30.0 }), c.field, $step == 0)
		(s2, rec) = s1.step(r.compiled, written)
		(cpu, arrivals) = rec.executor().end_frame()
		$arrivals = arrivals
		$rec = rec.with_cpu(cpu)
		$frames = $frames.append($rec.frame_with(ids, holds(s2, c)))
		$rec = $rec.cleared()
		$store = s2
		$step = $step + 1
	}
	cpu = $rec.executor()
	Rec.case({ name: "crowd steer ${name}", faults: cpu.faults().len(), kernels: p.graph.kernels, buffers: Rec.zeroed(cpu, ids), frames: $frames, extra: "" })
}

# Two agents at one point or 1e-20 apart. The square of such a distance is a denormal number,
# which a GPU can flush to 0.
meet : Str, F32 -> Str
meet = |name, off| {
	at = |y| { x: 1.5, y, vx: 0, vy: 0, goal: 0, look: 0 }
	finite = |store, c| [Holds.range("an agent is finite", { buffer: (store.current(Steer.agents_stream(c)) ?? crash "agents").id, stride: 24, first: 0, count: 2, at: 0, words: 4, live: All }, -10, 10)]
	walk(name, 8, 6, [at(0), at(off)], 0, 1, 1, 2, finite)
}

expect {
	dbg meet("on one point", 0)
	dbg meet("1e-20 apart", 1.0e-20)
	dbg steer("16x10, 40 agents", 16, 10, 40, 0, 0, 40)
	dbg steer("8x6, 80 agents, flocking", 8, 6, 80, 1, 1, 20)
	dbg steer_spare("16x10, 40 of 300 agents", 16, 10, 40, 260, 0, 0, 20)
	Bool.True
}
