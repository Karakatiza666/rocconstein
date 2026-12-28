## The solver of the CPU world: sequential impulses with a warm start, island by island. `solve`
## runs it in place. A step with forks (docs/design/perf/cpu-physics.md 8.2) cuts the islands into
## parts of bytes (`parts`; an island is never cut); `run` solves the islands of a part (a pure
## function of its bytes), and `merge` writes the velocities and impulses back. Two islands
## share no body with mass, so the parts give the bits of `solve`.
##
## | Part | Words |
## | --- | --- |
## | in | `tag` (2), lock, body count, point count; a body: slot, v (3), w (3), inv_m, ii (6); a point: index, local a, local b, ra, rb, n, t1, t2 (3 each), vmin, jn, jt1, jt2, kind, most, soft |
## | out | body count, point count; a body: slot, v (3), w (3); a point: index, mn, mt1, mt2, jn, jt1, jt2 |
import math.Quat
import math.Vec3
import phys.Wire
import Bodies
import Keys
import Narrow

Solve :: [].{

	## The velocities of a body in the solver, and its inverse mass and world inertia.
	Solv : { v : Vec3.Vec3, w : Vec3.Vec3, inv_m : F32, ii : Solve.Sym }

	## A symmetric 3 by 3 matrix.
	Sym : { xx : F32, xy : F32, xz : F32, yy : F32, yz : F32, zz : F32 }

	## The first word of a part of the solve.
	tag : U32
	tag = 2

	## Solver passes and friction.
	passes : U64
	passes = 6

	## More turns over the points of joints, after each pass.
	joint_turns : U64
	joint_turns = 2

	friction : F32
	friction = 0.5

	no_solv : Solve.Solv
	no_solv = { v: zero, w: zero, inv_m: 0.0, ii: { xx: 0.0, xy: 0.0, xz: 0.0, yy: 0.0, yz: 0.0, zz: 0.0 } }

	## R diag(d) R^T, R the rotation of q.
	world_inertia : Quat.Quat, Vec3.Vec3 -> Solve.Sym
	world_inertia = |q, d| inertia_of(q, d)

	## A 2D world keeps z at 0 and turns only about z.
	locked : Vec3.Vec3, Bool -> Vec3.Vec3
	locked = |v, lock| lock_v(v, lock)

	spin_locked : Vec3.Vec3, Bool -> Vec3.Vec3
	spin_locked = |w, lock| lock_w(w, lock)

	## The masses of each contact, the warm start (the impulses of `warm`, once), then
	## `passes` passes over the contacts in `order` (island by island), in place.
	solve : List(Solve.Solv), List(Narrow.Contact), List(U32), Bool -> (List(Solve.Solv), List(Narrow.Contact))
	solve = |solv, contacts, order, lock| solve_all(solv, contacts, order, lock)

	## The parts of the islands: `order` (the points by island) cut at island ends, a part
	## closes at `chunk` points or more, at most `most` parts (then a part takes more points).
	## `roots`: the root slot of the island of each point. A part has the solver bodies of its
	## points (one without mass is read only) and the points in island order. The parts are
	## written into the lists of `pool` (as `Narrow.parts`); `work` holds the work lists of the
	## cut (local index by slot, the slots and points of a part), kept for the next step.
	parts : List(List(U8)), List(List(U8)), Solve.Work, List(Solve.Solv), List(Narrow.Contact), List(U32), List(U32), Bool, U64, U64 -> (List(List(U8)), List(List(U8)), Solve.Work)
	parts = |pool, spare, work0, solv, contacts, order, roots, lock, chunk, most| {
		total = order.len()
		if total == 0 {
			(p0, s0) = Narrow.cut(pool, spare, 0)
			return (p0, s0, work0)
		}
		size = chunk.max((total + most - 1) // most.max(1)).max(1)
		(local0, slots0, points0) = work0
		var $local = Keys.fill(local0, no_local, solv.len())
		var $slots = slots0.clear()
		var $points = points0.clear()
		var $out = pool
		var $spare = spare
		var $n = 0.U64
		var $j = 0.U64
		while $j < total {
			k = order.get($j) ?? 0
			root = roots.get(k.to_u64()) ?? 0
			before = if ($j == 0) root else roots.get((order.get($j - 1) ?? 0).to_u64()) ?? 0
			if root != before and $points.len() >= size {
				(buf, out1, spare1) = Narrow.take($out, $spare, $n)
				$spare = spare1
				$out = Narrow.give(out1, $n, encode(buf, solv, contacts, $local, $slots, $points, lock))
				$n = $n + 1
				for s in $slots {
					$local = $local.set(s.to_u64(), no_local) ?? []
				}
				$slots = $slots.clear()
				$points = $points.clear()
			}
			c = contacts.get(k.to_u64()) ?? Narrow.no_contact
			(l1, s1) = add_body($local, $slots, c.a)
			(l2, s2) = add_body(l1, s1, c.b)
			$local = l2
			$slots = s2
			$points = $points.append(k)
			$j = $j + 1
		}
		(buf, out2, spare2) = Narrow.take($out, $spare, $n)
		last = encode(buf, solv, contacts, $local, $slots, $points, lock)
		(p3, s3) = Narrow.cut(Narrow.give(out2, $n, last), spare2, $n + 1)
		(p3, s3, ($local, $slots, $points))
	}

	## The work lists of `parts`: a local index by slot, the slots and the points of a part.
	Work : (List(U32), List(U32), List(U32))

	## No work lists yet.
	work : Solve.Work
	work = ([], [], [])

	## The work lists of `run` on a lane (as `Narrow.Lane`).
	Lane : { solv : List(Solve.Solv), contacts : List(Narrow.Contact), order : List(U32), slots : List(U32) }

	lane : Solve.Lane
	lane = { solv: [], contacts: [], order: [], slots: [] }

	## Solve the islands of a part. The answer is written into the list of the part, after the
	## part is read into the lane.
	run : Solve.Lane, List(U8) -> (Solve.Lane, List(U8))
	run = |lane0, part| {
		lock = Wire.word_at(part, 4) != 0
		bodies = Wire.word_at(part, 8).to_u64()
		count = Wire.word_at(part, 12).to_u64()
		{ solv: solv0, contacts: contacts0, order: order0, slots: slots0 } = lane0
		var $solv = solv0.clear()
		var $slots = slots0.clear()
		var $i = 0.U64
		while $i < bodies {
			at = 16 + $i * body_bytes
			$slots = $slots.append(Wire.word_at(part, at))
			$solv = $solv.append({
				v: vec_at(part, at + 4),
				w: vec_at(part, at + 16),
				inv_m: Wire.f32_at(part, at + 28),
				ii: { xx: Wire.f32_at(part, at + 32), xy: Wire.f32_at(part, at + 36), xz: Wire.f32_at(part, at + 40), yy: Wire.f32_at(part, at + 44), yz: Wire.f32_at(part, at + 48), zz: Wire.f32_at(part, at + 52) },
			})
			$i = $i + 1
		}
		points_at = 16 + bodies * body_bytes
		var $contacts = contacts0.clear()
		var $order = order0.clear()
		$i = 0
		while $i < count {
			at = points_at + $i * point_bytes
			# `id` holds the index of the point in the world (the answer names it).
			$contacts = $contacts.append({
				a: Wire.word_at(part, at + 4),
				b: Wire.word_at(part, at + 8),
				ra: vec_at(part, at + 12),
				rb: vec_at(part, at + 24),
				n: vec_at(part, at + 36),
				t1: vec_at(part, at + 48),
				t2: vec_at(part, at + 60),
				mn: 0.0,
				mt1: 0.0,
				mt2: 0.0,
				vmin: Wire.f32_at(part, at + 72),
				jn: Wire.f32_at(part, at + 76),
				jt1: Wire.f32_at(part, at + 80),
				jt2: Wire.f32_at(part, at + 84),
				id: Wire.word_at(part, at),
				kind: Wire.word_at(part, at + 88),
				most: Wire.f32_at(part, at + 92),
				soft: Wire.f32_at(part, at + 96),
			})
			$order = $order.append($i.to_u32_wrap())
			$i = $i + 1
		}
		(solv2, contacts2) = solve_all($solv, $contacts, $order, lock)
		var $out = Wire.put(Wire.put(part.clear(), bodies.to_u32_wrap()), count.to_u32_wrap())
		$i = 0
		while $i < bodies {
			x = solv2.get($i) ?? Solve.no_solv
			$out = put_vec(put_vec(Wire.put($out, $slots.get($i) ?? 0), x.v), x.w)
			$i = $i + 1
		}
		for c in contacts2 {
			$out = Wire.put($out, c.id)
			$out = Wire.put_f32(Wire.put_f32(Wire.put_f32($out, c.mn), c.mt1), c.mt2)
			$out = Wire.put_f32(Wire.put_f32(Wire.put_f32($out, c.jn), c.jt1), c.jt2)
		}
		({ solv: solv2, contacts: contacts2, order: $order, slots: $slots }, $out)
	}

	## Write the answer of a part (`run`) back: the velocities of the awake dynamic bodies (the
	## bodies with mass) and the masses and impulses of the points.
	merge : List(Solve.Solv), List(Narrow.Contact), List(U8), List(U32), List(U8) -> (List(Solve.Solv), List(Narrow.Contact))
	merge = |solv, contacts, flags, kinds, answer| {
		bodies = Wire.word_at(answer, 0).to_u64()
		count = Wire.word_at(answer, 4).to_u64()
		var $solv = solv
		var $contacts = contacts
		var $i = 0.U64
		while $i < bodies {
			at = 8 + $i * 28
			slot = Wire.word_at(answer, at).to_u64()
			if (kinds.get(slot) ?? 0) == Bodies.kind_dynamic and !Bodies.is_on(flags.get(slot) ?? 0, Bodies.asleep) {
				x = $solv.get(slot) ?? Solve.no_solv
				$solv = $solv.set(slot, { ..x, v: vec_at(answer, at + 4), w: vec_at(answer, at + 16) }) ?? []
			}
			$i = $i + 1
		}
		points_at = 8 + bodies * 28
		$i = 0
		while $i < count {
			at = points_at + $i * 28
			k = Wire.word_at(answer, at).to_u64()
			c = $contacts.get(k) ?? Narrow.no_contact
			$contacts = $contacts.set(k, { ..c, mn: Wire.f32_at(answer, at + 4), mt1: Wire.f32_at(answer, at + 8), mt2: Wire.f32_at(answer, at + 12), jn: Wire.f32_at(answer, at + 16), jt1: Wire.f32_at(answer, at + 20), jt2: Wire.f32_at(answer, at + 24) }) ?? []
			$i = $i + 1
		}
		($solv, $contacts)
	}
}

V : Vec3.Vec3

Q : Quat.Quat

ex : V
ex = { x: 1.0, y: 0.0, z: 0.0 }

ey : V
ey = { x: 0.0, y: 1.0, z: 0.0 }

ez : V
ez = { x: 0.0, y: 0.0, z: 1.0 }

zero : V
zero = Vec3.zero

no_local : U32
no_local = 0xFFFFFFFF

## Bytes of a body and a point in a part.
body_bytes : U64
body_bytes = 56

point_bytes : U64
point_bytes = 100

## The local index of a slot in a part; a new slot goes at the end.
add_body : List(U32), List(U32), U32 -> (List(U32), List(U32))
add_body = |local, slots, slot| {
	if (local.get(slot.to_u64()) ?? 0) != no_local {
		(local, slots)
	} else {
		n = slots.len().to_u32_wrap()
		(local.set(slot.to_u64(), n) ?? [], slots.append(slot))
	}
}

encode : List(U8), List(Solve.Solv), List(Narrow.Contact), List(U32), List(U32), List(U32), Bool -> List(U8)
encode = |buf, solv, contacts, local, slots, points, lock| {
	var $b = Wire.put(Wire.put(Wire.put(Wire.put(buf, Solve.tag), if (lock) 1 else 0), slots.len().to_u32_wrap()), points.len().to_u32_wrap())
	for s in slots {
		x = solv.get(s.to_u64()) ?? Solve.no_solv
		$b = put_vec(put_vec(Wire.put($b, s), x.v), x.w)
		$b = Wire.put_f32($b, x.inv_m)
		$b = Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32($b, x.ii.xx), x.ii.xy), x.ii.xz), x.ii.yy), x.ii.yz), x.ii.zz)
	}
	for k in points {
		c = contacts.get(k.to_u64()) ?? Narrow.no_contact
		$b = Wire.put(Wire.put(Wire.put($b, k), local.get(c.a.to_u64()) ?? 0), local.get(c.b.to_u64()) ?? 0)
		$b = put_vec(put_vec(put_vec(put_vec(put_vec($b, c.ra), c.rb), c.n), c.t1), c.t2)
		$b = Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32($b, c.vmin), c.jn), c.jt1), c.jt2)
		$b = Wire.put_f32(Wire.put_f32(Wire.put($b, c.kind), c.most), c.soft)
	}
	$b
}

