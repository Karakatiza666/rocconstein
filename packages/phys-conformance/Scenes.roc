import cpu.Mesh
import math.Math
import math.Quat
import phys.Phys
import phys.Sim
import phys.Snapshot
import phys.Wire

## The scripted games of the suite. A script reads only the step number (and, for `Rewind`, the
## snapshot of an earlier step), so every backend and every latency gets the same batches.
Scenes :: [].{

	## The 2D scenes of `flat` run on every backend; those of `solid` only on the CPU world
	## (`Inline`, `Port`). `deep` are the 3D scenes with contacts that the GPU world runs too.
	## `gaps` shows where the GPU world differs from the CPU world today.
	Scene : [Fall, Drives, Rest, Shove, Touch, Asks, Slots, Pile, Coast, Steer, Solid, Walker, Bullet, Ground, Rewind, Weight, Teleport, Crowd, Heap3, Stack3, Slope3, Move3, Crate3, Queries3, Carry3, Descent, TooSteep, Stairs, ThinFloor, Roof, Notch, Tram, Lift, Turntable, Hop, Land, Links]

	## The 2D scenes of circles and boxes.
	flat : List(Scenes.Scene)
	flat = [Fall, Drives, Rest, Shove, Touch, Asks, Slots, Pile, Coast, Steer, Weight, Teleport]

	## The scenes that need the CPU world: 3D, characters, bullets, meshes, snapshots.
	solid : List(Scenes.Scene)
	solid = [Solid, Walker, Bullet, Ground, Rewind, Land, Links].concat(Scenes.walks).concat(Scenes.rides)

	## The walking rules of a character (`Phys.Walk`).
	walks : List(Scenes.Scene)
	walks = [Descent, TooSteep, Stairs, ThinFloor, Roof, Notch]

	## A character on a kinematic body that moves.
	rides : List(Scenes.Scene)
	rides = [Tram, Lift, Turntable, Hop]

	## The 3D scenes of spheres and boxes with contacts: every backend with `D3` runs them.
	deep : List(Scenes.Scene)
	deep = [Heap3, Stack3, Slope3, Move3, Crate3, Queries3, Carry3]

	## The known differences of the GPU world: each one is pinned by an expect.
	gaps : List(Scenes.Scene)
	gaps = [Crowd]

	name : Scenes.Scene -> Str
	name = |scene|
		match scene {
			Fall => "fall"
			Drives => "drives"
			Rest => "rest"
			Shove => "shove"
			Touch => "touch"
			Asks => "asks"
			Slots => "slots"
			Pile => "pile"
			Solid => "solid"
			Walker => "walker"
			Bullet => "bullet"
			Ground => "ground"
			Rewind => "rewind"
			Weight => "weight"
			Coast => "coast"
			Steer => "steer"
			Teleport => "teleport"
			Crowd => "crowd"
			Heap3 => "heap3"
			Stack3 => "stack3"
			Slope3 => "slope3"
			Move3 => "move3"
			Crate3 => "crate3"
			Queries3 => "queries3"
			Carry3 => "carry3"
			Descent => "descent"
			TooSteep => "too-steep"
			Stairs => "stairs"
			ThinFloor => "thin-floor"
			Roof => "roof"
			Notch => "notch"
			Tram => "tram"
			Lift => "lift"
			Turntable => "turntable"
			Hop => "hop"
			Land => "land"
			Links => "links"
		}

	## What the scene checks.
	claim : Scenes.Scene -> Str
	claim = |scene|
		match scene {
			Fall => "free flight under gravity gives the same path"
			Drives => "Push, Kick, Aim and Place act the same"
			Rest => "a circle and a box fall on a floor and stay there"
			Shove => "a kinematic body pushes a circle aside"
			Touch => "Begin and End events of a body that comes and goes"
			Asks => "rays and overlaps find the same body and point"
			Slots => "a removed body leaves the view and its slot is used again"
			Pile => "a pile in a bin stays in the bin"
			Solid => "a 3D pile with a capsule, events with impulses, past asks and state hashes"
			Walker => "a character walks, climbs and jumps"
			Bullet => "a fast bullet does not pass through a thin wall"
			Ground => "bodies rest on a static mesh"
			Rewind => "a snapshot restores a step and the world runs again from it"
			Weight => "one Kick gives a circle and a box the same speed: mass is the volume"
			Coast => "a kinematic body with no Place stays where it is"
			Steer => "Aim does nothing to a kinematic body"
			Teleport => "Place stops a moving dynamic body; a Kick of the same step stays"
			Crowd => "the GPU gives one contact per step to the lower slot of a pair"
			Heap3 => "turned boxes and spheres that fall into a bin stay in it and come to rest"
			Stack3 => "a stack of cubes stands"
			Slope3 => "a cube holds on a slope of 15 degrees and slides down one of 40"
			Move3 => "Place stops a rolling sphere and a sliding box, which then rest at the new pose"
			Crate3 => "a kinematic box pushes a sphere and a box along the floor"
			Queries3 => "rays, overlaps and Begin and End events at resting bodies in 3D"
			Carry3 => "a kinematic slab carries the cube that stands on it"
			Descent => "a character walks down 30 degrees at its level speed and stays on the ground"
			TooSteep => "a character cannot walk up a slope above its limit"
			Stairs => "a character climbs a step of 0.3 m and stops at one of 0.35 m"
			ThinFloor => "a character that falls at 200 m/s lands on a thin floor"
			Roof => "a roof ends a jump"
			Notch => "a character in a notch between two steep slopes stands and can jump out"
			Tram => "a platform that goes sideways carries a character, and its walk adds to that"
			Lift => "a character stays on an elevator that goes up and down"
			Turntable => "a character on a turntable goes around the axis and does not turn itself"
			Hop => "a character that jumps on a moving platform lands at the same place of it, and off the edge it keeps the velocity"
			Land => "bodies rest on a loaded height grid, and fall when it is unloaded"
			Links => "a ball joint, a hinge with a motor and a rope hold; a weak rope breaks"
		}

	steps : Scenes.Scene -> U64
	steps = |scene|
		match scene {
			Fall => 30
			Drives => 20
			Rest => 90
			Shove => 40
			Touch => 24
			Asks => 8
			Slots => 16
			Pile => 90
			Solid => 40
			Walker => 60
			Bullet => 20
			Ground => 60
			Rewind => 24
			Weight | Coast | Steer | Teleport => 8
			Crowd => 6
			Heap3 => 180
			Stack3 | Move3 => 120
			Slope3 => 90
			Crate3 => 60
			Queries3 | Carry3 => 90
			Descent | Stairs => 65
			TooSteep | Roof => 40
			ThinFloor => 20
			Notch => 130
			Tram | Lift | Turntable | Hop => 90
			Land | Links => 90
		}

	## The config of the scene at `Fixed(1)`.
	config : Scenes.Scene -> Phys.Config
	config = |scene| {
		base = { ..Phys.config(16), events_cap: 32, asks_cap: 4, out: { poses: All, velocities: Bool.True } }
		level = { ..base, dims: D2, gravity: { x: 0.0, y: -10.0, z: 0.0 } }
		match scene {
			Fall | Rest | Pile | Slots => level
			Drives | Shove | Touch | Asks | Weight | Coast | Steer | Teleport | Crowd => { ..level, gravity: { x: 0.0, y: 0.0, z: 0.0 } }
			Solid => { ..base, hash_every: 1, history: 16, keep: 4 }
			Walker | Bullet | Ground | Descent | TooSteep | Stairs | ThinFloor | Roof | Notch | Tram | Lift | Turntable | Hop => base
			Heap3 | Stack3 | Slope3 | Move3 | Crate3 | Queries3 | Carry3 => { ..base, gravity: { x: 0.0, y: -10.0, z: 0.0 } }
			Rewind => { ..base, hash_every: 1, history: 16, keep: 4 }
			Land => { ..base, geometry_cap: 2 }
			Links => { ..base, joints_cap: 8 }
		}
	}

	meshes : Scenes.Scene -> List(Mesh.Source)
	meshes = |scene|
		match scene {
			Ground => [
				{
					id: 3,
					points: [{ x: -10.0, y: 0.0, z: -10.0 }, { x: 10.0, y: 0.0, z: -10.0 }, { x: 10.0, y: 0.0, z: 10.0 }, { x: -10.0, y: 0.0, z: 10.0 }],
					triangles: [0, 2, 1, 0, 3, 2],
				},
			]
			_ => []
		}

	## The gameplay of the step being built.
	play : Sim(b), Scenes.Scene -> Sim(b)
	play = |s, scene|
		match scene {
			Fall => fall(s)
			Drives => drives(s)
			Rest => rest(s)
			Shove => shove(s)
			Touch => touch(s)
			Asks => asks(s)
			Slots => slots(s)
			Pile => pile(s)
			Solid => stack(s)
			Walker => walker(s)
			Bullet => bullet(s)
			Ground => ground(s)
			Rewind => rewind(s)
			Weight => weight(s)
			Coast => coast(s)
			Steer => steer(s)
			Teleport => teleport(s)
			Crowd => crowd(s)
			Heap3 => heap3(s)
			Stack3 => stack3(s)
			Slope3 => slope3(s)
			Move3 => move3(s)
			Crate3 => crate3(s)
			Queries3 => queries3(s)
			Carry3 => carry3(s)
			Descent => walks_on(s, [ramp(30.0), hiker(0.0, 0.8465)], { dx: 5.0, dy: 0.0, jump_at: 0 })
			TooSteep => walks_on(s, [ramp(60.0), hiker(0.0, 1.11)], { dx: -3.0, dy: 0.0, jump_at: 0 })
			Stairs => stairs(s)
			ThinFloor => walks_on(s, [solid_box(3.0, 0.01, 3.0, at(0.0, 0.0, 0.0)), { ..hiker(0.0, 30.0), velocity: { ..still, vy: -200.0 } }], { dx: 0.0, dy: 0.0, jump_at: 0 })
			Roof => walks_on(s, [solid_box(9.0, 1.0, 9.0, at(0.0, -1.0, 0.0)), hiker(0.0, 0.81), solid_box(9.0, 0.1, 9.0, at(0.0, 2.4, 0.0))], { dx: 0.0, dy: 8.0, jump_at: 5 })
			Notch => walks_on(s, [ramp(60.0), hiker(-0.4, 3.0), ramp(-60.0)], { dx: 0.0, dy: 5.0, jump_at: 120 })
			Tram => rides_on(s, |t| at(3.0 * t, 0.0, 0.0), |step| Move({ dx: 0.0, dy: 0.0, dz: if (step > 60) 1.0 else 0.0, jump: Bool.False }))
			Lift => rides_on(s, |t| at(0.0, 3.0 * Math.sin(3.0 * t), 0.0), |_| Move({ dx: 0.0, dy: 0.0, dz: 0.0, jump: Bool.False }))
			Turntable => rides_on(s, |t| { ..Phys.identity, qy: Math.sin(t), qw: Math.cos(t) }, |_| Move({ dx: 0.0, dy: 0.0, dz: 0.0, jump: Bool.False }))
			Hop => rides_on(s, |t| at(3.0 * t, 0.0, 0.0), |step| Move({ dx: if (step > 60) 6.0 else 0.0, dy: 4.0, dz: 0.0, jump: step == 10 }))
			Land => land(s)
			Links => links(s)
		}
}

