import math.Camera
import math.Math
import math.Vec3

## The hall of the match: its walls, how a figure moves between them, and what an eye sees past them. No
## code here reads a physics world, so the machine of a player and that of the owner get the same way
## for the same pads.
Hall :: [].{

	## A box that does not move: its middle and its half sizes.
	Block : { x : F32, y : F32, z : F32, hx : F32, hy : F32, hz : F32 }

	## A figure in motion. `cool`: the steps until it can fire again.
	Motion : { x : F32, y : F32, z : F32, vy : F32, yaw : F32, pitch : F32, cool : U32 }

	## Half sizes of a figure, and its walk in m/s.
	Size : { side : F32, half : F32, speed : F32 }

	## What a player does in one step. `fwd`, `side`: -1 to 1, along the look and to its right.
	Pad : { fwd : F32, side : F32, yaw : F32, pitch : F32, jump : Bool, fire : Bool, lock : Bool }

	idle : Hall.Pad
	idle = { fwd: 0, side: 0, yaw: 0, pitch: 0, jump: False, fire: False, lock: False }

	## The hall is a square from -`half` to `half`.
	half : F32
	half = 12

	## The floor and the four walls around the hall.
	shell : List(Hall.Block)
	shell = [
		{ x: 0, y: -0.5, z: 0, hx: 12, hy: 0.5, hz: 12 },
		{ x: 0, y: 1.5, z: 12.25, hx: 12.5, hy: 1.5, hz: 0.25 },
		{ x: 0, y: 1.5, z: -12.25, hx: 12.5, hy: 1.5, hz: 0.25 },
		{ x: 12.25, y: 1.5, z: 0, hx: 0.25, hy: 1.5, hz: 12 },
		{ x: -12.25, y: 1.5, z: 0, hx: 0.25, hy: 1.5, hz: 12 },
	]

	## What stands inside and hides things: walls, pillars and tables.
	inner : List(Hall.Block)
	inner = [
		{ x: 0, y: 1.5, z: 0, hx: 3, hy: 1.5, hz: 0.2 },
		{ x: -7, y: 1.5, z: -2, hx: 0.2, hy: 1.5, hz: 3 },
		{ x: 7, y: 1.5, z: 2, hx: 0.2, hy: 1.5, hz: 3 },
		{ x: -3.5, y: 1.5, z: 7, hx: 3, hy: 1.5, hz: 0.2 },
		{ x: 3.5, y: 1.5, z: -7, hx: 3, hy: 1.5, hz: 0.2 },
		{ x: -4, y: 1.5, z: -7, hx: 0.4, hy: 1.5, hz: 0.4 },
		{ x: 4, y: 1.5, z: 7, hx: 0.4, hy: 1.5, hz: 0.4 },
		{ x: -8, y: 0.5, z: 5, hx: 1.2, hy: 0.5, hz: 0.9 },
		{ x: 8, y: 0.5, z: -5, hx: 1.2, hy: 0.5, hz: 0.9 },
	]

	blocks : List(Hall.Block)
	blocks = Hall.shell.concat(Hall.inner)

	step_s : F32
	step_s = 0.016666667

	jump_speed : F32
	jump_speed = 5.5

	gravity : F32
	gravity = 15

	## The steps between two shots.
	cooldown : U32
	cooldown = 20

	max_pitch : F32
	max_pitch = 1.4

	## One step of a figure with a pad. A pad can come from another machine, so no number of it makes the
	## figure faster than `Size.speed`.
	moved : Hall.Motion, Hall.Pad, Hall.Size -> Hall.Motion
	moved = |m, raw, size| {
		pad = checked(raw)
		stands = m.vy == 0 and is_blocked({ ..m, y: m.y - 0.02 }, size)
		f = Camera.forward(pad.yaw, 0)
		r = Camera.right(pad.yaw)
		vx = pad.fwd * f.x + pad.side * r.x
		vz = pad.fwd * f.z + pad.side * r.z
		len = Math.sqrt(vx * vx + vz * vz)
		k = (if (pad.lock) 0 else if (len > 1) size.speed / len else size.speed) * Hall.step_s
		vy = if (stands) (if (pad.jump and !pad.lock) Hall.jump_speed else 0) else m.vy - Hall.gravity * Hall.step_s
		m1 = slid_x(m, vx * k, size)
		m2 = slid_z(m1, vz * k, size)
		m3 = fallen(m2, vy, size)
		cool = if (Hall.fires(m, pad)) Hall.cooldown else if (m.cool > 0) m.cool - 1 else 0
		{ ..m3, yaw: if (pad.lock) m.yaw else pad.yaw, pitch: pad.pitch, cool }
	}

	## Whether a shot starts in the step of this pad.
	fires : Hall.Motion, Hall.Pad -> Bool
	fires = |m, pad| pad.fire and m.cool == 0

	## Whether a line from one place to another meets nothing of `inner`.
	is_clear : Vec3.Vec3, Vec3.Vec3 -> Bool
	is_clear = |a, b| !Hall.inner.any(|k| cuts(k, a, b))

	## Whether an eye sees a part of a thing with the radius `r`. It also counts what the eye sees after
	## half a metre to its left or right, so that a thing is there before the player comes around a corner.
	sees : Vec3.Vec3, Vec3.Vec3, F32 -> Bool
	sees = |eye, at, r| {
		(dx, dz) = (at.x - eye.x, at.z - eye.z)
		len = Math.sqrt(dx * dx + dz * dz).max(0.001)
		(sx, sz) = (dz / len, -dx / len)
		beside = |p, by| { x: p.x + sx * by, y: p.y, z: p.z + sz * by }
		top = { ..at, y: at.y + r * 0.9 }
		Hall.is_clear(eye, top) or [0, -0.5, 0.5].any(
			|step| {
				from = beside(eye, step)
				[0, -r, r].any(|by| Hall.is_clear(from, beside(top, by)))
			},
		)
	}

	## Whether a figure of this size is inside of a wall or a table.
	is_blocked_at : F32, F32, F32, Hall.Size -> Bool
	is_blocked_at = |x, y, z, size| is_blocked({ x, y, z, vy: 0, yaw: 0, pitch: 0, cool: 0 }, size)
}

