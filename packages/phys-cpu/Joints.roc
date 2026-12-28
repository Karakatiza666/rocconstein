## The joints of the CPU world. Each step turns the joints of awake bodies into solver points
## (`Narrow.Contact` with a `kind`) after the contacts, so islands, parts and the warm start
## treat them as contacts. After the solve their impulses go back into the table.
##
## | Joint | Points |
## | --- | --- |
## | `Ball` | the anchors meet, the limit of the swing, the two limits of the twist |
## | `Hinge` | the anchors meet, the axes agree, the motor, the two limits of the angle |
## | `Rope` | the longest and the shortest distance |
import math.Math
import math.Quat
import math.Vec3
import phys.Phys
import phys.Wire
import Bodies
import Keys
import Narrow

Joints :: [].{

	## A joint in its slot. `spec`: with the motor as it is now. `lin`, `ang`: the impulses of the
	## step before that hold the anchors and the axes (world). `one`, `two`, `three`: those of the
	## other points, in the order of the table above.
	Joint : { gen : U32, spec : Phys.JointSpec, lin : Vec3.Vec3, ang : Vec3.Vec3, one : F32, two : F32, three : F32 }

	## `list`: by joint slot. `count`: the joints that are there. `apart`: the pair keys (lower
	## slot << 32 | higher slot) of joints whose bodies do not touch each other, sorted.
	Table : { list : List([None, Some(Joints.Joint)]), count : U64, apart : List(U64) }

	none : Joints.Table
	none = { list: [], count: 0, apart: [] }

	## A table for `cap` joints. It is empty when the size changes.
	sized : Joints.Table, U64 -> Joints.Table
	sized = |t, cap| if (t.list.len() == cap) t else { list: List.repeat(None, cap), count: 0, apart: [] }

	get : Joints.Table, U32 -> [None, Some(Joints.Joint)]
	get = |t, slot| t.list.get(slot.to_u64()) ?? None

	## The joint of this handle, or None when the handle is stale.
	named : Joints.Table, Phys.Joint -> [None, Some(Joints.Joint)]
	named = |t, handle|
		match Joints.get(t, handle.slot()) {
			Some(j) => if (j.gen == handle.gen()) Some(j) else None
			None => None
		}

	## Set or empty a slot.
	put : Joints.Table, U32, [None, Some(Joints.Joint)] -> Joints.Table
	put = |t, slot, joint| {
		touches = |x|
			match x {
				Some(j) => j.spec.collide
				None => True
			}
		same = touches(joint) and touches(Joints.get(t, slot))
		next = Joints.set(t, slot, joint)
		if same {
			return next
		}
		Joints.sort_apart(next)
	}

	## `put` that leaves `apart` as it is. `sort_apart` makes it right after many of them.
	set : Joints.Table, U32, [None, Some(Joints.Joint)] -> Joints.Table
	set = |t, slot, joint| {
		i = slot.to_u64()
		if i >= t.list.len() {
			return t
		}
		there = |x| if (is_some(x)) 1 else 0
		old = there(Joints.get(t, slot))
		{ list: list0, count, apart } = t
		list = list0.set(i, joint) ?? []
		{ list, count: count + there(joint) - old, apart }
	}

	sort_apart : Joints.Table -> Joints.Table
	sort_apart = |{ list, count, apart }| { list, count, apart: apart_of(list, apart) }

	new : Phys.JointSpec, U32 -> Joints.Joint
	new = |spec, gen| { gen, spec, lin: Vec3.zero, ang: Vec3.zero, one: 0.0, two: 0.0, three: 0.0 }

	## The motor of a hinge. Other joints have none.
	steer : Joints.Table, U32, Phys.Motor -> Joints.Table
	steer = |t, slot, motor|
		match Joints.get(t, slot) {
			Some(j) =>
				match j.spec.kind {
					Hinge(h) => { ..t, list: t.list.set(slot.to_u64(), Some({ ..j, spec: { ..j.spec, kind: Hinge({ ..h, motor }) } })) ?? [] }
					_ => t
				}
			None => t
		}

	## The slot of body b, or `cap` (a slot without a body) for a joint with the world.
	other : Phys.JointSpec, U64 -> U64
	other = |spec, cap|
		match spec.b {
			To(b) => b.slot().to_u64()
			World => cap
		}

	is_apart : Joints.Table, U64 -> Bool
	is_apart = |t, key| {
		var $lo = 0.U64
		var $hi = t.apart.len()
		while $lo < $hi {
			mid = ($lo + $hi) // 2
			if (t.apart.get(mid) ?? 0) < key {
				$lo = mid + 1
			} else {
				$hi = mid
			}
		}
		$lo < t.apart.len() and (t.apart.get($lo) ?? 0) == key
	}

	## The pairs without those of `apart`, in their order.
	filter : Joints.Table, List(U64) -> List(U64)
	filter = |t, pairs| {
		if t.apart.is_empty() {
			return pairs
		}
		var $pairs = pairs
		var $keep = 0.U64
		var $i = 0.U64
		while $i < $pairs.len() {
			key = $pairs.get($i) ?? 0
			if !Joints.is_apart(t, key) {
				$pairs = $pairs.set($keep, key) ?? []
				$keep = $keep + 1
			}
			$i = $i + 1
		}
		$pairs.take_first($keep)
	}

	## The points of the joints with an awake dynamic body, by joint slot, after `contacts`.
	points : List(Narrow.Contact), Joints.Table, Bodies.Hot, Bodies.Cold, F32 -> List(Narrow.Contact)
	points = |contacts, t, hot, cold, dt| {
		if t.count == 0 {
			return contacts
		}
		var $out = contacts
		var $slot = 0.U32
		for x in t.list {
			match x {
				Some(j) => {
					a = j.spec.a.slot().to_u64()
					b = Joints.other(j.spec, hot.flags.len())
					if moves(hot, cold, a) or moves(hot, cold, b) {
						$out = points_of($out, $slot, j, a, b, hot, dt)
					}
				}
				None => {}
			}
			$slot = $slot + 1
		}
		$out
	}

	## The number of contacts before the points of joints.
	contacts_in : List(Narrow.Contact) -> U64
	contacts_in = |all| {
		var $n = all.len()
		while $n > 0 and (all.get($n - 1) ?? Narrow.no_contact).kind != Narrow.touching {
			$n = $n - 1
		}
		$n
	}

	## The impulses of the solved points from index `first` on, for the next step.
	keep : Joints.Table, List(Narrow.Contact), U64 -> Joints.Table
	keep = |t, all, first| {
		{ list: list0, count, apart } = t
		var $list = list0
		var $k = first
		var $slot = 0xFFFFFFFF.U32
		while $k < all.len() {
			c = all.get($k) ?? Narrow.no_contact
			slot = c.id.shr_zf_wrap(3)
			match $list.get(slot.to_u64()) ?? None {
				Some(j0) => {
					# A limit that is far away has no point in this step, and no impulse.
					j = if (slot == $slot) j0 else Joints.new(j0.spec, j0.gen)
					sum = Vec3.add(Vec3.scale(c.n, c.jn), Vec3.add(Vec3.scale(c.t1, c.jt1), Vec3.scale(c.t2, c.jt2)))
					row = c.id.bitwise_and(7)
					next =
						if row == row_lin {
							{ ..j, lin: sum }
						} else if row == row_ang {
							{ ..j, ang: sum }
						} else if row == row_one {
							{ ..j, one: c.jn }
						} else if row == row_two {
							{ ..j, two: c.jn }
						} else {
							{ ..j, three: c.jn }
						}
					$list = $list.set(slot.to_u64(), Some(next)) ?? []
				}
				None => {}
			}
			$slot = slot
			$k = $k + 1
		}
		{ list: $list, count, apart }
	}

	## The impulse of the last step is above `break_at`.
	is_broken : Joints.Joint -> Bool
	is_broken = |j|
		match j.spec.break_at {
			Never => False
			Impulse(most) => {
				held =
					match j.spec.kind {
						Rope(_) => j.one.max(j.two)
						_ => Vec3.length(j.lin)
					}
				held > most
			}
		}

	## The impulses of a joint, for the private block of a snapshot (`impulse_bytes`).
	put_impulses : List(U8), Joints.Joint -> List(U8)
	put_impulses = |b, j| [j.lin.x, j.lin.y, j.lin.z, j.ang.x, j.ang.y, j.ang.z, j.one, j.two, j.three].fold(b, |o, x| Wire.put_f32(o, x))

	impulse_bytes : U64
	impulse_bytes = 36

	impulses_at : List(U8), U64, Joints.Joint -> Joints.Joint
	impulses_at = |b, at, j| {
		f = |k| Wire.f32_at(b, at + 4 * k)
		{ ..j, lin: { x: f(0), y: f(1), z: f(2) }, ang: { x: f(3), y: f(4), z: f(5) }, one: f(6), two: f(7), three: f(8) }
	}
}

