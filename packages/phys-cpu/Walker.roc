## The steps of a character (`Phys.Walk`), a body that contacts do not turn. A step is a pure
## function of the character and the bodies near it.
##
## | Part of a step | What it does |
## | --- | --- |
## | ride | on a body that moves: moves with the point of that body under it, and stops at walls |
## | walk | moves level, in parts of at most half the radius. A wall pushes back level only |
## | settle | on the ground: changes only the height, to rest on ground up to `snap` below or `step_up` above |
## | fall | in the air: moves up or down to the first contact. It slides along ground that is too steep |
##
## The step sees each kinematic body at its pose at the end of the step. A character that leaves
## a moving body, by a jump or over an edge, keeps the velocity of that body in the air.
##
## Ground is a contact whose normal is within `slope` of up, or the edge of a step. A character
## that steep contacts hold up on all sides also stands on the ground.
import math.Math
import math.Quat
import math.Vec3
import phys.Cast
import phys.Phys
import Bodies
import Broad
import Collide
import Mesh
import Query

Walker :: [].{

	## Where to look for bodies: a grid of the bounds, the static tree, and the characters.
	Space : { grid : Broad.Grid, tree : Broad.Tree, chars : List(U32) }

	## The bodies. The bounds of a kinematic body hold its poses at both ends of the step.
	Seen : { p : List(Vec3.Vec3), q : List(Quat.Quat), v : List(Vec3.Vec3), w : List(Vec3.Vec3), lo : List(Vec3.Vec3), hi : List(Vec3.Vec3), flags : List(U8), layer : List(U32), mask : List(U32), shape : List(Phys.Shape), kind : List(U32) }

	## `thin`: the radius that a wall cannot pass in one part of a move.
	Who : { i : U64, shape : Phys.Shape, q : Quat.Quat, layer : U32, mask : U32, walk : Phys.Walk, thin : F32 }

	## A body near the character, `p` and `q` as the step sees it.
	Other : { slot : U32, kind : U32, shape : Phys.Shape, p : Vec3.Vec3, q : Quat.Quat, v : Vec3.Vec3, w : Vec3.Vec3, lo : Vec3.Vec3, hi : Vec3.Vec3 }

	## `fall` and `air`: `Bodies.Cold`.
	State : { p : Vec3.Vec3, fall : Vec3.Vec3, air : U32 }

	## `rests`: it stands on a dynamic body. Then its way down is not a push on that body, or the
	## two would drive each other into the floor.
	Next : { p : Vec3.Vec3, fall : Vec3.Vec3, air : U32, rests : Bool }

	## Lists that a step uses again.
	Work : { got : List(Collide.Contact), near : Broad.Near, others : List(Walker.Other) }

	step : Walker.Seen, Walker.Space, List(U32), Mesh.Table, Walker.Who, Walker.State, { dx : F32, dy : F32, dz : F32, jump : Bool }, F32, F32, Walker.Work -> (Walker.Next, Walker.Work)
	step = |seen, space, alive, meshes, who, was, move, gravity, dt, work| {
		jumps = move.jump and was.air <= who.walk.grace
		grounded = was.air == 0
		level = { x: (move.dx + was.fall.x) * dt, y: 0.0, z: (move.dz + was.fall.z) * dt }
		len = Vec3.length(level)
		r = who.thin.max(0.01)
		(lo, hi) = Collide.bounds(meshes, who.shape, Vec3.zero, who.q)
		snap = who.walk.snap.max(len)
		speed = if (jumps) move.dy else was.fall.y + gravity * dt

		# All bodies that any part of this step can touch.
		room = len + r + Collide.margin
		high = (speed * dt).abs() + who.walk.step_up.max(0.0) + snap + room
		from_lo = Vec3.add(was.p, { x: lo.x - room, y: lo.y - high, z: lo.z - room })
		from_hi = Vec3.add(was.p, { x: hi.x + room, y: hi.y + high, z: hi.z + room })
		(near0, found) = Broad.gather(work.near, space.grid, space.tree, True, space.chars, from_lo, from_hi)
		others0 = others_in(seen, who, near0.found, !found, alive, from_lo, from_hi, None, work.others)
		flat = Math.cos(who.walk.slope)
		moving = others0.any(moves)
		begin = { who, meshes, others: others0, lo, hi, flat }
		(ride, got0) = if (grounded and moving) ride_of(begin, was.p, dt, work.got) else ({ along: Vec3.zero, rise: 0.0 }, work.got)
		(near, others) =
			if !moving {
				(near0, begin.others)
			} else {
				a_lo = Vec3.add(from_lo, { x: ride.along.x.min(0.0), y: ride.along.y.min(0.0) - ride.rise.abs() * dt, z: ride.along.z.min(0.0) })
				a_hi = Vec3.add(from_hi, { x: ride.along.x.max(0.0), y: ride.along.y.max(0.0) + ride.rise.abs() * dt, z: ride.along.z.max(0.0) })
				(near1, found1) = Broad.gather(near0, space.grid, space.tree, True, space.chars, a_lo, a_hi)
				(near1, others_in(seen, who, near1.found, !found1, alive, a_lo, a_hi, Ahead(dt), begin.others))
			}
		world = { who, meshes, others, lo, hi, flat }
		(start, got_start) = if (ride.along == Vec3.zero) (was.p, got0) else carry(world, was.p, ride.along, got0)
		carried = Vec3.sub(start, was.p)
		vy = speed + ride.rise

		var $parts = 1.U64
		while $parts < 16 and $parts.to_f32() * r * 0.5 < len {
			$parts = $parts + 1
		}
		part = Vec3.scale(level, 1.0 / $parts.to_f32())
		var $p = start
		var $on = grounded and !jumps
		var $got = got_start
		var $k = 0.U64
		while $k < $parts {
			from = $p
			on = $on
			(p1, got1) = push_out(world, Vec3.add($p, part), on, $got)
			(p2, on2, got2) = if (on) settle(world, p1, snap, got1) else (p1, False, got1)
			(deep, got3) = depth_at(world, p2, on2, got2)
			$p = p2
			$on = on2
			$got = got3
			$k = $k + 1
			if deep > slack {
				# No room there: the part does not happen, unless it leads out of a body.
				(before, got4) = depth_at(world, from, on2, $got)
				$got = got4
				if deep > before + slack {
					$p = from
					$on = on
					$k = $parts
				}
			}
		}
		if $on {
			return ({ p: $p, fall: Vec3.zero, air: 0, rests: on_dynamic(world, $got) }, { got: $got, near, others: world.others })
		}
		# The velocity from the ground that it left, less the part that a wall stopped.
		drift =
			if grounded {
				{ x: carried.x / dt, y: 0.0, z: carried.z / dt }
			} else {
				held({ x: was.fall.x, y: 0.0, z: was.fall.z }, Vec3.scale(Vec3.sub(level, Vec3.sub($p, start)), 1.0 / dt))
			}
		fell = fall(world, $p, vy * dt - carried.y, $got)
		(p, got) =
			if fell.ground {
				(p1, _, got1) = settle(world, fell.p, 0.01, fell.got)
				(p1, got1)
			} else {
				(fell.p, fell.got)
			}
		air = if (fell.ground) 0 else if (jumps or was.air == Bodies.no_ground) Bodies.no_ground else was.air + 1
		falls = if (fell.ground) Vec3.zero else { ..drift, y: if (fell.roof) 0.0 else vy }
		({ p, fall: falls, air, rests: fell.ground and on_dynamic(world, got) }, { got, near, others: world.others })
	}

	## The rotation of a body in a step of dt, from its angular velocity `w` (`CpuWorld` makes w
	## with the inverse of this).
	turn_of : Vec3.Vec3, F32 -> Quat.Quat
	turn_of = |w, dt| {
		h = 0.5 * dt
		d = { x: w.x * h, y: w.y * h, z: w.z * h }
		Quat.normalize({ x: d.x, y: d.y, z: d.z, w: (1.0 - Vec3.dot(d, d)).max(0.0).sqrt() })
	}
}

