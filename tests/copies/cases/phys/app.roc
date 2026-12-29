app [Model, main] {
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import math.Vec3
import phys.Phys
import phys.Sim
import phys.Wire

# The cases of `phys`, in the order of bounds.txt. A turn is `frames` steps of a world with
# joints and geometry, on a backend that only answers.
#
# | Case | Name | What a step does |
# | --- | --- | --- |
# | 0 | calls | each call of `Sim` that writes a record, and the reads of one body |
# | 1 | broke | a new joint, which the backend breaks, and all events |

Model : { sim : Sim(Echo), first : Phys.Body, last : Phys.Body, joint : Phys.Joint, seen : U64 }

main : App(Model)
main = App.{ cases: 2, init, turn }

frames : U64
frames = 10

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
			$out = $out.moving({ slot: $slot, grounded: $slot == 0 }, { ..Phys.identity, x: $slot.to_f32() }, Phys.still)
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

ball : Phys.Spec
ball = Phys.solid(Sphere({ r: 0.5 }), Phys.identity)

init : U64, U64 -> Model
init = |_, n| {
	count = n.to_u32_wrap()
	config = { ..Phys.config(count + 8), joints_cap: count, geometry_cap: 4, out: { poses: All, velocities: True } }
	sim = Sim.start(config, Echo.new(count)) ?? crash "refused"
	(all, first, last) = (0.U32).to(count - 1).fold(
		(sim, Phys.Body.make(0, 0), Phys.Body.make(0, 0)),
		|(s, first, last), i| {
			(s1, got) = s.add(ball)
			body = got ?? crash "full"
			(s1, if (i == 0) body else first, body)
		},
	)
	(s2, got) = all.join(hinge(first, last, Never))
	{ sim: s2, first, last, joint: got ?? crash "joint", seen: 0 }
}

hinge : Phys.Body, Phys.Body, [Never, Impulse(F32)] -> Phys.JointSpec
hinge = |a, b, break_at| { a, b: To(b), on_a: Phys.identity, on_b: Phys.identity, kind: Hinge({ lo: 0, hi: 1, motor: Off }), collide: False, break_at }

heights : List(U8)
heights = List.repeat(0, 33 * 33 * 4)

turn : Model, U64 -> Model
turn = |m, case| steps(m, case, frames)

steps : Model, U64, U64 -> Model
steps = |m, case, left| {
	if left == 0 {
		return m
	}
	{ sim, first, last, joint, seen } = m
	(s1, _) = sim.turn(Vsync).take({}).gate()
	(s2, seen2) = if (case == 0) calls(s1, first, last, joint, seen) else broke(s1, first, last, seen)
	(s3, _) = s2.seal({})
	steps({ sim: s3, first, last, joint, seen: seen2 }, case, left - 1)
}

calls : Sim(Echo), Phys.Body, Phys.Body, Phys.Joint, U64 -> (Sim(Echo), U64)
calls = |sim, first, last, joint, seen| {
	stands = if (sim.grounded(first) ?? False) 1 else 0
	far = if ((sim.pose(last) ?? Phys.identity).x > (sim.velocity(last) ?? Phys.still).vx) 1 else 0
	(s1, ground) = sim.load(Heights({ side: 33, step: 1, data: heights }))
	geometry = ground ?? crash "geometry"
	(s2, floor) = s1.add({ ..Phys.solid(Loaded(geometry), Phys.identity), kind: Static })
	(s3, walker) = s2.add({ ..ball, kind: Character, walk: Phys.walk, velocity: Phys.still })
	body = walker ?? crash "walker"
	(s4, short) = s3.join(hinge(body, first, Never))
	(s5, _) = s4.join(hinge(body, last, Never))
	s6 = s5.steer(joint, Speed({ target: 1, max: 2 })).unjoin(short ?? crash "short").drive(first, Kick({ ix: 1, iy: 0, iz: 0 }))
	# The second joint of the walker goes with it.
	(s6.remove(body).remove(floor ?? crash "floor").unload(geometry), seen + stands + far)
}

broke : Sim(Echo), Phys.Body, Phys.Body, U64 -> (Sim(Echo), U64)
broke = |sim, first, last, seen| {
	seen2 = sim.fold_events(
		seen,
		|n, e|
			match e {
				Broke(_) => n + 1
				Hit(h) => if (h.normal.y > 0) n + 1 else n
				_ => n
			},
	)
	(s1, got) = sim.join(hinge(first, last, Impulse(1)))
	match got {
		Ok(_) => (s1, seen2)
		Err(_) => crash "joint slots leak"
	}
}