V : Vec3.Vec3

Q : Quat.Quat

is_some : [None, Some(Joints.Joint)] -> Bool
is_some = |x|
	match x {
		Some(_) => True
		None => False
	}

apart_of : List([None, Some(Joints.Joint)]), List(U64) -> List(U64)
apart_of = |list, old| {
	var $keys = old.clear()
	for x in list {
		match x {
			Some(j) =>
				match j.spec.b {
					To(b) =>
						if !j.spec.collide {
							(s, t) = (j.spec.a.slot().to_u64(), b.slot().to_u64())
							$keys = $keys.append(s.min(t).shl_wrap(32).bitwise_or(s.max(t)))
						}
					World => {}
				}
			None => {}
		}
	}
	if ($keys.len() < 2) $keys else Keys.sort($keys, [], []).0
}

## The points of a joint (the low 3 bits of `id`).
row_lin : U32
row_lin = 0

row_ang : U32
row_ang = 1

row_one : U32
row_one = 2

row_two : U32
row_two = 3

row_three : U32
row_three = 4

## The share of an error that one step takes away.
push_back : F32
push_back = 0.2

## A limit gets a point when it is this near (metres or radians), or when the bodies can reach
## it in this step.
near : F32
near = 0.25

pi : F32
pi = 3.1415927