V : Vec3.Vec3

## `lo` and `hi`: the bounds of the character at the origin. `flat`: the least height of a unit
## normal of walkable ground.
World : { who : Walker.Who, meshes : Mesh.Table, others : List(Walker.Other), lo : V, hi : V, flat : F32 }

## The bodies of `found` (sorted slots with repeats), or of `alive` when `all`, that the
## character can touch in the box. With `Ahead`, kinematic bodies are at the end of the step.
others_in : Walker.Seen, Walker.Who, List(U64), Bool, List(U32), V, V, [None, Ahead(F32)], List(Walker.Other) -> List(Walker.Other)
others_in = |seen, who, found, all, alive, lo, hi, when, list| {
	var $list = list.clear()
	if all {
		for s in alive {
			$list = with_other(seen, who, s.to_u64(), lo, hi, when, $list)
		}
	} else {
		var $prev = Broad.none_found
		for j in found {
			if j != $prev {
				$prev = j
				$list = with_other(seen, who, j, lo, hi, when, $list)
			}
		}
	}
	$list
}

with_other : Walker.Seen, Walker.Who, U64, V, V, [None, Ahead(F32)], List(Walker.Other) -> List(Walker.Other)
with_other = |seen, who, j, lo, hi, when, list| {
	meets = who.mask.bitwise_and(seen.layer.get(j) ?? 0) != 0 and (seen.mask.get(j) ?? 0).bitwise_and(who.layer) != 0
	b_lo = seen.lo.get(j) ?? Vec3.zero
	b_hi = seen.hi.get(j) ?? Vec3.zero
	if j == who.i or !meets or !is_live(seen.flags, j) or !Broad.touch(lo, hi, b_lo, b_hi) {
		return list
	}
	kind = seen.kind.get(j) ?? Bodies.kind_dynamic
	p = seen.p.get(j) ?? Vec3.zero
	q = seen.q.get(j) ?? Quat.identity
	v = seen.v.get(j) ?? Vec3.zero
	w = seen.w.get(j) ?? Vec3.zero
	b = { slot: j.to_u32_wrap(), kind, shape: seen.shape.get(j) ?? Bodies.no_shape, p, q, v, w, lo: b_lo, hi: b_hi }
	match when {
		Ahead(dt) =>
			if kind == Bodies.kind_kinematic and moves(b) {
				list.append({ ..b, p: Vec3.add(p, Vec3.scale(v, dt)), q: Quat.mul(Walker.turn_of(w, dt), q) })
			} else {
				list.append(b)
			}
		None => list.append(b)
	}
}