put_vec : List(U8), V -> List(U8)
put_vec = |b, v| Wire.put_f32(Wire.put_f32(Wire.put_f32(b, v.x), v.y), v.z)

vec_at : List(U8), U64 -> V
vec_at = |b, at| { x: Wire.f32_at(b, at), y: Wire.f32_at(b, at + 4), z: Wire.f32_at(b, at + 8) }

lock_v : V, Bool -> V
lock_v = |v, lock| if (lock) { ..v, z: 0.0 } else v

lock_w : V, Bool -> V
lock_w = |w, lock| if (lock) { x: 0.0, y: 0.0, z: w.z } else w

## R diag(d) R^T, R the rotation of q.
inertia_of : Q, V -> Solve.Sym
inertia_of = |q, d| {
	c0 = Quat.rotate(ex, q)
	c1 = Quat.rotate(ey, q)
	c2 = Quat.rotate(ez, q)
	{
		xx: d.x * c0.x * c0.x + d.y * c1.x * c1.x + d.z * c2.x * c2.x,
		xy: d.x * c0.x * c0.y + d.y * c1.x * c1.y + d.z * c2.x * c2.y,
		xz: d.x * c0.x * c0.z + d.y * c1.x * c1.z + d.z * c2.x * c2.z,
		yy: d.x * c0.y * c0.y + d.y * c1.y * c1.y + d.z * c2.y * c2.y,
		yz: d.x * c0.y * c0.z + d.y * c1.y * c1.z + d.z * c2.y * c2.z,
		zz: d.x * c0.z * c0.z + d.y * c1.z * c1.z + d.z * c2.z * c2.z,
	}
}