ex : V
ex = { x: 1.0, y: 0.0, z: 0.0 }

ez : V
ez = { x: 0.0, y: 0.0, z: 1.0 }

moves : Bodies.Hot, Bodies.Cold, U64 -> Bool
moves = |hot, cold, i| (cold.kind.get(i) ?? 0) == Bodies.kind_dynamic and !Bodies.is_on(hot.flags.get(i) ?? 0, Bodies.asleep)

## The bodies of a joint in the world: slots, arms to the anchors, frames, and the velocities of
## b against a.
Pair : { a : U32, b : U32, ra : V, rb : V, apart : V, qa : Q, qb : Q, v : V, w : V, id : U32, dt : F32 }

points_of : List(Narrow.Contact), U32, Joints.Joint, U64, U64, Bodies.Hot, F32 -> List(Narrow.Contact)
points_of = |out, slot, j, a, b, hot, dt| {
	frame = |i, on| {
		q = hot.q.get(i) ?? Quat.identity
		(Quat.rotate({ x: on.x, y: on.y, z: on.z }, q), Quat.mul(q, { x: on.qx, y: on.qy, z: on.qz, w: on.qw }))
	}
	at = |i| hot.p.get(i) ?? Vec3.zero
	v = |i| hot.v.get(i) ?? Vec3.zero
	w = |i| hot.w.get(i) ?? Vec3.zero
	(ra, qa) = frame(a, j.spec.on_a)
	# The slot of the world is out of the lists: pose zero, at rest.
	(rb, qb) = frame(b, j.spec.on_b)
	pair = {
		a: a.to_u32_wrap(),
		b: b.to_u32_wrap(),
		ra,
		rb,
		apart: Vec3.sub(Vec3.add(at(b), rb), Vec3.add(at(a), ra)),
		qa,
		qb,
		v: Vec3.sub(Vec3.add(v(b), Vec3.cross(w(b), rb)), Vec3.add(v(a), Vec3.cross(w(a), ra))),
		w: Vec3.sub(w(b), w(a)),
		id: slot.shl_wrap(3),
		dt,
	}
	match j.spec.kind {
		Ball(k) => ball(anchors(out, pair, j.lin), pair, j, k.swing, k.twist)
		Hinge(k) => hinge(anchors(out, pair, j.lin), pair, j, k.lo, k.hi, k.motor)
		Rope(k) => rope(out, pair, j, k.min, k.max, k.spring)
		_ => out
	}
}