## A character does not carry another one.
moves : Walker.Other -> Bool
moves = |b| (b.kind == Bodies.kind_kinematic or b.kind == Bodies.kind_dynamic) and (b.v != Vec3.zero or b.w != Vec3.zero)

other_of : World, U32 -> Try(Walker.Other, [NotFound])
other_of = |world, slot| world.others.find_first(|b| b.slot == slot)

## The motion in this step of the ground under the character at p, at the point below its centre,
## and the vertical speed of that ground. The ground is the deepest contact, the first of equal
## ones. The step sees a dynamic body where it is, so the character does not rise with it here:
## it settles on it in the next step.
ride_of : World, V, F32, List(Collide.Contact) -> ({ along : V, rise : F32 }, List(Collide.Contact))
ride_of = |world, p, dt, got0| {
	got = contacts(world, p, Vec3.zero, Collide.margin, got0)
	var $deep = -Collide.margin
	var $under = NoGround
	for x in got {
		if x.depth > $deep and is_ground(world, p, x) {
			$deep = x.depth
			$under = Under(x)
		}
	}
	ride =
		match $under {
			Under(x) =>
				match other_of(world, x.id) {
					Ok(b) =>
						if moves(b) {
							arm = Vec3.sub({ x: p.x, y: x.point.y, z: p.z }, b.p)
							if b.kind == Bodies.kind_kinematic {
								along = Vec3.add(Vec3.scale(b.v, dt), Vec3.sub(Quat.rotate(arm, Walker.turn_of(b.w, dt)), arm))
								{ along, rise: along.y / dt }
							} else {
								v = Vec3.add(b.v, Vec3.cross(b.w, arm))
								{ along: { x: v.x * dt, y: 0.0, z: v.z * dt }, rise: v.y }
							}
						} else {
							{ along: Vec3.zero, rise: 0.0 }
						}
					Err(_) => { along: Vec3.zero, rise: 0.0 }
				}
			NoGround => { along: Vec3.zero, rise: 0.0 }
		}
	(ride, got)
}

## The character at p moved by `along` with its ground. It stops at other bodies and slides along
## them.
carry : World, V, V, List(Collide.Contact) -> (V, List(Collide.Contact))
carry = |world, p, along, got| {
	var $p = p
	var $got = got
	var $left = along
	var $planes = no_planes
	var $pass = 0.U64
	while $pass < 3 {
		from = $p
		moved = cast(world, from, $left, $got)
		$p = moved.p
		$got = moved.got
		$pass = $pass + 1
		match moved.hit {
			NoHit => {
				$pass = 3
			}
			HitAt(x) => {
				$left = slide(Vec3.sub($left, Vec3.sub($p, from)), x.normal, $planes)
				$planes = with_plane($planes, x.normal)
			}
		}
	}
	($p, $got)
}