at : F32, F32, F32 -> Phys.Pose
at = |x, y, z| { ..Phys.identity, x, y, z }

body : Phys.Kind, Phys.Shape, F32, F32, Bool -> Phys.Spec
body = |kind, shape, x, y, report| { kind, shape, material: 0, layer: 1, mask: 1, report, bullet: Bool.False, at: at(x, y, 0.0) }

circle : F32, F32, F32 -> Phys.Spec
circle = |x, y, r| body(Dynamic, Sphere({ r: r }), x, y, Bool.True)

square : F32, F32, F32 -> Phys.Spec
square = |x, y, h| body(Dynamic, Box({ hx: h, hy: h, hz: h }), x, y, Bool.True)

# The circle and the box of the scenes with forces; the box has the 2D depth of 1.
disc : F32, F32 -> Phys.Spec
disc = |x, y| circle(x, y, 0.75)

slice : F32, F32, F32 -> Phys.Spec
slice = |x, y, h| body(Dynamic, Box({ hx: h, hy: h, hz: 0.5 }), x, y, Bool.True)

kinematic : F32, F32, Bool -> Phys.Spec
kinematic = |x, y, report| body(Kinematic, Sphere({ r: 0.5 }), x, y, report)

wall : F32, F32, F32, F32 -> Phys.Spec
wall = |x, y, hx, hy| body(Static, Box({ hx, hy, hz: 1.0 }), x, y, Bool.False)