times : Solve.Sym, V -> V
times = |m, v| {
	x: m.xx * v.x + m.xy * v.y + m.xz * v.z,
	y: m.xy * v.x + m.yy * v.y + m.yz * v.z,
	z: m.xz * v.x + m.yz * v.y + m.zz * v.z,
}

## The mass of a contact along `dir`.
mass_along : Solve.Solv, Solve.Solv, V, V, V -> F32
mass_along = |sa, sb, ra, rb, dir| {
	ka = Vec3.dot(dir, Vec3.cross(times(sa.ii, Vec3.cross(ra, dir)), ra))
	kb = Vec3.dot(dir, Vec3.cross(times(sb.ii, Vec3.cross(rb, dir)), rb))
	k = sa.inv_m + sb.inv_m + ka + kb
	if (k > 0.0) 1.0 / k else 0.0
}

## The velocity of b against a at the contact.
relative : Solve.Solv, Solve.Solv, V, V -> V
relative = |sa, sb, ra, rb| Vec3.sub(Vec3.add(sb.v, Vec3.cross(sb.w, rb)), Vec3.add(sa.v, Vec3.cross(sa.w, ra)))

## Impulse p on b at rb, and -p on a at ra.
apply : Solve.Solv, Solve.Solv, V, V, V, Bool -> (Solve.Solv, Solve.Solv)
apply = |sa, sb, ra, rb, p, lock| {
	a = {
		..sa,
		v: lock_v(Vec3.sub(sa.v, Vec3.scale(p, sa.inv_m)), lock),
		w: lock_w(Vec3.sub(sa.w, times(sa.ii, Vec3.cross(ra, p))), lock),
	}
	b = {
		..sb,
		v: lock_v(Vec3.add(sb.v, Vec3.scale(p, sb.inv_m)), lock),
		w: lock_w(Vec3.add(sb.w, times(sb.ii, Vec3.cross(rb, p))), lock),
	}
	(a, b)
}