## The velocity `drift` without its part along `lost`, the velocity that walls took from a move.
held : V, V -> V
held = |drift, lost| {
	size = Vec3.length(lost)
	if size < 0.05 {
		return drift
	}
	n = Vec3.scale(lost, 1.0 / size)
	Vec3.sub(drift, Vec3.scale(n, Vec3.dot(drift, n).max(0.0)))
}

## Two positions this close along a move are the same.
near_enough : F32
near_enough = 0.0005

## The depth that a part of a move may add.
slack : F32
slack = 0.005

down : V
down = { x: 0.0, y: -1.0, z: 0.0 }

## The contacts of the character at p with a gap below `gap`, for the bodies that meet its
## bounds moved by `along`. The `id` of a contact is the slot of the body, and its normal points
## from the character into the body.
contacts : World, V, V, F32, List(Collide.Contact) -> List(Collide.Contact)
contacts = |world, p, along, gap, got| {
	m = Collide.margin
	lo = Vec3.add(p, { x: world.lo.x + along.x.min(0.0) - m, y: world.lo.y + along.y.min(0.0) - m, z: world.lo.z + along.z.min(0.0) - m })
	hi = Vec3.add(p, { x: world.hi.x + along.x.max(0.0) + m, y: world.hi.y + along.y.max(0.0) + m, z: world.hi.z + along.z.max(0.0) + m })
	who = world.who
	var $got = got.clear()
	for b in world.others {
		if Broad.touch(lo, hi, b.lo, b.hi) {
			start = $got.len()
			$got = Collide.pair($got, world.meshes, gap, who.shape, p, who.q, b.shape, b.p, b.q)
			var $k = start
			while $k < $got.len() {
				match $got.get($k) {
					Ok(x) => {
						$got = $got.set($k, { ..x, id: b.slot }) ?? []
					}
					Err(_) => {}
				}
				$k = $k + 1
			}
		}
	}
	$got
}

## The rise from the feet of the character at p to the top of the step whose edge or side gives
## contact x. The top is walkable, at most `step_up` high, and part of a body that stays in place.
step_top : World, V, Collide.Contact -> [Top(F32), NoStep]
step_top = |world, p, x| {
	side = (x.normal.x * x.normal.x + x.normal.z * x.normal.z).sqrt()
	if side < 0.01 {
		return NoStep
	}
	match other_of(world, x.id) {
		Err(_) => NoStep
		Ok(b) => {
			if b.kind == Bodies.kind_dynamic or b.kind == Bodies.kind_character {
				return NoStep
			}
			who = world.who
			feet = p.y + world.lo.y
			reach = who.walk.step_up + 0.01
			inside = 0.02 / side
			from = { x: x.point.x + x.normal.x * inside, y: feet + reach, z: x.point.z + x.normal.z * inside }
			match Query.ray(world.meshes, b.shape, b.p, b.q, from, down, reach + who.thin) {
				Hit(h) => if (h.t > 0.0 and h.normal.y >= world.flat and h.point.y >= x.point.y - 0.01) Top(h.point.y - feet) else NoStep
				Miss => NoStep
			}
		}
	}
}

is_ground : World, V, Collide.Contact -> Bool
is_ground = |world, p, x|
	-x.normal.y >= world.flat
	or (
		match step_top(world, p, x) {
			Top(_) => True
			NoStep => False
		}
	)

## The character at p, moved level out of the walls that it is in. `steps`: a step is no wall.
push_out : World, V, Bool, List(Collide.Contact) -> (V, List(Collide.Contact))
push_out = |world, p0, steps, got0| {
	var $p = p0
	var $got = got0
	var $pass = 0.U64
	while $pass < 4 {
		at = $p
		$got = contacts(world, at, Vec3.zero, Collide.margin, $got)
		for x in $got {
			side = (x.normal.x * x.normal.x + x.normal.z * x.normal.z).sqrt()
			depth = x.depth + Vec3.dot(Vec3.sub($p, at), x.normal)
			if depth > 0.0 and side > 0.1 and -x.normal.y < world.flat and !(steps and is_ground(world, at, x)) {
				back = depth / (side * side)
				$p = { x: $p.x - x.normal.x * back, y: $p.y, z: $p.z - x.normal.z * back }
			}
		}
		$pass = if ($p == at) 4 else $pass + 1
	}
	($p, $got)
}