# So far may a figure be inside of a block before it counts: the rounding of a place at its face.
skin : F32
skin = 0.001

pi : F32
pi = 3.1415927

checked : Hall.Pad -> Hall.Pad
checked = |p| {
	..p,
	fwd: p.fwd.max(-1).min(1),
	side: p.side.max(-1).min(1),
	yaw: p.yaw.max(-pi).min(pi),
	pitch: p.pitch.max(-Hall.max_pitch).min(Hall.max_pitch),
}

overlaps : Hall.Block, Hall.Motion, Hall.Size -> Bool
overlaps = |k, m, size| (m.x - k.x).abs() < k.hx + size.side - skin and (m.z - k.z).abs() < k.hz + size.side - skin and (m.y - k.y).abs() < k.hy + size.half - skin

is_blocked : Hall.Motion, Hall.Size -> Bool
is_blocked = |m, size| Hall.blocks.any(|k| overlaps(k, m, size))

slid_x : Hall.Motion, F32, Hall.Size -> Hall.Motion
slid_x = |m, by, size|
	Hall.blocks.fold({ ..m, x: m.x + by }, |at, k| if (overlaps(k, at, size)) { ..at, x: if (by > 0) k.x - k.hx - size.side else if (by < 0) k.x + k.hx + size.side else at.x } else at)

slid_z : Hall.Motion, F32, Hall.Size -> Hall.Motion
slid_z = |m, by, size|
	Hall.blocks.fold({ ..m, z: m.z + by }, |at, k| if (overlaps(k, at, size)) { ..at, z: if (by > 0) k.z - k.hz - size.side else if (by < 0) k.z + k.hz + size.side else at.z } else at)

fallen : Hall.Motion, F32, Hall.Size -> Hall.Motion
fallen = |m, vy, size|
	Hall.blocks.fold(
		{ ..m, y: m.y + vy * Hall.step_s, vy },
		|at, k|
			if overlaps(k, at, size) {
				{ ..at, vy: 0, y: if (vy > 0) k.y - k.hy - size.half else k.y + k.hy + size.half }
			} else {
				at
			},
	)

# Whether the line from `a` to `b` goes through the block.
cuts : Hall.Block, Vec3.Vec3, Vec3.Vec3 -> Bool
cuts = |k, a, b| {
	(x0, x1) = span(a.x - k.x, b.x - a.x, k.hx)
	(y0, y1) = span(a.y - k.y, b.y - a.y, k.hy)
	(z0, z1) = span(a.z - k.z, b.z - a.z, k.hz)
	x0.max(y0).max(z0).max(0) < x1.min(y1).min(z1).min(1)
}