## Impulse p on b and -p on a, at the arms or, for a point that works on the turn, as a twist.
push : U32, Solve.Solv, Solve.Solv, V, V, V, Bool -> (Solve.Solv, Solve.Solv)
push = |kind, sa, sb, ra, rb, p, lock| {
	if kind < Narrow.lined {
		return apply(sa, sb, ra, rb, p, lock)
	}
	(
		{ ..sa, w: lock_w(Vec3.sub(sa.w, times(sa.ii, p)), lock) },
		{ ..sb, w: lock_w(Vec3.add(sb.w, times(sb.ii, p)), lock) },
	)
}

## The masses of a point of a joint. A tangent that the kind does not use has mass 0.
joint_masses : Narrow.Contact, Solve.Solv, Solve.Solv -> Narrow.Contact
joint_masses = |c, sa, sb| {
	mass = |dir|
		if c.kind < Narrow.lined {
			mass_along(sa, sb, c.ra, c.rb, dir)
		} else {
			k = Vec3.dot(dir, times(sa.ii, dir)) + Vec3.dot(dir, times(sb.ii, dir))
			if (k > 0.0) 1.0 / k else 0.0
		}
	{
		..c,
		mn: mass(c.n) / (1.0 + c.soft),
		mt1: if (c.kind == Narrow.pinned or c.kind == Narrow.lined) mass(c.t1) else 0.0,
		mt2: if (c.kind == Narrow.pinned) mass(c.t2) else 0.0,
	}
}