spawn : Sim(b), List(Phys.Spec) -> Sim(b)
spawn = |s, specs| {
	var $s = s
	for spec in specs {
		(next, _) = $s.add(spec)
		$s = next
	}
	$s
}

ask_all : Sim(b), List(Phys.Ask) -> Sim(b)
ask_all = |s, list| {
	var $s = s
	for query in list {
		(next, _) = $s.ask(query)
		$s = next
	}
	$s
}

# The handle of a body of step 1.
nth : U32 -> Phys.Body
nth = |slot| Phys.Body.make(slot, 0)

fall : Sim(b) -> Sim(b)
fall = |s| {
	step = s.now()
	if step == 1 {
		spawn(s, [circle(2.0, 10.0, 0.5), square(6.0, 12.0, 0.4), disc(10.0, 8.0)])
	} else if step == 3 {
		s.drive(nth(2), Kick({ ix: 0.5, iy: 1.0, iz: 0.0 }))
	} else {
		s
	}
}

drives : Sim(b) -> Sim(b)
drives = |s| {
	step = s.now()
	if step == 1 {
		spawn(s, [disc(2.0, 2.0), disc(6.0, 2.0), kinematic(10.0, 2.0, Bool.False), disc(2.0, 8.0), disc(14.0, 8.0)])
	} else {
		pushed =
			if step <= 6 {
				s.drive(nth(0), Push({ fx: 4.0, fy: 1.0, fz: 0.0 })).drive(nth(3), Aim({ vx: 3.0, vy: 0.0, vz: 0.0, max_force: 6.0 }))
			} else if step == 8 {
				s.drive(nth(1), Kick({ ix: 1.0, iy: -0.5, iz: 0.0 }))
			} else if step == 12 {
				s.drive(nth(4), Place(at(12.0, 6.0, 0.0)))
			} else {
				s
			}
		# A kinematic body moves by a `Place` in each step.
		pushed.drive(nth(2), Place(at(10.0, 2.0 + step.to_f32() * 0.05, 0.0)))
	}
}