## The deepest contact of the character at p. In the air (`on` is False) ground does not count:
## `fall` lands on it.
depth_at : World, V, Bool, List(Collide.Contact) -> (F32, List(Collide.Contact))
depth_at = |world, p, on, got| {
	now = contacts(world, p, Vec3.zero, Collide.margin, got)
	var $deep = 0.0
	for x in now {
		if on or -x.normal.y < world.flat {
			$deep = $deep.max(x.depth)
		}
	}
	($deep, now)
}

## The height of a character on the ground: out of the ground that it is in, else down to ground
## at most `snap` below. `False`: there is no ground, and the character stays where it is.
settle : World, V, F32, List(Collide.Contact) -> (V, Bool, List(Collide.Contact))
settle = |world, p, snap, got0| {
	got1 = contacts(world, p, Vec3.zero, Collide.margin, got0)
	var $lift = 0.0
	var $rests = False
	for x in got1 {
		up = -x.normal.y
		if up >= world.flat {
			if x.depth > 2.0 * near_enough {
				$lift = $lift.max(x.depth / up)
			} else if x.depth > -2.0 * near_enough {
				$rests = True
			}
		} else if x.depth > 0.0 {
			match step_top(world, p, x) {
				Top(rise) => {
					$lift = $lift.max(rise)
				}
				NoStep => {}
			}
		}
	}
	if $rests and $lift == 0.0 {
		return (p, True, got1)
	}
	raised = if ($lift > 0.0) cast(world, p, { x: 0.0, y: $lift, z: 0.0 }, got1) else { p, hit: NoHit, got: got1 }
	landed = cast(world, raised.p, { x: 0.0, y: p.y - raised.p.y - snap, z: 0.0 }, raised.got)
	match landed.hit {
		HitAt(_) => if (stands(world, landed.p, landed.got)) (landed.p, True, landed.got) else (p, False, landed.got)
		NoHit => (p, False, landed.got)
	}
}

## One of the contacts within the margin is ground.
stands : World, V, List(Collide.Contact) -> Bool
stands = |world, p, got| got.any(|x| x.depth > -Collide.margin and is_ground(world, p, x))

on_dynamic : World, List(Collide.Contact) -> Bool
on_dynamic = |world, got|
	got.any(
		|x| -x.normal.y >= world.flat and (
			match other_of(world, x.id) {
				Ok(b) => b.kind == Bodies.kind_dynamic
				Err(_) => False
			}
		),
	)

## Move by `along` to the first contact. A contact plane at a gap cannot be passed before the
## move closes that gap, so each pass goes as far as the nearest plane allows and looks again.
cast : World, V, V, List(Collide.Contact) -> { p : V, hit : [NoHit, HitAt(Collide.Contact)], got : List(Collide.Contact) }
cast = |world, p, along, got| {
	len = Vec3.length(along)
	if len <= 0.0 {
		return { p, hit: NoHit, got }
	}
	dir = Vec3.scale(along, 1.0 / len)
	var $p = p
	var $left = len
	var $got = got
	var $hit = NoHit
	var $pass = 0.U64
	while $pass < 12 {
		$got = contacts(world, $p, Vec3.scale(dir, $left), $left + Collide.margin, $got)
		var $most = $left
		var $first = NoHit
		for x in $got {
			closing = Vec3.dot(dir, x.normal)
			if closing > 0.01 {
				t = (-x.depth / closing).max(0.0)
				if t < $most {
					$most = t
					$first = HitAt(x)
				}
			}
		}
		$p = Vec3.add($p, Vec3.scale(dir, $most))
		$left = $left - $most
		$hit = $first
		$pass = if ($first == NoHit or $most < near_enough) 12 else $pass + 1
	}
	{ p: $p, hit: $hit, got: $got }
}