## One pass over a point of a joint: the tangents first, then n.
joint_point : Narrow.Contact, Solve.Solv, Solve.Solv, Bool -> (Solve.Solv, Solve.Solv, Narrow.Contact)
joint_point = |c, sa0, sb0, lock| {
	speed = |sa, sb, dir| Vec3.dot(if (c.kind < Narrow.lined) relative(sa, sb, c.ra, c.rb) else Vec3.sub(sb.w, sa.w), dir)
	(sa1, sb1, jt1) =
		if c.mt1 == 0.0 {
			(sa0, sb0, c.jt1)
		} else {
			more = -c.mt1 * speed(sa0, sb0, c.t1)
			(a, b) = push(c.kind, sa0, sb0, c.ra, c.rb, Vec3.scale(c.t1, more), lock)
			(a, b, c.jt1 + more)
		}
	(sa2, sb2, jt2) =
		if c.mt2 == 0.0 {
			(sa1, sb1, c.jt2)
		} else {
			more = -c.mt2 * speed(sa1, sb1, c.t2)
			(a, b) = push(c.kind, sa1, sb1, c.ra, c.rb, Vec3.scale(c.t2, more), lock)
			(a, b, c.jt2 + more)
		}
	want = c.jn + c.mn * (c.vmin - speed(sa2, sb2, c.n)) - c.jn * c.soft / (1.0 + c.soft)
	jn =
		if c.kind == Narrow.pinned or c.kind == Narrow.lined {
			want
		} else if c.kind == Narrow.driven {
			want.max(-c.most).min(c.most)
		} else {
			want.max(0.0)
		}
	(sa3, sb3) = push(c.kind, sa2, sb2, c.ra, c.rb, Vec3.scale(c.n, jn - c.jn), lock)
	(sa3, sb3, { ..c, jn, jt1, jt2 })
}