rest : Sim(b) -> Sim(b)
rest = |s|
	if s.now() == 1 {
		spawn(s, [circle(6.0, 2.0, 0.5), slice(10.0, 2.5, 0.4), wall(8.0, 0.0, 12.0, 0.5)])
	} else {
		s
	}

shove : Sim(b) -> Sim(b)
shove = |s| {
	step = s.now()
	if step == 1 {
		spawn(s, [kinematic(3.0, 5.0, Bool.True), disc(5.5, 5.0)])
	} else {
		# 3 m/s for 30 steps, then it stays.
		s.drive(nth(0), Place(at(3.0 + step.min(30).to_f32() * 0.05, 5.0, 0.0)))
	}
}

# A kinematic body goes to the other one, away, to it again, and then it is removed.
touch : Sim(b) -> Sim(b)
touch = |s| {
	step = s.now()
	if step == 1 {
		spawn(s, [kinematic(5.0, 5.0, Bool.True), kinematic(8.0, 5.0, Bool.False)])
	} else if step == 19 {
		s.remove(nth(1))
	} else {
		near = (step >= 4 and step < 9) or (step >= 14 and step < 19)
		s.drive(nth(1), Place(at(if (near) 5.9 else 8.0, 5.0, 0.0))).drive(nth(0), Place(at(5.0, 5.0, 0.0)))
	}
}

ray : F32, F32, F32, F32, F32 -> Phys.Ask
ray = |x, y, dx, dy, len| { what: Ray({ dx, dy, dz: 0.0, len }), from: at(x, y, 0.0), mask: 1, at: Now }

overlap : F32, F32, F32 -> Phys.Ask
overlap = |x, y, r| { what: Overlap({ r: r }), from: at(x, y, 0.0), mask: 1, at: Now }

asks : Sim(b) -> Sim(b)
asks = |s| {
	step = s.now()
	if step == 1 {
		spawn(s, [body(Static, Box({ hx: 1.0, hy: 1.0, hz: 1.0 }), 5.0, 5.0, Bool.False), body(Static, Sphere({ r: 0.5 }), 9.0, 5.0, Bool.False)])
	} else if step == 2 {
		ask_all(s, [ray(0.0, 5.0, 1.0, 0.0, 20.0), ray(9.0, 10.0, 0.0, -1.0, 20.0), ray(0.0, 8.0, 1.0, 0.0, 20.0), overlap(5.0, 6.25, 0.5)])
	} else {
		s
	}
}

slots : Sim(b) -> Sim(b)
slots = |s| {
	step = s.now()
	if step == 1 {
		spawn(s, [circle(2.0, 6.0, 0.5), circle(5.0, 6.0, 0.5), circle(8.0, 6.0, 0.5)])
	} else if step == 5 {
		s.remove(nth(1))
	} else if step == 8 {
		spawn(s, [circle(11.0, 6.0, 0.5)])
	} else {
		s
	}
}

pile : Sim(b) -> Sim(b)
pile = |s|
	if s.now() == 1 {
		spawn(
			s,
			[
				circle(2.0, 2.0, 0.4),
				circle(3.1, 3.0, 0.4),
				circle(2.3, 4.2, 0.4),
				square(5.0, 2.0, 0.35),
				square(5.1, 3.2, 0.35),
				circle(7.0, 2.5, 0.4),
				circle(7.3, 3.8, 0.4),
				wall(5.0, 0.0, 5.0, 0.5),
				wall(0.5, 3.0, 0.3, 3.0),
				wall(9.5, 3.0, 0.3, 3.0),
			],
		)
	} else {
		s
	}

slab : Phys.Spec
slab = wall(0.0, -1.0, 10.0, 1.0)

stack : Sim(b) -> Sim(b)
stack = |s| {
	step = s.now()
	if step == 1 {
		spawn(
			s,
			[
				{ ..slab, shape: Box({ hx: 10.0, hy: 1.0, hz: 10.0 }) },
				{ ..circle(0.0, 1.0, 0.5), at: at(0.0, 1.0, 0.0) },
				{ ..square(0.3, 2.2, 0.4), at: { ..at(0.3, 2.2, 0.2), qx: Quat.from_yaw(0.4).x, qy: Quat.from_yaw(0.4).y, qz: Quat.from_yaw(0.4).z, qw: Quat.from_yaw(0.4).w } },
				{ ..circle(0.0, 3.5, 0.5), shape: Capsule({ r: 0.3, half: 0.4 }), at: at(-0.2, 3.5, 0.1) },
			],
		)
	} else if step == 12 {
		s.drive(nth(1), Kick({ ix: 0.4, iy: 1.5, iz: -0.3 }))
	} else if step == 20 {
		ask_all(s, [ray(0.0, 10.0, 0.0, -1.0, 20.0), { ..overlap(0.0, 0.0, 3.0), at: Past(10) }])
	} else {
		s
	}
}