point : Pair, U32, U32, V, F32 -> Narrow.Contact
point = |pair, kind, row, n, vmin| {
	t1 = Vec3.normalize(if (n.z.abs() < 0.7) Vec3.cross(ez, n) else Vec3.cross(ex, n))
	{ ..Narrow.no_contact, a: pair.a, b: pair.b, ra: pair.ra, rb: pair.rb, n, t1, t2: Vec3.cross(n, t1), vmin, id: pair.id.bitwise_or(row), kind }
}

with_impulse : Narrow.Contact, V -> Narrow.Contact
with_impulse = |c, sum| { ..c, jn: Vec3.dot(sum, c.n), jt1: Vec3.dot(sum, c.t1), jt2: Vec3.dot(sum, c.t2) }

## The anchors meet.
anchors : List(Narrow.Contact), Pair, V -> List(Narrow.Contact)
anchors = |out, pair, held| {
	len = Vec3.length(pair.apart)
	n = if (len > 0.000001) Vec3.scale(pair.apart, -1.0 / len) else ex
	out.append(with_impulse(point(pair, Narrow.pinned, row_lin, n, push_back * len / pair.dt), held))
}

## A limit with `room` left: the bodies may close at most that room in this step. n points away
## from the limit.
limit : List(Narrow.Contact), Pair, U32, U32, V, F32, F32, F32 -> List(Narrow.Contact)
limit = |out, pair, kind, row, n, room, speed, held| {
	if room > near and room > 2.0 * speed.abs() * pair.dt {
		return out
	}
	vmin = if (room > 0.0) -room / pair.dt else -push_back * room / pair.dt
	out.append({ ..point(pair, kind, row, n, vmin), jn: held })
}

hinge : List(Narrow.Contact), Pair, Joints.Joint, F32, F32, Phys.Motor -> List(Narrow.Contact)
hinge = |out, pair, j, lo, hi, motor| {
	axis = Quat.rotate(ex, pair.qa)
	off = Vec3.cross(Quat.rotate(ex, pair.qb), axis)
	len = Vec3.length(off)
	n = if (len > 0.000001) Vec3.scale(off, 1.0 / len) else Vec3.normalize(if (axis.z.abs() < 0.7) Vec3.cross(ez, axis) else Vec3.cross(ex, axis))
	lines = { ..point(pair, Narrow.lined, row_ang, n, push_back * len / pair.dt), t1: Vec3.cross(axis, n), t2: axis }
	out1 = out.append({ ..with_impulse(lines, j.ang), jt2: 0.0 })

	# The angle that is nearest to the middle of the limits.
	mid = (lo + hi) * 0.5
	angle = mid + wrapped(twist_of(pair) - mid)
	speed = Vec3.dot(pair.w, axis)
	out2 =
		match motor {
			Off => out1
			Speed(m) => out1.append({ ..point(pair, Narrow.driven, row_one, axis, m.target), jn: j.one, most: m.max * pair.dt })
			Hold(m) =>
				match spring_of(m.spring, wrapped(m.target - angle), pair.dt) {
					Rate(r) => out1.append({ ..point(pair, Narrow.driven, row_one, axis, r.vmin), jn: j.one, most: m.max * pair.dt, soft: r.soft })
					Loose => out1
				}
		}
	if hi - lo >= 2.0 * pi {
		out2
	} else {
		limit(limit(out2, pair, Narrow.turned, row_two, axis, angle - lo, speed, j.two), pair, Narrow.turned, row_three, Vec3.neg(axis), hi - angle, speed, j.three)
	}
}