## The vertical move of a character in the air.
fall : World, V, F32, List(Collide.Contact) -> { p : V, ground : Bool, roof : Bool, got : List(Collide.Contact) }
fall = |world, p, rise, got| {
	var $p = p
	var $got = got
	var $along = { x: 0.0, y: rise, z: 0.0 }
	var $ground = False
	var $roof = False
	# The normals into the steep contacts of this move, and the share of the fall that the first
	# one leaves.
	var $planes = no_planes
	var $share = 1.0
	var $pass = 0.U64
	while $pass < 4 {
		from = $p
		moved = cast(world, from, $along, $got)
		$p = moved.p
		$got = moved.got
		$pass = $pass + 1
		match moved.hit {
			NoHit => {
				$pass = 4
			}
			HitAt(x) =>
				if rise < 0.0 and stands(world, $p, $got) {
					$ground = True
					$pass = 4
				} else if rise > 0.0 and x.normal.y > 0.7 {
					$roof = True
					$pass = 4
				} else {
					if $planes.n == 0 {
						$share = 1.0 - x.normal.y * x.normal.y
					}
					left = Vec3.sub($along, Vec3.sub($p, from))
					$along = slide(left, x.normal, $planes)
					$planes = with_plane($planes, x.normal)
				}
		}
	}
	kept = (p.y - $p.y) / (-rise).max(0.000001)
	if rise < 0.0 and !$ground and $planes.n > 0 and kept < 0.5 * $share {
		# Held up on all sides, as in a notch between two steep slopes.
		return { p, ground: True, roof: False, got: $got }
	}
	if !$ground {
		# A walk in the air can end inside a hill.
		$got = contacts(world, $p, Vec3.zero, Collide.margin, $got)
		$ground = $got.any(|x| x.depth > slack and -x.normal.y >= world.flat)
	}
	{ p: $p, ground: $ground, roof: $roof, got: $got }
}

## The part of a move that contact `n` leaves, along the plane of n. When that leads into a plane
## from before: the part along both.
slide : V, V, Planes -> V
slide = |left, n, planes| {
	along = Vec3.sub(left, Vec3.scale(n, Vec3.dot(left, n)))
	leads = |o| Vec3.dot(along, o) > 0.0001 * Vec3.length(along)
	# A plane that is not set is zero, and no move leads into it.
	if !leads(planes.a) and !leads(planes.b) and !leads(planes.c) {
		return along
	}
	edge = Vec3.cross(n, if (leads(planes.a)) planes.a else if (leads(planes.b)) planes.b else planes.c)
	size = Vec3.length(edge)
	if size < 0.001 {
		return Vec3.zero
	}
	line = Vec3.scale(edge, 1.0 / size)
	Vec3.scale(line, Vec3.dot(left, line))
}

## The planes that a move met, `n` of them, in order. No move reads a fourth one. They are not a
## list, because a list would be an allocation in the step.
Planes : { a : V, b : V, c : V, n : U32 }

no_planes : Planes
no_planes = { a: Vec3.zero, b: Vec3.zero, c: Vec3.zero, n: 0 }

with_plane : Planes, V -> Planes
with_plane = |planes, v|
	match planes.n {
		0 => { ..planes, a: v, n: 1 }
		1 => { ..planes, b: v, n: 2 }
		2 => { ..planes, c: v, n: 3 }
		_ => planes
	}

is_live : List(U8), U64 -> Bool
is_live = |flags, i| Bodies.is_on(flags.get(i) ?? 0, Bodies.live)


# Tests. The character is a capsule of radius 0.4 m, 1.8 m high, in slot 0. The bodies of the
# world are in the slots after it.

Body : { shape : Phys.Shape, p : V, q : Quat.Quat }

tall : Phys.Shape
tall = Capsule({ r: 0.4, half: 0.5 })

box : F32, F32, F32, V -> Body
box = |hx, hy, hz, p| { shape: Box({ hx, hy, hz }), p, q: Quat.identity }

## A slab of 40 m, turned by `degrees` around z. Its top goes through the origin and falls toward +x.
slope : F32 -> Body
slope = |degrees| {
	q = Quat.from_axis_angle({ x: 0.0, y: 0.0, z: -1.0 }, degrees * 0.017453293)
	{ shape: Box({ hx: 20.0, hy: 1.0, hz: 5.0 }), p: Quat.rotate({ x: 0.0, y: -1.0, z: 0.0 }, q), q }
}

no_mesh : Mesh.Table
no_mesh = Mesh.table([])

Walk : { dx : F32, dy : F32, jump : Bool }

still : Walk
still = { dx: 0.0, dy: 0.0, jump: False }

Track : { at : Walker.State, stood : U64, highest : F32, fastest : F32 }