walker : Sim(b) -> Sim(b)
walker = |s| {
	step = s.now()
	if step == 1 {
		spawn(
			s,
			[
				{ ..slab, shape: Box({ hx: 10.0, hy: 1.0, hz: 10.0 }) },
				body(Static, Box({ hx: 1.0, hy: 0.15, hz: 2.0 }), 2.0, 0.15, Bool.False),
				body(Character, Capsule({ r: 0.3, half: 0.5 }), 0.0, 1.0, Bool.True),
			],
		)
	} else {
		jump = step == 40
		s.drive(nth(2), Move({ dx: 2.5, dy: if (jump) 5.0 else 0.0, dz: 0.5, jump }))
	}
}

still : Phys.Velocity
still = { vx: 0.0, vy: 0.0, vz: 0.0, wx: 0.0, wy: 0.0, wz: 0.0 }

solid_box : F32, F32, F32, Phys.Pose -> Phys.Spec
solid_box = |hx, hy, hz, pose| { ..body(Static, Box({ hx, hy, hz }), 0.0, 0.0, Bool.False), at: pose }

hiker : F32, F32 -> Phys.Spec
hiker = |x, y| body(Character, Capsule({ r: 0.3, half: 0.5 }), x, y, Bool.False)

## A slab whose top goes through the origin and falls toward +x by `degrees`.
ramp : F32 -> Phys.Spec
ramp = |degrees| {
	q = Quat.from_axis_angle({ x: 0.0, y: 0.0, z: -1.0 }, degrees * 0.017453293)
	p = Quat.rotate({ x: 0.0, y: -1.0, z: 0.0 }, q)
	solid_box(20.0, 1.0, 5.0, { x: p.x, y: p.y, z: p.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w })
}

## The bodies at step 1. Then the character in slot 1 walks, and jumps at one step.
walks_on : Sim(b), List(Phys.Spec), { dx : F32, dy : F32, jump_at : U64 } -> Sim(b)
walks_on = |s, specs, walk| {
	step = s.now()
	if step == 1 {
		spawn(s, specs)
	} else {
		s.drive(nth(1), Move({ dx: walk.dx, dy: walk.dy, dz: 0.0, jump: step == walk.jump_at }))
	}
}

## A slab of 6 m, its top at y = 0.5, and a character 2 m from its centre. From step 2 on the
## slab takes the pose `path` of the time since step 1.
rides_on : Sim(b), (F32 -> Phys.Pose), (U64 -> Phys.Drive) -> Sim(b)
rides_on = |s, path, walk| {
	step = s.now()
	if step == 1 {
		spawn(s, [{ ..solid_box(3.0, 0.5, 3.0, at(0.0, 0.0, 0.0)), kind: Kinematic }, hiker(2.0, 1.3001)])
	} else {
		s.drive(nth(0), Place(path((step - 1).to_f32() / 60.0))).drive(nth(1), walk(step))
	}
}

# Slot 1 climbs the step in its way, slot 2 does not.
stairs : Sim(b) -> Sim(b)
stairs = |s|
	if s.now() == 1 {
		spawn(
			s,
			[
				solid_box(9.0, 1.0, 9.0, at(0.0, -1.0, 0.0)),
				{ ..hiker(0.0, 0.81), at: at(0.0, 0.81, -2.0) },
				{ ..hiker(0.0, 0.81), at: at(0.0, 0.81, 2.0) },
				solid_box(3.0, 0.15, 1.0, at(4.0, 0.15, -2.0)),
				solid_box(3.0, 0.175, 1.0, at(4.0, 0.175, 2.0)),
			],
		)
	} else {
		walk = Move({ dx: 3.0, dy: 0.0, dz: 0.0, jump: Bool.False })
		s.drive(nth(1), walk).drive(nth(2), walk)
	}

# A grid of 5 by 5 samples, 2 m apart, 0.5 m high at the middle. A capsule walks over it.
land : Sim(b) -> Sim(b)
land = |s| {
	step = s.now()
	if step == 1 {
		heights = List.repeat(0, 25).map_with_index(|_, i| if (i == 12) 0.5.F32 else 0.0).fold([], |b, h| Wire.put_f32(b, h))
		match s.load(Heights({ side: 5, step: 2.0, data: heights })) {
			(s1, Ok(g)) => spawn(s1, [{ ..body(Static, Loaded(g), 0.0, 0.0, Bool.False), at: at(-4.0, 0.0, -4.0) }, hiker(-3.0, 0.81), { ..circle(0.0, 1.5, 0.4), at: at(1.0, 1.5, 2.5) }, { ..square(0.0, 1.5, 0.3), at: at(-3.0, 1.0, 3.0) }])
			(s1, Err(_)) => s1
		}
	} else if step == 70 {
		s.unload(Phys.Geometry.make(0, 0))
	} else {
		s.drive(nth(1), Move({ dx: 3.0, dy: 0.0, dz: 0.0, jump: Bool.False }))
	}
}