ball : List(Narrow.Contact), Pair, Joints.Joint, F32, F32 -> List(Narrow.Contact)
ball = |out, pair, j, swing, twist| {
	xa = Quat.rotate(ex, pair.qa)
	xb = Quat.rotate(ex, pair.qb)
	turn = Vec3.cross(xa, xb)
	len = Vec3.length(turn)
	out1 =
		if swing >= pi or len < 0.000001 {
			out
		} else {
			n = Vec3.scale(turn, -1.0 / len)
			limit(out, pair, Narrow.turned, row_one, n, swing - Math.atan2({ x: Vec3.dot(xa, xb), y: len }), Vec3.dot(pair.w, n), j.one)
		}
	between = Vec3.add(xa, xb)
	size = Vec3.length(between)
	if twist >= pi or size < 0.001 {
		return out1
	}
	axis = Vec3.scale(between, 1.0 / size)
	angle = twist_of(pair)
	speed = Vec3.dot(pair.w, axis)
	limit(limit(out1, pair, Narrow.turned, row_two, axis, angle + twist, speed, j.two), pair, Narrow.turned, row_three, Vec3.neg(axis), twist - angle, speed, j.three)
}

rope : List(Narrow.Contact), Pair, Joints.Joint, F32, F32, [Hard, Soft(Phys.Spring)] -> List(Narrow.Contact)
rope = |out, pair, j, least, most, spring| {
	len = Vec3.length(pair.apart)
	along = if (len > 0.000001) Vec3.scale(pair.apart, 1.0 / len) else { x: 0.0, y: 1.0, z: 0.0 }
	speed = Vec3.dot(pair.v, along)
	pull = Vec3.neg(along)
	match spring {
		Hard => {
			out1 = limit(out, pair, Narrow.roped, row_one, pull, most - len, speed, j.one)
			if (least > 0.0) limit(out1, pair, Narrow.roped, row_two, along, len - least, speed, j.two) else out1
		}
		Soft(s) => {
			out1 = stretched(out, pair, s, row_one, pull, len - most, j.one)
			stretched(out1, pair, s, row_two, along, least - len, j.two)
		}
	}
}

## A soft rope that is `by` metres out of its range, which pushes along n.
stretched : List(Narrow.Contact), Pair, Phys.Spring, U32, V, F32, F32 -> List(Narrow.Contact)
stretched = |out, pair, spring, row, n, by, held| {
	if by <= 0.0 {
		return out
	}
	match spring_of(spring, by, pair.dt) {
		Rate(r) => out.append({ ..point(pair, Narrow.roped, row, n, r.vmin), jn: held, soft: r.soft })
		Loose => out
	}
}

## A spring as a point: the target speed at the distance `by` from its rest, and the softness
## (`Narrow.Contact.soft`). This is the implicit step of a damped spring, so any stiffness is
## stable.
spring_of : Phys.Spring, F32, F32 -> [Loose, Rate({ vmin : F32, soft : F32 })]
spring_of = |s, by, dt| {
	omega = 2.0 * pi * s.hertz
	stiff = 2.0 * s.damping + dt * omega
	if omega <= 0.0 or stiff <= 0.0 {
		Loose
	} else {
		Rate({ vmin: by * omega / stiff, soft: 1.0 / (dt * omega * stiff) })
	}
}

## The angle of frame b against frame a around their x axis, from -pi to pi.
twist_of : Pair -> F32
twist_of = |pair| {
	q = Quat.mul(Quat.conjugate(pair.qa), pair.qb)
	wrapped(2.0 * Math.atan2({ x: q.w, y: q.x }))
}

## The same angle from -pi to pi.
wrapped : F32 -> F32
wrapped = |angle| {
	var $a = angle
	var $n = 0.U64
	while $a > pi and $n < 64 {
		$a = $a - 2.0 * pi
		$n = $n + 1
	}
	while $a < -pi and $n < 64 {
		$a = $a + 2.0 * pi
		$n = $n + 1
	}
	$a
}