## `steps` steps of 1/60 s in a world of these static bodies.
run_with : Phys.Walk, List(Body), V, F32, U64, (U64 -> Walk) -> Track
run_with = |tuning, bodies, p, speed, steps, script| {
	all = [{ shape: tall, p, q: Quat.identity }].concat(bodies)
	bounds = all.map(|b| Collide.bounds(no_mesh, b.shape, b.p, b.q))
	seen = {
		p: all.map(|b| b.p),
		q: all.map(|b| b.q),
		v: all.map(|_| Vec3.zero),
		w: all.map(|_| Vec3.zero),
		lo: bounds.map(|b| b.0),
		hi: bounds.map(|b| b.1),
		flags: all.map(|_| Bodies.live),
		layer: all.map(|_| 1),
		mask: all.map(|_| 1),
		shape: all.map(|b| b.shape),
		kind: all.map_with_index(|_, i| if (i == 0) Bodies.kind_character else Bodies.kind_static),
	}
	alive = all.map_with_index(|_, i| i.to_u32_wrap())
	space = { grid: Broad.empty_grid, tree: Broad.empty_tree, chars: [0] }
	who = { i: 0, shape: tall, q: Quat.identity, layer: 1, mask: 1, walk: tuning, thin: 0.4 }
	var $t = { at: { p, fall: { x: 0.0, y: speed, z: 0.0 }, air: Bodies.no_ground }, stood: 0, highest: p.y, fastest: 0.0 }
	var $work = { got: [], near: { found: [], radix: [], counts: [], stack: [] }, others: [] }
	var $n = 0.U64
	while $n < steps {
		m = script($n)
		(next, work) = Walker.step(seen, space, alive, no_mesh, who, $t.at, { dx: m.dx, dy: m.dy, dz: 0.0, jump: m.jump }, -9.81, 1.0 / 60.0, $work)
		$work = work
		$t = {
			at: { p: next.p, fall: next.fall, air: next.air },
			stood: $t.stood + (if (next.air == 0) 1 else 0),
			highest: $t.highest.max(next.p.y),
			fastest: $t.fastest.max(next.fall.y.abs()),
		}
		$n = $n + 1
	}
	$t
}

run : List(Body), V, U64, (U64 -> Walk) -> Track
run = |bodies, p, steps, script| run_with(Phys.walk, bodies, p, 0.0, steps, script)

## The height of the centre of the character on a slope, at x.
on_slope : F32, F32 -> F32
on_slope = |degrees, x| {
	a = degrees * 0.017453293
	0.4 / Math.cos(a) + 0.5 - x * Math.sin(a) / Math.cos(a)
}

close : F32, F32, F32 -> Bool
close = |a, b, e| (a - b).abs() <= e

# Down and up slopes at 5 m/s: on the ground in 60 of 60 steps, 5 m level in 1 s, on the surface.
expect
	[5.0, 15.0, 30.0, 40.0].all(
		|degrees| [5.0, -5.0].all(
			|dx| {
				t = run([slope(degrees)], { x: 0.0, y: on_slope(degrees, 0.0) + 0.0001, z: 0.0 }, 61, |n| if (n == 0) still else { ..still, dx })
				t.stood == 61 and close(t.at.p.x, dx, 0.05) and close(t.at.p.y, on_slope(degrees, t.at.p.x), 0.01)
			},
		),
	)

# Ground steeper than `slope`: the character cannot walk up it and slides down it.
expect {
	at = |degrees| { x: 0.0, y: on_slope(degrees, 0.0) + 0.001, z: 0.0 }
	up = run([slope(50.0)], at(50.0), 60, |_| { ..still, dx: -3.0 })
	lies = run([slope(50.0)], at(50.0), 60, |_| still)
	gentle = run_with({ ..Phys.walk, slope: 1.0 }, [slope(50.0)], at(50.0), 0.0, 60, |_| { ..still, dx: -3.0 })
	up.stood == 0 and up.at.p.y < at(50.0).y and lies.at.p.x > 1.0 and gentle.stood == 60 and close(gentle.at.p.x, -3.0, 0.1)
}

floor : Body
floor = box(20.0, 1.0, 5.0, { x: 0.0, y: -1.0, z: 0.0 })

at_floor : V
at_floor = { x: 0.0, y: 0.9001, z: 0.0 }