# Slot 0: a hook. 1 and 2: a double pendulum. 3: an arm on a hinge with a motor, which turns the
# other way from step 45 on. 4: a weight on a rope. 5: a weight on a rope that is too weak.
links : Sim(b) -> Sim(b)
links = |s| {
	step = s.now()
	if step == 1 {
		s1 = spawn(
			s,
			[
				solid_box(0.1, 0.1, 0.1, at(0.0, 5.0, 0.0)),
				circle(1.0, 5.0, 0.2),
				circle(2.0, 5.0, 0.2),
				{ ..circle(0.0, 0.0, 0.2), shape: Box({ hx: 0.5, hy: 0.1, hz: 0.1 }), at: at(0.5, 5.0, 3.0) },
				circle(4.0, 4.0, 0.2),
				circle(6.0, 4.0, 0.2),
			],
		)
		free = Ball({ swing: 3.2, twist: 3.2 })
		[
			{ a: nth(1), b: To(nth(0)), on_a: at(-1.0, 0.0, 0.0), on_b: at(0.0, 0.0, 0.0), kind: free, collide: Bool.False, break_at: Never },
			{ a: nth(2), b: To(nth(1)), on_a: at(-1.0, 0.0, 0.0), on_b: at(0.0, 0.0, 0.0), kind: free, collide: Bool.False, break_at: Never },
			{ a: nth(3), b: World, on_a: at(-0.5, 0.0, 0.0), on_b: at(0.0, 5.0, 3.0), kind: Hinge({ lo: -4.0, hi: 4.0, motor: Speed({ target: 1.0, max: 100.0 }) }), collide: Bool.True, break_at: Never },
			{ a: nth(4), b: World, on_a: at(0.0, 0.0, 0.0), on_b: at(4.0, 5.0, 0.0), kind: Rope({ min: 0.0, max: 1.5, spring: Hard }), collide: Bool.True, break_at: Never },
			{ a: nth(5), b: World, on_a: at(0.0, 0.0, 0.0), on_b: at(6.0, 5.0, 0.0), kind: Rope({ min: 0.0, max: 1.5, spring: Hard }), collide: Bool.True, break_at: Impulse(0.01) },
		].fold(s1, |x, spec| x.join(spec).0)
	} else if step == 45 {
		s.steer(Phys.Joint.make(2, 0), Speed({ target: -1.0, max: 100.0 }))
	} else {
		s
	}
}

bullet : Sim(b) -> Sim(b)
bullet = |s| {
	step = s.now()
	if step == 1 {
		spawn(
			s,
			[
				body(Static, Box({ hx: 0.05, hy: 3.0, hz: 3.0 }), 5.0, 2.0, Bool.True),
				{ ..circle(0.0, 2.0, 0.1), bullet: Bool.True },
			],
		)
	} else if step == 2 {
		s.drive(nth(1), Kick({ ix: 4.0, iy: 0.0, iz: 0.0 }))
	} else {
		s
	}
}

ground : Sim(b) -> Sim(b)
ground = |s|
	if s.now() == 1 {
		spawn(
			s,
			[
				body(Static, Mesh(3), 0.0, 0.0, Bool.False),
				{ ..circle(0.0, 1.5, 0.5), at: at(1.0, 1.5, 2.0) },
				{ ..square(0.0, 2.0, 0.4), at: at(-2.0, 2.0, -1.0) },
			],
		)
	} else {
		s
	}

## A body higher than it was, in a snapshot.
lifted : List(U8) -> List(U8)
lifted = |bytes|
	match Snapshot.decode(bytes) {
		Ok(world) => Snapshot.encode({ ..world, bodies: world.bodies.map(|b| if (b.slot == 1) { ..b, pose: { ..b.pose, y: b.pose.y + 2.0 } } else b) })
		Err(_) => bytes
	}

# A snapshot of step 8; at step 14 it is changed and used to correct step 8.
rewind : Sim(b) -> Sim(b)
rewind = |s| {
	step = s.now()
	if step == 1 {
		stack(s)
	} else if step == 8 {
		(next, _) = s.snapshot()
		next
	} else if step == 14 {
		(taken, got) = s.take_snapshot()
		match got {
			Snapshot(snap) => taken.correct(snap.step, lifted(snap.bytes))
			NoSnapshot => taken
		}
	} else {
		s
	}
}

weight : Sim(b) -> Sim(b)
weight = |s|
	if s.now() == 1 {
		spawn(s, [circle(2.0, 2.0, 0.5), square(2.0, 5.0, 0.3)])
	} else if s.now() == 2 {
		s.drive(nth(0), Kick({ ix: 1.0, iy: 0.0, iz: 0.0 })).drive(nth(1), Kick({ ix: 1.0, iy: 0.0, iz: 0.0 }))
	} else {
		s
	}

