app [Model, main] {
	auto: "../../../../packages/phys-auto/main.roc",
	cpu: "../../../../packages/phys-cpu/main.roc",
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	worker: "../../../../packages/phys-worker/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import auto.Auto
import cpu.CpuWorld
import cpu.Inline
import math.Quat
import phys.Phys
import phys.Sim
import phys.Wire
import worker.Service

# Characters that slide on ground that is too steep, with contacts and casts, on each backend that
# runs the CPU world. A cell has two ramps of 60 degrees that make a notch, a character and a
# ball in it, and a box on loaded ground under them that a push keeps awake. The characters jump out of the notch again and again. One more character rides a
# platform against a wall. Each step also asks for two rays and an overlap.
#
# | Case | Name | Backend |
# | --- | --- | --- |
# | 0 | inline | `Inline` |
# | 1 | worker | `Here`: `Service`, each step in parts on one lane, as in cases/phys-worker |
# | 2 | auto | `Auto` on its main arm |

Model : [OnInline(World(Inline)), OnHere(World(Here)), OnAuto(World(Auto({}, {})))]

World(b) : { sim : Sim(b), chars : List(Phys.Body), boxes : List(Phys.Body), deck : Phys.Body }

main : App(Model)
main = App.{ cases: 3, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	cells = n // 16
	config = { ..Phys.config(5 * cells.to_u32_wrap() + 8), geometry_cap: 1, asks_cap: 8, history: 2 }
	match case {
		0 => OnInline(fill(start_of(config, Inline.new([])), cells))
		1 => OnHere(fill(start_of(config, Here.new({ ..CpuWorld.pooled, pairs: 64, points: 64 })), cells))
		_ => OnAuto(fill(start_of(config, Auto.choose({ config, bodies: [] }, Ios, Err(Unavailable), Err(Unavailable), Inline.new([])) ?? crash "refused"), cells))
	}
}

turn : Model, U64 -> Model
turn = |m, _|
	match m {
		OnInline(w) => OnInline(inline_steps(w, frames))
		OnHere(w) => OnHere(here_steps(w, frames))
		OnAuto(w) => OnAuto(auto_steps(w, frames))
	}

## A turn has a jump of each character, its slide and its rest.
frames : U64
frames = 60

start_of : Phys.Config, b -> Sim(b) where [b.caps : b -> Phys.Caps]
start_of = |c, backend| Sim.start(c, backend) ?? crash "the world does not take this config"

ramp : F32, F32, F32 -> Phys.Spec
ramp = |x, z, side| {
	q = Quat.from_axis_angle({ x: 0, y: 0, z: 1 }, side * 1.0471976)
	pose = { x: x + side * 1.15, y: 1, z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }
	{ ..Phys.solid(Box({ hx: 2, hy: 0.1, hz: 1.5 }), pose), kind: Static }
}

hiker : F32, F32, F32 -> Phys.Spec
hiker = |x, y, z| { ..Phys.solid(Capsule({ r: 0.3, half: 0.5 }), { ..Phys.identity, x, y, z }), kind: Character }

deck_at : F32 -> Phys.Pose
deck_at = |x| { ..Phys.identity, x, y: -0.5, z: -10 }

fill : Sim(b), U64 -> World(b)
fill = |sim, cells| {
	(s0, deck) = sim.add({ ..Phys.solid(Box({ hx: 1, hy: 0.5, hz: 1 }), deck_at(0)), kind: Kinematic })
	(s1, rider) = s0.add(hiker(0.5, 0.81, -10))
	(s2, _) = s1.add({ ..Phys.solid(Box({ hx: 0.1, hy: 2, hz: 1 }), { ..Phys.identity, x: 1.2, y: 2.1, z: -10 }), kind: Static })
	(s3, land) = s2.load(Heights({ side: 40, step: 8, data: List.repeat(0, 4 * 40 * 40) }))
	(s4, _) = s3.add({ ..Phys.solid(Loaded(land ?? crash "geometry"), { ..Phys.identity, x: -20, y: -4, z: -20 }), kind: Static })
	var $sim = s4
	var $chars = List.with_capacity(cells + 1).append(rider ?? crash "full")
	var $boxes = List.with_capacity(cells)
	var $i = 0.U64
	while $i < cells {
		x = 8 * ($i % 32).to_f32()
		z = 4 * ($i // 32).to_f32()
		(a, _) = $sim.add(ramp(x, z, 1))
		(b, _) = a.add(ramp(x, z, -1))
		(c, body) = b.add(hiker(x - 0.4, 3, z))
		(d, _) = c.add(Phys.solid(Sphere({ r: 0.3 }), { ..Phys.identity, x: x + 0.3, y: 4, z: z + 1 }))
		(e, box) = d.add(Phys.solid(Box({ hx: 0.3, hy: 0.3, hz: 0.3 }), { ..Phys.identity, x: x + 4, y: -3.6, z }))
		$sim = e
		$boxes = $boxes.append(box ?? crash "full")
		$chars = $chars.append(body ?? crash "full")
		$i = $i + 1
	}
	{ sim: $sim, chars: $chars, boxes: $boxes, deck: deck ?? crash "full" }
}

## The drives and asks of a step.
play : Sim(b), List(Phys.Body), List(Phys.Body), Phys.Body -> Sim(b)
play = |sim, chars, boxes, deck| {
	k = sim.now() % frames
	walk = Move({ dx: if (k < 30) 1 else -1, dy: 5, dz: 0, jump: k == 5 })
	moved = chars.fold(sim, |s, body| s.drive(body, walk)).drive(deck, Place(deck_at(0.03 * (if (k < 30) k else 60 - k).to_f32())))
	slid = boxes.fold(moved, |s, body| s.drive(body, Push({ fx: if (k < 30) 2 else -2, fy: 0, fz: 0 })))
	from = { ..Phys.identity, x: 0, y: 6, z: 0 }
	down = { dx: 0, dy: -1, dz: 0, len: 20 }
	(s1, _) = slid.ask({ what: Ray(down), from, mask: 1, at: Now })
	(s2, _) = s1.ask({ what: Overlap({ r: 6 }), from, mask: 1, at: Now })
	(s3, _) = s2.ask({ what: Ray({ ..down, dy: -0.8, dx: 0.6 }), from, mask: 1, at: Now })
	s3
}

inline_steps : World(Inline), U64 -> World(Inline)
inline_steps = |w, left| {
	if left == 0 {
		return w
	}
	{ sim, chars, boxes, deck } = w
	(s1, _) = sim.turn(Vsync).take({}).gate()
	(s2, _) = play(s1, chars, boxes, deck).seal({})
	inline_steps({ sim: s2.take({}), chars, boxes, deck }, left - 1)
}

here_steps : World(Here), U64 -> World(Here)
here_steps = |w, left| {
	if left == 0 {
		return w
	}
	{ sim, chars, boxes, deck } = w
	(s1, _) = sim.turn(Vsync).take({}).gate()
	(s2, _) = play(s1, chars, boxes, deck).seal({})
	here_steps({ sim: s2.take({}), chars, boxes, deck }, left - 1)
}

auto_steps : World(Auto({}, {})), U64 -> World(Auto({}, {}))
auto_steps = |w, left| {
	if left == 0 {
		return w
	}
	{ sim, chars, boxes, deck } = w
	(s1, _) = sim.turn(Vsync).take(NoMail.none).gate()
	(s2, _) = play(s1, chars, boxes, deck).seal(NoPen.none)
	auto_steps({ sim: s2.take(NoMail.none), chars, boxes, deck }, left - 1)
}

## The pen and the mail of the main arm, which does not use them.
NoPen := [NoPen].{
	none : NoPen
	none = NoPen
	write_header : NoPen, {}, U64, U32 -> NoPen
	write_header = |p, _, _, _| p
	u32 : NoPen, U32 -> NoPen
	u32 = |p, _| p
	f32 : NoPen, F32 -> NoPen
	f32 = |p, _| p
	dispatch_groups : NoPen, {}, { x : U32, y : U32, z : U32 }, U32 -> NoPen
	dispatch_groups = |p, _, _, _| p
	dispatch_indirect : NoPen, {}, {}, U64, U32 -> NoPen
	dispatch_indirect = |p, _, _, _, _| p
	bind_at : NoPen, U64, U64, U64 -> NoPen
	bind_at = |p, _, _, _| p
	padded : NoPen, List(U8) -> NoPen
	padded = |p, _| p
	copy_buffer : NoPen, {}, U64, {}, U64, U64 -> NoPen
	copy_buffer = |p, _, _, _, _, _| p
	clear_buffer : NoPen, {}, U64, U64 -> NoPen
	clear_buffer = |p, _, _, _| p
	read_buffer : NoPen, {}, U64, U32, { tag : U32, stamp : U64 } -> NoPen
	read_buffer = |p, _, _, _, _| p
	post : NoPen, U32, U64, List(U8) -> NoPen
	post = |p, _, _, _| p
}

NoMail := [NoMail].{
	none : NoMail
	none = NoMail
	fold : NoMail, a, (a, { tag : U32, stamp : U64, frame : U64, status : U32, at : U64, len : U32 } -> a) -> a
	fold = |_, init_, _| init_
	u32_at : NoMail, U64 -> U32
	u32_at = |_, _| 0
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