## The end of a walk of 2 s at 3 m/s into a step of this height.
climbs : F32, F32 -> Bool
climbs = |step_up, rise| {
	ledge = box(4.0, rise / 2.0, 5.0, { x: 5.5, y: rise / 2.0, z: 0.0 })
	t = run_with({ ..Phys.walk, step_up }, [floor, ledge], at_floor, 0.0, 120, |_| { ..still, dx: 3.0 })
	over = close(t.at.p.x, 6.0, 0.1) and close(t.at.p.y, 0.9 + rise, 0.01) and t.stood == 120
	stopped = t.at.p.x < 1.25 and close(t.at.p.y, 0.9, 0.01)
	if !over and !stopped {
		crash "between the two"
	}
	over
}

# It climbs a step of `step_up`, and not one that is 0.05 m higher.
expect [0.1, 0.3, 0.45, 0.6].all(|step_up| climbs(step_up, step_up) and !climbs(step_up, step_up + 0.05))

# Down a step within `snap` it stays on the ground. Off a higher ledge it falls.
expect {
	off = |height| run([box(20.0, 1.0, 5.0, { x: 0.0, y: -1.0 - height, z: 0.0 }), box(5.0, 1.0, 5.0, { x: -4.0, y: -1.0, z: 0.0 })], at_floor, 60, |_| { ..still, dx: 3.0 })
	off(0.25).stood == 60 and close(off(0.25).at.p.y, 0.65, 0.01) and off(1.0).stood < 60 and close(off(1.0).at.p.y, -0.1, 0.01)
}

# A fall at 200 m/s ends on a platform 2 cm thick.
expect {
	t = run_with(Phys.walk, [box(3.0, 0.01, 3.0, Vec3.zero)], { x: 0.0, y: 30.0, z: 0.0 }, -200.0, 30, |_| still)
	t.at.air == 0 and close(t.at.p.y, 0.91, 0.01) and t.at.fall == Vec3.zero
}

# A roof ends the rise of a jump.
expect {
	roof = box(5.0, 0.1, 5.0, { x: 0.0, y: 2.4, z: 0.0 })
	t = run([floor, roof], at_floor, 40, |n| { ..still, dy: 8.0, jump: n == 5 })
	free = run([floor], at_floor, 40, |n| { ..still, dy: 8.0, jump: n == 5 })
	close(t.highest, 1.4, 0.01) and t.at.air == 0 and free.highest > 3.0
}

# In a notch between two steep slopes it stands, keeps no fall speed, and can jump out.
expect {
	left = slope(60.0)
	right = { ..left, q: Quat.conjugate(left.q), p: { ..left.p, x: -left.p.x } }
	wall = box(1.0, 9.0, 5.0, { x: 1.0, y: 0.0, z: 0.0 })
	[right, wall].all(
		|other| {
			script = |n| { ..still, dy: 5.0, jump: n == 200 }
			rest = run([left, other], { x: -0.5, y: 3.0, z: 0.0 }, 200, script)
			longer = run([left, other], rest.at.p, 199, |_| still)
			jumped = run([left, other], { x: -0.5, y: 3.0, z: 0.0 }, 215, script)
			rest.at.air == 0 and longer.stood >= 198 and longer.fastest < 1.0 and close(longer.at.p.y, rest.at.p.y, 0.01) and jumped.at.p.y > rest.at.p.y + 0.7
		},
	)
}

# `grace`: a jump works so many steps after the end of the ground, and only once.
expect {
	jump_at = |k| run([box(5.0, 1.0, 5.0, { x: -5.0, y: -1.0, z: 0.0 })], { x: -1.0, y: 0.9001, z: 0.0 }, 40, |n| { dx: 6.0, dy: 5.0, jump: n == k })
	left_at = run([box(5.0, 1.0, 5.0, { x: -5.0, y: -1.0, z: 0.0 })], { x: -1.0, y: 0.9001, z: 0.0 }, 40, |_| { ..still, dx: 6.0 }).stood
	twice = run([floor], at_floor, 40, |n| { ..still, dy: 5.0, jump: n >= 5 and n < 12 })
	once = run([floor], at_floor, 40, |n| { ..still, dy: 5.0, jump: n == 5 })
	jump_at(left_at + 6).highest > 1.5 and jump_at(left_at + 7).highest < 1.0 and twice.highest == once.highest
}

# A third plane at a move that leads into the first one: what is left goes along both.
expect {
	planes = with_plane(with_plane(no_planes, { x: 1.0, y: 0.0, z: 0.0 }), { x: 0.0, y: 1.0, z: 0.0 })
	slide({ x: 1.0, y: -1.0, z: 1.0 }, { x: 0.0, y: 0.0, z: 1.0 }, planes) == { x: 0.0, y: -1.0, z: 0.0 }
}