coast : Sim(b) -> Sim(b)
coast = |s|
	if s.now() == 1 {
		spawn(s, [kinematic(2.0, 2.0, Bool.False)])
	} else if s.now() == 2 {
		s.drive(nth(0), Place(at(2.1, 2.0, 0.0)))
	} else {
		s
	}

steer : Sim(b) -> Sim(b)
steer = |s|
	if s.now() == 1 {
		spawn(s, [kinematic(2.0, 2.0, Bool.False)])
	} else if s.now() == 2 {
		s.drive(nth(0), Aim({ vx: 1.0, vy: 0.0, vz: 0.0, max_force: 0.0 }))
	} else {
		s
	}

teleport : Sim(b) -> Sim(b)
teleport = |s|
	if s.now() == 1 {
		spawn(s, [disc(2.0, 2.0), disc(2.0, 6.0)])
	} else if s.now() == 2 {
		s.drive(nth(0), Kick({ ix: 3.0, iy: 0.0, iz: 0.0 })).drive(nth(1), Kick({ ix: 3.0, iy: 0.0, iz: 0.0 }))
	} else if s.now() == 5 {
		kicked = s.drive(nth(1), Kick({ ix: 1.0, iy: 0.0, iz: 0.0 }))
		kicked.drive(nth(0), Place(at(8.0, 2.0, 0.0))).drive(nth(1), Place(at(8.0, 6.0, 0.0)))
	} else {
		s
	}

# The floor, in slot 0, is the lower slot of both contacts.
crowd : Sim(b) -> Sim(b)
crowd = |s|
	if s.now() == 1 {
		spawn(s, [body(Static, Box({ hx: 8.0, hy: 0.5, hz: 1.0 }), 8.0, 0.0, Bool.True), disc(4.0, 1.25), disc(10.0, 1.25)])
	} else {
		s
	}

# The 3D scenes. A static box whose top face is the floor y = 0.
floor3 : Phys.Spec
floor3 = body3(Static, Box({ hx: 10.0, hy: 1.0, hz: 10.0 }), at(0.0, -1.0, 0.0), Bool.False)

body3 : Phys.Kind, Phys.Shape, Phys.Pose, Bool -> Phys.Spec
body3 = |kind, shape, pose, report| { kind, shape, material: 0, layer: 1, mask: 1, report, bullet: Bool.False, at: pose }

cube3 : F32, F32, F32, F32 -> Phys.Spec
cube3 = |x, y, z, h| body3(Dynamic, Box({ hx: h, hy: h, hz: h }), at(x, y, z), Bool.False)

ball3 : F32, F32, F32, F32 -> Phys.Spec
ball3 = |x, y, z, r| body3(Dynamic, Sphere({ r: r }), at(x, y, z), Bool.False)

# A pose turned about the axis (x, y, z) by the quaternion parts of half the angle.
turned : Phys.Pose, F32, F32, F32, F32 -> Phys.Pose
turned = |p, qx, qy, qz, qw| { ..p, qx, qy, qz, qw }

# A bin 3 m by 3 m on the floor, and boxes and spheres that fall into it, some turned.
heap3 : Sim(b) -> Sim(b)
heap3 = |s|
	if s.now() == 1 {
		side = |x, z, hx, hz| body3(Static, Box({ hx, hy: 1.0, hz }), at(x, 1.0, z), Bool.False)
		tilt = |spec| { ..spec, at: turned(spec.at, 0.18257419, 0.36514837, 0.0, 0.91287093) }
		spawn(
			s,
			[
				floor3,
				side(-1.75, 0.0, 0.25, 2.0),
				side(1.75, 0.0, 0.25, 2.0),
				side(0.0, -1.75, 1.5, 0.25),
				side(0.0, 1.75, 1.5, 0.25),
				cube3(-0.8, 0.5, -0.6, 0.35),
				tilt(cube3(0.3, 1.6, 0.4, 0.35)),
				ball3(0.8, 0.6, -0.7, 0.35),
				ball3(-0.5, 2.6, 0.5, 0.35),
				tilt(cube3(0.6, 3.6, -0.2, 0.3)),
				ball3(-0.1, 4.6, -0.1, 0.3),
				tilt(cube3(-0.3, 5.6, 0.2, 0.3)),
				ball3(0.2, 6.6, 0.3, 0.3),
			],
		)
	} else {
		s
	}

# Four cubes of side 1 on the floor, each a little to the side of the one below.
stack3 : Sim(b) -> Sim(b)
stack3 = |s|
	if s.now() == 1 {
		spawn(s, [floor3, cube3(0.0, 0.5, 0.0, 0.5), cube3(0.05, 1.5, 0.02, 0.5), cube3(-0.03, 2.5, -0.02, 0.5), cube3(0.02, 3.5, 0.0, 0.5)])
	} else {
		s
	}