# The part of the line, 0 to 1, that is between the two sides of a block along one axis.
span : F32, F32, F32 -> (F32, F32)
span = |from, way, h|
	if way.abs() < 0.00001 {
		if (from.abs() < h) (0, 1) else (1, 0)
	} else {
		(a, b) = ((-h - from) / way, (h - from) / way)
		(a.min(b), a.max(b))
	}

# ------------------------------------------------------------ tests

man : Hall.Size
man = { side: 0.35, half: 0.85, speed: 4.5 }

at_place : F32, F32 -> Hall.Motion
at_place = |x, z| { x, y: 0.85, z, vy: 0, yaw: 0, pitch: 0, cool: 0 }

walk : Hall.Motion, Hall.Pad, U64 -> Hall.Motion
walk = |m, pad, n| List.repeat({}, n).fold(m, |at, _| Hall.moved(at, pad, man))

ahead : Hall.Pad
ahead = { ..Hall.idle, fwd: 1 }

# A figure walks 4.5 m in a second, also with a pad that says more, and stands still when it is locked.
expect {
	way = |pad| walk(at_place(-10, -10), pad, 60).z + 10
	(way(ahead) - 4.5).abs() < 0.001 and way({ ..ahead, fwd: 900 }) == way(ahead) and way({ ..ahead, lock: True }) == 0
		and walk(at_place(-10, -10), { ..ahead, fwd: 50, side: 50, yaw: 9999, pitch: -9999 }, 1).pitch == -Hall.max_pitch
}

# A diagonal is not faster.
expect {
	m = walk(at_place(-10, -10), { ..ahead, side: -1 }, 60)
	(Math.sqrt((m.x + 10) * (m.x + 10) + (m.z + 10) * (m.z + 10)) - 4.5).abs() < 0.001
}

# A wall stops it, and it slides along: the wall in the middle has its face at z = -0.2.
expect {
	m = walk(at_place(0, -2), { ..ahead, side: 0.2 }, 200)
	(m.z + 0.55).abs() < 0.001 and m.x.abs() > 1
}

# From each place in each direction, a figure stays in the hall and in no block.
expect List.repeat({}, 24).map_with_index(
	|_, i| {
		yaw = i.to_f32() * 0.26 - 3.1
		m = walk(at_place(-10, -10), { ..ahead, yaw, jump: i % 2 == 0 }, 400)
		m.x.abs() <= 11.651 and m.z.abs() <= 11.651 and m.y >= 0.849 and !Hall.is_blocked_at(m.x, m.y, m.z, man)
	},
).all(|x| x)

# A jump takes it over a metre up and back to the floor.
expect {
	up = walk(at_place(-10, -10), { ..Hall.idle, jump: True }, 1)
	top = List.repeat({}, 60).fold({ m: up, y: 0.F32 }, |s, _| { m: Hall.moved(s.m, Hall.idle, man), y: s.y.max(s.m.y) })
	top.y > 1.7 and top.m.vy == 0 and (top.m.y - 0.85).abs() < 0.001
}

# One shot, then 20 steps without one.
expect {
	fire = { ..Hall.idle, fire: True }
	shots = List.repeat({}, 41).fold({ m: at_place(-10, -10), n: 0.U64 }, |s, _| { m: Hall.moved(s.m, fire, man), n: if (Hall.fires(s.m, fire)) s.n + 1 else s.n })
	shots.n == 2
}

# The wall in the middle hides what is behind it. A table hides what is low, and only from a low eye.
expect {
	eye = { x: 0, y: 1.4, z: -3 }
	Hall.sees(eye, { x: 0, y: 0.5, z: -1 }, 0.5) and !Hall.sees(eye, { x: 0, y: 0.5, z: 3 }, 0.5) and Hall.sees(eye, { x: 5, y: 0.5, z: 0 }, 0.5)
		and Hall.sees({ x: -8, y: 1.4, z: 2 }, { x: -8, y: 0.5, z: 9 }, 0.5) and !Hall.sees({ x: -8, y: 0.6, z: 2 }, { x: -8, y: 0.3, z: 7 }, 0.2)
}
