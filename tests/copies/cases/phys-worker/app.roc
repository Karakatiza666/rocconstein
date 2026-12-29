app [Model, main] {
	cpu: "../../../../packages/phys-cpu/main.roc",
	pf: platform "../../platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	worker: "../../../../packages/phys-worker/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import cpu.CpuWorld
import phys.Phys
import phys.Sim
import phys.Wire
import worker.Service

# The case of `phys-worker`: columns of 4 boxes in place of a grid, on `Here`, a backend that runs
# `Service` with each step in parts on one lane (`Service.here`: `begin`, the parts, `resume`, as
# a host with a pool runs them). The bounds fork the narrow phase and the solve. The parts are
# written into the answers of the step before.

Model : List(Forked)

main : App(Model)
main = App.{ cases: 1, init, turn: |m, _| forked_turn(m) }

init : U64, U64 -> Model
init = |_, n| [forked_start(n * 2 // 5)]

phys_config : U32 -> Phys.Config
phys_config = |n| { ..Phys.config(n + 1), max_steps: 8, events_cap: 128, history: 0, keep: 0 }

start_of : Phys.Config, b -> Sim(b) where [b.caps : b -> Phys.Caps]
start_of = |c, backend| Sim.start(c, backend) ?? crash "the world does not take this config"

# The side of the square grid of `n` columns.
side_of : U64 -> U64
side_of = |n| {
	var $s = 1.U64
	while $s * $s < n {
		$s = $s + 1
	}
	$s
}

ball_spec : U64, U64 -> Phys.Spec
ball_spec = |i, s| {
	kind: Dynamic,
	shape: Sphere({ r: 0.5 }),
	material: 0,
	layer: 1,
	mask: 1,
	report: True,
	bullet: False,
	at: { ..Phys.identity, x: 1.2 * (i % s).to_f32(), y: 0.5, z: 1.2 * (i // s).to_f32() },
}

# Box i of the stacks: columns of 4 boxes of 1 m, each box on the one below it.
box_spec : U64, U64 -> Phys.Spec
box_spec = |i, s| {
	col = i // 4
	{
		..ball_spec(col, s),
		shape: Box({ hx: 0.5, hy: 0.5, hz: 0.5 }),
		at: { ..Phys.identity, x: 1.2 * (col % s).to_f32(), y: 0.5 + (i % 4).to_f32(), z: 1.2 * (col // s).to_f32() },
	}
}

slab_spec : U64 -> Phys.Spec
slab_spec = |s| {
	half = 0.6 * s.to_f32() + 1
	{ kind: Static, shape: Box({ hx: half, hy: 1, hz: half }), material: 0, layer: 1, mask: 1, report: False, bullet: False, at: { ..Phys.identity, x: half - 1, y: -1, z: half - 1 } }
}

Forked : { sim : Sim(Here) }

## Bounds that fork the narrow phase and the solve of the stacks at 400 and 4,000 boxes.
forked_bounds : CpuWorld.Forks
forked_bounds = { ..CpuWorld.pooled, pairs: 64, points: 64 }

forked_start : U64 -> Forked
forked_start = |n| {
	s = side_of((n + 3) // 4)
	(sim0, _) = start_of(phys_config(n.to_u32_wrap()), Here.new(forked_bounds)).add(slab_spec(s))
	var $sim = sim0
	var $i = 0.U64
	while $i < n {
		(sim1, _) = $sim.add(box_spec($i, s))
		$sim = sim1
		$i = $i + 1
	}
	{ sim: $sim }
}

forked_turn : List(Forked) -> List(Forked)
forked_turn = |list| {
	none = { sim: start_of(Phys.config(1), Here.new(forked_bounds)) }
	match list.replace(0, none) {
		Ok({ list: rest, prev }) => {
			{ sim } = prev
			(s1, _) = sim.turn(Vsync).take({}).gate()
			(s2, _) = s1.seal({})
			rest.set(0, { sim: s2.take({}) }) ?? []
		}
		Err(_) => list
	}
}

## A backend that runs the service of a Worker with its steps in parts, here: the answers of
## `Service.here` are copied into `got`, as a host copies them into the mail of the frame.
## `got` starts with one byte that is not read: `concat` onto an empty list would give the
## answer list itself, which the service keeps, and its next step would then copy it.
Here :: { service : Service, lane : CpuWorld.Lane, got : List(U8), arrivals : List(Wire.Arrival) }.{
	new : CpuWorld.Forks -> Here
	new = |forks| {
		service = (Service.start([]) ?? crash "no start").with_forks(forks)
		{ service, lane: Service.lane([]), got: List.with_capacity(65536).append(0), arrivals: List.with_capacity(8) }
	}

	caps : Here -> Phys.Caps
	caps = |_| CpuWorld.caps

	send : Here, p, U64, List(U8) -> (Here, p)
	send = |b, pen, step, batch| {
		{ service, lane, got, arrivals } = b
		start = got.len()
		(service2, lane2, answer) = Service.here(service, lane, batch)
		got2 = got.concat(answer)
		({ service: service2, lane: lane2, got: got2, arrivals: arrivals.append({ stamp: step, status: 200, at: start, len: answer.len().to_u32_wrap() }) }, pen)
	}

	take : Here, m, a, (a, Wire.Arrival, Wire.Bytes -> a) -> (Here, a)
	take = |b, _mail, acc, f| {
		{ service, lane, got, arrivals } = b
		if arrivals.is_empty() {
			return ({ service, lane, got, arrivals }, acc)
		}
		src = Wire.Bytes.new(got)
		acc2 = arrivals.fold(acc, |a, arrival| f(a, arrival, src))
		({ service, lane, got: got.take_first(1), arrivals: arrivals.clear() }, acc2)
	}
}