# Two slabs turned about z, far apart on z, each with a cube of side 1 resting on it: the cube
# of slot 1 at 15 degrees holds (friction 0.5 > tan 15), that of slot 3 at 40 degrees slides.
slope3 : Sim(b) -> Sim(b)
slope3 = |s|
	if s.now() == 1 {
		slab3 = |z, sn, cs| body3(Static, Box({ hx: 6.0, hy: 0.5, hz: 2.0 }), turned(at(0.0, 0.0, z), 0.0, 0.0, sn, cs), Bool.False)
		# The centre of the cube is 1 m above that of the slab along its normal (nx, ny).
		on = |z, nx, ny, sn, cs| body3(Dynamic, Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), turned(at(nx, ny, z), 0.0, 0.0, sn, cs), Bool.False)
		spawn(
			s,
			[
				slab3(-4.0, 0.13052619, 0.99144486),
				on(-4.0, -0.25881905, 0.96592583, 0.13052619, 0.99144486),
				slab3(4.0, 0.34202014, 0.93969262),
				on(4.0, -0.64278761, 0.76604444, 0.34202014, 0.93969262),
			],
		)
	} else {
		s
	}

# A sphere and a box slide on the floor; at step 30 each is placed elsewhere while it moves.
move3 : Sim(b) -> Sim(b)
move3 = |s| {
	step = s.now()
	if step == 1 {
		spawn(s, [floor3, ball3(-3.0, 0.5, -2.0, 0.5), cube3(-3.0, 0.5, 2.0, 0.5)])
	} else if step == 10 {
		s.drive(nth(1), Kick({ ix: 1.5, iy: 0.0, iz: 0.0 })).drive(nth(2), Kick({ ix: 4.0, iy: 0.0, iz: 0.0 }))
	} else if step == 30 {
		s.drive(nth(1), Place(at(3.0, 0.5, -2.0))).drive(nth(2), Place(at(3.0, 1.5, 2.0)))
	} else {
		s
	}
}

# A kinematic box moves 1 m/s along x for 40 steps into a sphere and a box, then stays.
crate3 : Sim(b) -> Sim(b)
crate3 = |s| {
	step = s.now()
	if step == 1 {
		spawn(
			s,
			[
				floor3,
				body3(Kinematic, Box({ hx: 0.5, hy: 0.5, hz: 1.5 }), at(-1.0, 0.5, 0.0), Bool.False),
				ball3(0.0, 0.4, -0.8, 0.4),
				cube3(0.0, 0.4, 0.8, 0.4),
			],
		)
	} else {
		s.drive(nth(1), Place(at(-1.0 + step.min(40).to_f32() / 60.0, 0.5, 0.0)))
	}
}

# A ball that reports falls on a floor and is lifted from it (Begin, End); a turned static box
# and a resting cube answer rays with dz and overlaps.
queries3 : Sim(b) -> Sim(b)
queries3 = |s| {
	step = s.now()
	if step == 1 {
		spawn(
			s,
			[
				floor3,
				body3(Dynamic, Sphere({ r: 0.4 }), at(-3.0, 0.9, 0.0), Bool.True),
				body3(Static, Box({ hx: 1.0, hy: 1.0, hz: 1.0 }), turned(at(3.0, 1.0, 0.0), 0.0, 0.25881905, 0.0, 0.96592583), Bool.False),
				cube3(0.0, 0.5, 3.0, 0.5),
			],
		)
	} else if step == 60 {
		from = |x, y, z, dx, dy, dz| { what: Ray({ dx, dy, dz, len: 20.0 }), from: at(x, y, z), mask: 1, at: Now }
		ask_all(
			s,
			[
				from(0.0, 1.0, 0.0, 1.0, 0.0, 0.0),
				from(0.0, 0.4, -3.0, 0.0, 0.0, 1.0),
				{ what: Overlap({ r: 0.3 }), from: at(-3.0, 0.9, 0.0), mask: 1, at: Now },
				from(0.0, 3.0, 0.0, 0.0, 0.0, 1.0),
			],
		)
	} else if step == 70 {
		s.drive(nth(1), Place(at(-3.0, 3.0, 0.0)))
	} else {
		s
	}
}

# A kinematic slab, its top at y = 0, moves 1 m/s along x for 60 steps with a cube on it, then
# stays.
carry3 : Sim(b) -> Sim(b)
carry3 = |s| {
	step = s.now()
	if step == 1 {
		spawn(s, [body3(Kinematic, Box({ hx: 3.0, hy: 0.5, hz: 3.0 }), at(0.0, -0.5, 0.0), Bool.False), cube3(0.0, 0.5, 0.0, 0.5)])
	} else {
		s.drive(nth(0), Place(at(step.min(61).to_f32() / 60.0 - 1.0 / 60.0, -0.5, 0.0)))
	}
}