## Sequential impulses: the masses of each contact, the warm start, then `passes` passes over
## the contacts in `order` (island by island). Two islands share no body with mass, so the
## order of the islands does not change the bits of an island.
solve_all : List(Solve.Solv), List(Narrow.Contact), List(U32), Bool -> (List(Solve.Solv), List(Narrow.Contact))
solve_all = |solv, contacts, order, lock| {
	var $contacts = contacts
	var $joined = False
	var $k = 0.U64
	while $k < $contacts.len() {
		c = $contacts.get($k) ?? Narrow.no_contact
		$joined = $joined or c.kind != Narrow.touching
		sa = solv.get(c.a.to_u64()) ?? Solve.no_solv
		sb = solv.get(c.b.to_u64()) ?? Solve.no_solv
		$contacts = $contacts.set($k, if (c.kind == Narrow.touching) { ..c, mn: mass_along(sa, sb, c.ra, c.rb, c.n), mt1: mass_along(sa, sb, c.ra, c.rb, c.t1), mt2: mass_along(sa, sb, c.ra, c.rb, c.t2) } else joint_masses(c, sa, sb)) ?? []
		$k = $k + 1
	}
	# The warm start: the impulses of the step before (`warm`), once, in point order.
	var $solv = solv
	for at in order {
		c = $contacts.get(at.to_u64()) ?? Narrow.no_contact
		if c.jn != 0.0 or c.jt1 != 0.0 or c.jt2 != 0.0 {
			ia = c.a.to_u64()
			ib = c.b.to_u64()
			p = Vec3.add(Vec3.scale(c.n, c.jn), Vec3.add(Vec3.scale(c.t1, c.jt1), Vec3.scale(c.t2, c.jt2)))
			(sa1, sb1) = push(c.kind, $solv.get(ia) ?? Solve.no_solv, $solv.get(ib) ?? Solve.no_solv, c.ra, c.rb, p, lock)
			$solv = $solv.set(ia, sa1) ?? []
			$solv = $solv.set(ib, sb1) ?? []
		}
	}
	var $pass = 0.U64
	while $pass < Solve.passes {
		for at in order {
			k = at.to_u64()
			c = $contacts.get(k) ?? Narrow.no_contact
			ia = c.a.to_u64()
			ib = c.b.to_u64()
			sa0 = $solv.get(ia) ?? Solve.no_solv
			sb0 = $solv.get(ib) ?? Solve.no_solv
			if c.kind == Narrow.touching {
				vn = Vec3.dot(relative(sa0, sb0, c.ra, c.rb), c.n)
				jn = (c.jn + c.mn * (c.vmin - vn)).max(0.0)
				(sa1, sb1) = apply(sa0, sb0, c.ra, c.rb, Vec3.scale(c.n, jn - c.jn), lock)
				limit = Solve.friction * jn
				v1 = relative(sa1, sb1, c.ra, c.rb)
				jt1 = (c.jt1 - c.mt1 * Vec3.dot(v1, c.t1)).max(-limit).min(limit)
				(sa2, sb2) = apply(sa1, sb1, c.ra, c.rb, Vec3.scale(c.t1, jt1 - c.jt1), lock)
				v2 = relative(sa2, sb2, c.ra, c.rb)
				jt2 = (c.jt2 - c.mt2 * Vec3.dot(v2, c.t2)).max(-limit).min(limit)
				(sa3, sb3) = apply(sa2, sb2, c.ra, c.rb, Vec3.scale(c.t2, jt2 - c.jt2), lock)
				$solv = $solv.set(ia, sa3) ?? []
				$solv = $solv.set(ib, sb3) ?? []
				$contacts = $contacts.set(k, { ..c, jn, jt1, jt2 }) ?? []
			} else {
				(sa1, sb1, c1) = joint_point(c, sa0, sb0, lock)
				$solv = $solv.set(ia, sa1) ?? []
				$solv = $solv.set(ib, sb1) ?? []
				$contacts = $contacts.set(k, c1) ?? []
			}
		}
		# One turn moves the correction of a chain by one joint against the order, so the joints
		# get more turns than the contacts, in alternating directions.
		if $joined {
			var $turn = 0.U64
			while $turn < Solve.joint_turns {
				var $j = 0.U64
				while $j < order.len() {
					k = (order.get(if ($turn % 2 == 0) order.len() - 1 - $j else $j) ?? 0).to_u64()
					c = $contacts.get(k) ?? Narrow.no_contact
					if c.kind != Narrow.touching {
						ia = c.a.to_u64()
						ib = c.b.to_u64()
						(sa1, sb1, c1) = joint_point(c, $solv.get(ia) ?? Solve.no_solv, $solv.get(ib) ?? Solve.no_solv, lock)
						$solv = $solv.set(ia, sa1) ?? []
						$solv = $solv.set(ib, sb1) ?? []
						$contacts = $contacts.set(k, c1) ?? []
					}
					$j = $j + 1
				}
				$turn = $turn + 1
			}
		}
		$pass = $pass + 1
	}
	($solv, $contacts)
}
