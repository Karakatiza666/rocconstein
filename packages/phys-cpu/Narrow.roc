## The narrow phase of the CPU world: the contact points of the pairs of the broad phase, in
## key order. `sweep` runs it in place. A step with forks (docs/design/perf/cpu-physics.md 8.2)
## cuts the pairs into parts of bytes (`parts`); `run` gives the points of the pairs of a part
## (a pure function of its bytes and the meshes with an id), and `merge` appends them in part order. The
## parts run `meet` on the same values, so the lists, bits and wakes are those of `sweep`. The
## triangles of a pair are those of `Loaded` geometry near the other body: lanes do not have it.
##
## | Part | Words |
## | --- | --- |
## | in | `tag` (1), dt, pair count; a pair: slot a, slot b, then each body: kind, flags, gen, shape (4), p (3), q (4), v (3); then the count of the triangles (bit 31: solid), then each one: index, a, b, c (3 each) |
## | out | pair count; a pair: slot a, slot b, wakes (bit 0: a, bit 1: b), touch (0 or 1), point count, then each point: ra, rb, n, t1, t2 (3 each), vmin, id |
import math.Quat
import math.Vec3
import phys.Phys
import phys.Wire
import Bodies
import Collide
import Mesh

Narrow :: [].{

	## A solver point: bodies `a`, `b` (slots, or solver indices in a part of the solve), the
	## arms, the normal and tangents, the masses, the bias velocity and the impulses. `kind`:
	## `touching`, or a point of a joint (`Joints`). `most`: the largest impulse of a `driven`
	## point. `soft`: the softness of a spring as a share of the inverse mass of the point (0: rigid).
	Contact : {
		a : U32,
		b : U32,
		ra : Vec3.Vec3,
		rb : Vec3.Vec3,
		n : Vec3.Vec3,
		t1 : Vec3.Vec3,
		t2 : Vec3.Vec3,
		mn : F32,
		mt1 : F32,
		mt2 : F32,
		vmin : F32,
		jn : F32,
		jt1 : F32,
		jt2 : F32,
		id : U32,
		kind : U32,
		most : F32,
		soft : F32,
	}

	## The kinds of a point, by what the solver does with n and with the tangents.
	##
	## | Kind | Works on | n | t1, t2 |
	## | --- | --- | --- | --- |
	## | `touching` | the points | pushes only | friction |
	## | `pinned` | the points | both ways | both ways |
	## | `roped` | the points | pushes only | nothing |
	## | `lined` | the turn | both ways | t1 both ways |
	## | `turned` | the turn | pushes only | nothing |
	## | `driven` | the turn | both ways, up to `most` | nothing |
	touching : U32
	touching = 0

	pinned : U32
	pinned = 1

	roped : U32
	roped = 2

	lined : U32
	lined = 3

	turned : U32
	turned = 4

	driven : U32
	driven = 5

	## Two bodies in contact, a below b, for events. `first`, `count`: their solver contacts.
	## `impulse`: the sum of their normal impulses. `at`, `normal`: the strongest of them.
	Touch : { a : U32, ga : U32, b : U32, gb : U32, first : U32, count : U32, impulse : F32, at : Vec3.Vec3, normal : Vec3.Vec3 }

	## The lists that the narrow phase changes.
	Meet : { flags : List(U8), still : List(U32), contacts : List(Narrow.Contact), scratch : List(Collide.Contact), fresh : List(Narrow.Touch) }

	## The body lists that the narrow phase reads.
	Pairing : { p : List(Vec3.Vec3), q : List(Quat.Quat), v : List(Vec3.Vec3), gen : List(U32), kind : List(U32), shape : List(Phys.Shape) }

	## The first word of a part of the narrow phase.
	tag : U32
	tag = 1

	no_contact : Narrow.Contact
	no_contact = { a: 0, b: 0, ra: zero, rb: zero, n: ey, t1: ex, t2: ez, mn: 0.0, mt1: 0.0, mt2: 0.0, vmin: 0.0, jn: 0.0, jt1: 0.0, jt2: 0.0, id: 0, kind: 0, most: 0.0, soft: 0.0 }

	## At most 4 points of a pair (positions in `got`; `none_found` for no point): all of them
	## when there are 4 or fewer; else the deepest, the one furthest from it, the one that makes
	## the largest triangle with those two, and the one furthest out of an edge of that triangle.
	four : List(Collide.Contact) -> (U64, U64, U64, U64)
	four = |got| four_of(got)

	## The contacts of the pairs (sorted keys, with repeats), in place.
	sweep : Bodies.Hot, Bodies.Cold, List(U64), List(Narrow.Contact), List(Collide.Contact), List(Narrow.Touch), Mesh.Table, F32 -> (Bodies.Hot, Bodies.Cold, (List(U64), List(Narrow.Contact), List(Collide.Contact), List(Narrow.Touch)))
	sweep = |hot, cold, pairs, contacts, scratch, fresh, meshes, dt| sweep_all(hot, cold, pairs, contacts, scratch, fresh, meshes, dt)

	## The parts of the pairs that the narrow phase tests (as `sweep` picks them): a part
	## closes at a weight of `chunk` (a pair weighs 1, 8 with a mesh), at most `most` parts
	## (then the weight of a part grows). No pair: no part. The parts depend only on the state.
	## The parts are written into the lists of `pool` (the answers of the last fork), then into
	## those of `spare`, so a step with no more parts than before allocates nothing; the pool
	## lists past the last part go to `spare`.
	parts : List(List(U8)), List(List(U8)), List(U64), Bodies.Hot, Bodies.Cold, Mesh.Table, F32, U64, U64 -> (List(List(U8)), List(List(U8)))
	parts = |pool, spare, pairs, hot, cold, meshes, dt, chunk, most| {
		var $total = 0.U64
		var $last = none_found
		for key in pairs {
			if key != $last {
				$last = key
				if tested(hot, key) {
					$total = $total + weight(cold.shape, key)
				}
			}
		}
		if $total == 0 {
			return Narrow.cut(pool, spare, 0)
		}
		size = chunk.max(($total + most - 1) // most.max(1)).max(1)
		(first, pool1, spare1) = Narrow.take(pool, spare, 0)
		var $out = pool1
		var $spare = spare1
		var $n = 0.U64
		var $part = start_part(first, dt)
		var $count = 0.U32
		var $w = 0.U64
		$last = none_found
		for key in pairs {
			if key != $last {
				$last = key
				if tested(hot, key) {
					$part = put_pair($part, hot, cold, meshes, key)
					$count = $count + 1
					$w = $w + weight(cold.shape, key)
					if $w >= size {
						$out = Narrow.give($out, $n, Wire.patch($part, 8, $count))
						$n = $n + 1
						(next, out2, spare2) = Narrow.take($out, $spare, $n)
						$out = out2
						$spare = spare2
						$part = start_part(next, dt)
						$count = 0
						$w = 0
					}
				}
			}
		}
		# A list that got no pair goes back too, and `cut` moves it to `spare`.
		$out = Narrow.give($out, $n, Wire.patch($part, 8, $count))
		Narrow.cut($out, $spare, if ($count > 0) $n + 1 else $n)
	}

	## The work lists of `run` on a lane: kept from part to part, so a lane that ran parts
	## before allocates less. `run` clears each of them first, so the answer does not depend
	## on the parts that the lane ran before.
	Lane : {
		p : List(Vec3.Vec3),
		q : List(Quat.Quat),
		v : List(Vec3.Vec3),
		gen : List(U32),
		kind : List(U32),
		shape : List(Phys.Shape),
		flags : List(U8),
		still : List(U32),
		slots : List(U32),
		contacts : List(Narrow.Contact),
		scratch : List(Collide.Contact),
		fresh : List(Narrow.Touch),
		tris : List(Mesh.Numbered),
		loaded : List(Mesh.Loaded),
	}

	## A lane with no work lists yet.
	lane : Narrow.Lane
	lane = { p: [], q: [], v: [], gen: [], kind: [], shape: [], flags: [], still: [], slots: [], contacts: [], scratch: [], fresh: [], tris: [], loaded: [] }

	## The points of the pairs of a part: `meet` on a table of the bodies of the part (body 2k
	## and 2k + 1 are the bodies of pair k). A pure function of the bytes and the meshes. The
	## answer is written into the list of the part, after the part is read into the lane.
	run : Narrow.Lane, Mesh.Table, List(U8) -> (Narrow.Lane, List(U8))
	run = |lane0, meshes, part| {
		dt = Wire.f32_at(part, 4)
		count = Wire.word_at(part, 8).to_u64()
		{ p: p0, q: q0, v: v0, gen: gen0, kind: kind0, shape: shape0, flags: flags0, still: still0, slots: slots0, contacts: contacts0, scratch, fresh: fresh0, tris: tris0, loaded: loaded0 } = lane0
		var $p = p0.clear()
		var $q = q0.clear()
		var $v = v0.clear()
		var $gen = gen0.clear()
		var $kind = kind0.clear()
		var $shape = shape0.clear()
		var $flags = flags0.clear()
		var $still = still0.clear()
		var $slots = slots0.clear()
		# The slices of `tris0` in `loaded0` go first, so that `tris0` is written in place.
		var $loaded = loaded0.clear()
		var $tris = tris0.clear()
		var $at = 12.U64
		var $k = 0.U64
		while $k < 2 * count {
			if $k % 2 == 0 {
				$slots = $slots.append(Wire.word_at(part, $at)).append(Wire.word_at(part, $at + 4))
				$at = $at + 8
			}
			at = $at
			$kind = $kind.append(Wire.word_at(part, at))
			$flags = $flags.append(Wire.word_at(part, at + 4).to_u8_wrap())
			$gen = $gen.append(Wire.word_at(part, at + 8))
			# The geometry of pair k is slot k of the table of this part.
			$shape = $shape.append(
				match Wire.shape_at(part, at + 12) {
					Ok(Loaded(_)) => Loaded(Phys.Geometry.make(($k // 2).to_u32_wrap(), 0))
					Ok(s) => s
					Err(_) => Bodies.no_shape
				},
			)
			$p = $p.append(vec_at(part, at + 28))
			$q = $q.append({ x: Wire.f32_at(part, at + 40), y: Wire.f32_at(part, at + 44), z: Wire.f32_at(part, at + 48), w: Wire.f32_at(part, at + 52) })
			$v = $v.append(vec_at(part, at + 56))
			$still = $still.append(0)
			$at = $at + body_bytes
			if $k % 2 == 1 {
				$tris = triangles_at(part, $at, $tris)
				$at = $at + 4 + triangles_in(part, $at) * tri_bytes
			}
			$k = $k + 1
		}
		if !$tris.is_empty() {
			var $from = 0.U64
			$at = 12
			$k = 0
			while $k < count {
				$at = $at + 8 + 2 * body_bytes
				len = triangles_in(part, $at)
				solid = Wire.word_at(part, $at).bitwise_and(solid_bit) != 0
				$loaded = $loaded.append({ gen: 0, gone_at: Mesh.present, geometry: Few({ tris: $tris.sublist({ start: $from, len }), solid }) })
				$from = $from + len
				$at = $at + 4 + len * tri_bytes
				$k = $k + 1
			}
		}
		table = { ..meshes, loaded: $loaded }
		seen = { p: $p, q: $q, v: $v, gen: $gen, kind: $kind, shape: $shape }
		var $m = { flags: $flags, still: $still, contacts: contacts0.clear(), scratch, fresh: fresh0.clear() }
		var $out = Wire.put(part.clear(), count.to_u32_wrap())
		$k = 0
		while $k < count {
			first = $m.contacts.len()
			touches = $m.fresh.len()
			sa = 2 * $k
			sb = 2 * $k + 1
			asleep_a = Bodies.is_on($m.flags.get(sa) ?? 0, Bodies.asleep)
			asleep_b = Bodies.is_on($m.flags.get(sb) ?? 0, Bodies.asleep)
			$m = meet($m, seen, sa, sb, table, dt)
			woke_a = asleep_a and !Bodies.is_on($m.flags.get(sa) ?? 0, Bodies.asleep)
			woke_b = asleep_b and !Bodies.is_on($m.flags.get(sb) ?? 0, Bodies.asleep)
			wakes = (if (woke_a) 1.U32 else 0).bitwise_or(if (woke_b) 2 else 0)
			touch = if ($m.fresh.len() > touches) 1 else 0
			n = $m.contacts.len() - first
			$out = Wire.put(Wire.put(Wire.put(Wire.put(Wire.put($out, $slots.get(sa) ?? 0), $slots.get(sb) ?? 0), wakes), touch), n.to_u32_wrap())
			var $i = first
			while $i < first + n {
				c = $m.contacts.get($i) ?? Narrow.no_contact
				$out = put_vec(put_vec(put_vec(put_vec(put_vec($out, c.ra), c.rb), c.n), c.t1), c.t2)
				$out = Wire.put(Wire.put_f32($out, c.vmin), c.id)
				$i = $i + 1
			}
			$k = $k + 1
		}
		{ p, q, v, gen, kind, shape } = seen
		{ flags, still, contacts, scratch: scratch2, fresh } = $m
		({ p, q, v, gen, kind, shape, flags, still, slots: $slots, contacts, scratch: scratch2, fresh, tris: $tris, loaded: table.loaded.clear() }, $out)
	}

	## List `i` of a pool, cleared, and the pool with an empty list in its place; past the end
	## of the pool, the last list of `spare` (or a new list).
	take : List(List(U8)), List(List(U8)), U64 -> (List(U8), List(List(U8)), List(List(U8)))
	take = |pool, spare, i|
		match pool.replace(i, []) {
			Ok({ list, prev }) => (prev.clear(), list, spare)
			Err(_) =>
				if spare.is_empty() {
					([], pool, spare)
				} else {
					# Out of `spare` first: `clear` keeps the room only of a list that nothing else holds.
					(b, rest) = Narrow.take_whole(spare, spare.len() - 1)
					(b.clear(), pool, rest.drop_last(1))
				}
		}

	## List `i` of a pool as it is, and the pool with an empty list in its place.
	take_whole : List(List(U8)), U64 -> (List(U8), List(List(U8)))
	take_whole = |pool, i|
		match pool.replace(i, []) {
			Ok({ list, prev }) => (prev, list)
			Err(_) => ([], pool)
		}

	## The pool with `b` as list `i` (at the end past it).
	give : List(List(U8)), U64, List(U8) -> List(List(U8))
	give = |pool, i, b| if (i < pool.len()) (pool.set(i, b) ?? []) else pool.append(b)

	## The first `n` lists of a pool (in place: a unique pool shrinks); the others go to `spare`.
	cut : List(List(U8)), List(List(U8)), U64 -> (List(List(U8)), List(List(U8)))
	cut = |pool, spare, n| {
		var $pool = pool
		var $spare = spare
		while $pool.len() > n {
			(b, rest) = Narrow.take_whole($pool, $pool.len() - 1)
			$spare = $spare.append(b)
			$pool = rest.drop_last(1)
		}
		($pool, $spare)
	}

	## Append the points of the answer of a part (`run`), with the wakes and touches, as
	## `sweep` appends them. `gen`: the gens by slot.
	merge : Narrow.Meet, List(U32), List(U8) -> Narrow.Meet
	merge = |m, gen, answer| {
		{ flags, still, contacts, scratch, fresh } = m
		var $flags = flags
		var $still = still
		var $contacts = contacts
		var $fresh = fresh
		count = Wire.word_at(answer, 0).to_u64()
		var $at = 4.U64
		var $k = 0.U64
		while $k < count {
			a = Wire.word_at(answer, $at)
			b = Wire.word_at(answer, $at + 4)
			wakes = Wire.word_at(answer, $at + 8)
			touch = Wire.word_at(answer, $at + 12)
			n = Wire.word_at(answer, $at + 16)
			$at = $at + 20
			if wakes.bitwise_and(1) != 0 {
				$flags = $flags.set(a.to_u64(), Bodies.set_bit($flags.get(a.to_u64()) ?? 0, Bodies.asleep, False)) ?? []
				$still = $still.set(a.to_u64(), 0) ?? []
			}
			if wakes.bitwise_and(2) != 0 {
				$flags = $flags.set(b.to_u64(), Bodies.set_bit($flags.get(b.to_u64()) ?? 0, Bodies.asleep, False)) ?? []
				$still = $still.set(b.to_u64(), 0) ?? []
			}
			first = $contacts.len()
			var $i = 0.U32
			while $i < n {
				$contacts = $contacts.append({
					a,
					b,
					ra: vec_at(answer, $at),
					rb: vec_at(answer, $at + 12),
					n: vec_at(answer, $at + 24),
					t1: vec_at(answer, $at + 36),
					t2: vec_at(answer, $at + 48),
					mn: 0.0,
					mt1: 0.0,
					mt2: 0.0,
					vmin: Wire.f32_at(answer, $at + 60),
					jn: 0.0,
					jt1: 0.0,
					jt2: 0.0,
					id: Wire.word_at(answer, $at + 64),
					kind: Narrow.touching,
					most: 0.0,
					soft: 0.0,
				})
				$at = $at + point_bytes
				$i = $i + 1
			}
			if touch != 0 {
				$fresh = $fresh.append({ a, ga: gen.get(a.to_u64()) ?? 0, b, gb: gen.get(b.to_u64()) ?? 0, first: first.to_u32_wrap(), count: n, impulse: 0.0, at: zero, normal: zero })
			}
			$k = $k + 1
		}
		{ flags: $flags, still: $still, contacts: $contacts, scratch, fresh: $fresh }
	}
}

V : Vec3.Vec3

ex : V
ex = { x: 1.0, y: 0.0, z: 0.0 }

ey : V
ey = { x: 0.0, y: 1.0, z: 0.0 }

ez : V
ez = { x: 0.0, y: 0.0, z: 1.0 }

zero : V
zero = Vec3.zero

kind_dynamic : U32
kind_dynamic = Bodies.kind_dynamic

none_found : U64
none_found = 0xFFFFFFFFFFFFFFFF

## The share of a penetration that one step removes, and the depth that it leaves.
push_back : F32
push_back = 0.2

slop : F32
slop = 0.005

## The most speculative gap of a contact, in m.
ahead : F32
ahead = 0.1

## Bytes of a body, a triangle and a point in a part.
body_bytes : U64
body_bytes = 68

tri_bytes : U64
tri_bytes = 40

point_bytes : U64
point_bytes = 68

overlaps : V, V, V, V -> Bool
overlaps = |lo_a, hi_a, lo_b, hi_b| lo_a.x <= hi_b.x and hi_a.x >= lo_b.x and lo_a.y <= hi_b.y and hi_a.y >= lo_b.y and lo_a.z <= hi_b.z and hi_a.z >= lo_b.z

## The test of `sweep` for a pair: one body is `act`, the bounds overlap, the layers and masks agree.
tested : Bodies.Hot, U64 -> Bool
tested = |hot, key| {
	a = key.shr_zf_wrap(32)
	b = key.bitwise_and(0xFFFFFFFF)
	act_a = Bodies.is_on(hot.flags.get(a) ?? 0, Bodies.act)
	act_b = Bodies.is_on(hot.flags.get(b) ?? 0, Bodies.act)
	la = hot.layer.get(a) ?? 0
	lb = hot.layer.get(b) ?? 0
	(act_a or act_b) and overlaps(hot.lo.get(a) ?? zero, hot.hi.get(a) ?? zero, hot.lo.get(b) ?? zero, hot.hi.get(b) ?? zero) and (hot.mask.get(a) ?? 0).bitwise_and(lb) != 0 and (hot.mask.get(b) ?? 0).bitwise_and(la) != 0
}

## A pair weighs 8 with a mesh (its triangles), else 1.
weight : List(Phys.Shape), U64 -> U64
weight = |shapes, key| {
	is_mesh = |i| Bodies.is_mesh(shapes.get(i) ?? Bodies.no_shape)
	if (is_mesh(key.shr_zf_wrap(32)) or is_mesh(key.bitwise_and(0xFFFFFFFF))) 8 else 1
}

start_part : List(U8), F32 -> List(U8)
start_part = |b, dt| Wire.put(Wire.put_f32(Wire.put(b, Narrow.tag), dt), 0)

put_pair : List(U8), Bodies.Hot, Bodies.Cold, Mesh.Table, U64 -> List(U8)
put_pair = |part, hot, cold, meshes, key| {
	a = key.shr_zf_wrap(32)
	b = key.bitwise_and(0xFFFFFFFF)
	bodies = put_body(put_body(Wire.put(Wire.put(part, a.to_u32_wrap()), b.to_u32_wrap()), hot, cold, a), hot, cold, b)
	shape = |i| cold.shape.get(i) ?? Bodies.no_shape
	match (shape(a), shape(b)) {
		(Loaded(_), _) => put_triangles(bodies, hot, cold, meshes, a, b)
		(_, Loaded(_)) => put_triangles(bodies, hot, cold, meshes, b, a)
		_ => Wire.put(bodies, 0)
	}
}

## The triangles of the geometry of body g that body i can touch in this step.
put_triangles : List(U8), Bodies.Hot, Bodies.Cold, Mesh.Table, U64, U64 -> List(U8)
put_triangles = |part, hot, cold, meshes, g, i| {
	shape = |k| cold.shape.get(k) ?? Bodies.no_shape
	p = |k| hot.p.get(k) ?? zero
	q = |k| hot.q.get(k) ?? Quat.identity
	solid = if (Mesh.is_solid(Mesh.get(meshes, shape(g)))) solid_bit else 0
	at = part.len()
	(out, count) = Collide.nearby(
		(Wire.put(part, 0), 0.U32),
		meshes,
		Collide.margin + ahead,
		shape(g),
		p(g),
		q(g),
		shape(i),
		p(i),
		q(i),
		|(bytes, n), x| (put_vec(put_vec(put_vec(Wire.put(bytes, x.index), x.tri.a), x.tri.b), x.tri.c), n + 1),
	)
	Wire.patch(out, at, count.bitwise_or(solid))
}

solid_bit : U32
solid_bit = 0x80000000

## The count of the triangles of a pair at byte `at`.
triangles_in : List(U8), U64 -> U64
triangles_in = |part, at| Wire.word_at(part, at).bitwise_and(0x7FFFFFFF).to_u64()

## `tris` and the triangles of a pair at byte `at`.
triangles_at : List(U8), U64, List(Mesh.Numbered) -> List(Mesh.Numbered)
triangles_at = |part, at, tris| {
	count = triangles_in(part, at)
	var $tris = tris
	var $k = 0.U64
	while $k < count {
		t = at + 4 + $k * tri_bytes
		$tris = $tris.append({ index: Wire.word_at(part, t), tri: Mesh.tri(vec_at(part, t + 4), vec_at(part, t + 16), vec_at(part, t + 28)) })
		$k = $k + 1
	}
	$tris
}

put_body : List(U8), Bodies.Hot, Bodies.Cold, U64 -> List(U8)
put_body = |part, hot, cold, i| {
	q = hot.q.get(i) ?? Quat.identity
	b1 = Wire.put(Wire.put(Wire.put(part, cold.kind.get(i) ?? 0), (hot.flags.get(i) ?? 0).to_u32()), cold.gen.get(i) ?? 0)
	b2 = put_vec(Wire.put_shape(b1, cold.shape.get(i) ?? Bodies.no_shape), hot.p.get(i) ?? zero)
	put_vec(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(b2, q.x), q.y), q.z), q.w), hot.v.get(i) ?? zero)
}

put_vec : List(U8), V -> List(U8)
put_vec = |b, v| Wire.put_f32(Wire.put_f32(Wire.put_f32(b, v.x), v.y), v.z)

vec_at : List(U8), U64 -> V
vec_at = |b, at| { x: Wire.f32_at(b, at), y: Wire.f32_at(b, at + 4), z: Wire.f32_at(b, at + 8) }

## The contacts of the pairs of the broad phase, in key order: the pairs where one body is
## `act`, whose bounds overlap and whose layers and masks agree.
## The lists come as arguments and go back in a tuple, not in records: with records,
## nightly-2026-12-16 lost the room of `contacts` in each step in some layouts of the world
## (the copy check, perf-010 W12 S4).
sweep_all : Bodies.Hot, Bodies.Cold, List(U64), List(Narrow.Contact), List(Collide.Contact), List(Narrow.Touch), Mesh.Table, F32 -> (Bodies.Hot, Bodies.Cold, (List(U64), List(Narrow.Contact), List(Collide.Contact), List(Narrow.Touch)))
sweep_all = |hot, cold, pairs, contacts, scratch, fresh, meshes, dt| {
	{ p, q, v, w, lo, hi, flags: flags0, layer, mask } = hot
	{ gen, kind, shape, material, inv_m, inv_i, still: still0, air, fall, walk } = cold
	seen = { p, q, v, gen, kind, shape }
	var $m = { flags: flags0, still: still0, contacts, scratch, fresh }
	var $last = none_found
	for key in pairs {
		if key != $last {
			$last = key
			a = key.shr_zf_wrap(32)
			b = key.bitwise_and(0xFFFFFFFF)
			act_a = Bodies.is_on($m.flags.get(a) ?? 0, Bodies.act)
			act_b = Bodies.is_on($m.flags.get(b) ?? 0, Bodies.act)
			la = layer.get(a) ?? 0
			lb = layer.get(b) ?? 0
			if (act_a or act_b) and overlaps(lo.get(a) ?? zero, hi.get(a) ?? zero, lo.get(b) ?? zero, hi.get(b) ?? zero) and (mask.get(a) ?? 0).bitwise_and(lb) != 0 and (mask.get(b) ?? 0).bitwise_and(la) != 0 {
				$m = meet($m, seen, a, b, meshes, dt)
			}
		}
	}
	{ flags, still, contacts: contacts2, scratch: scratch2, fresh: fresh2 } = $m
	({ p, q, v, w, lo, hi, flags, layer, mask }, { gen, kind, shape, material, inv_m, inv_i, still, air, fall, walk }, (pairs, contacts2, scratch2, fresh2))
}



## The contacts of bodies a and b (slot a below slot b). A sleeping body in contact wakes.
## Solver contacts only when one of them is dynamic; a touch for events when one reports.
meet : Narrow.Meet, Narrow.Pairing, U64, U64, Mesh.Table, F32 -> Narrow.Meet
meet = |m, seen, sa, sb, meshes, dt| {
	{ flags, still, contacts, scratch, fresh } = m
	fa = flags.get(sa) ?? 0
	fb = flags.get(sb) ?? 0
	dyn_a = (seen.kind.get(sa) ?? 0) == kind_dynamic
	dyn_b = (seen.kind.get(sb) ?? 0) == kind_dynamic
	rep_a = Bodies.is_on(fa, Bodies.report)
	rep_b = Bodies.is_on(fb, Bodies.report)
	if !dyn_a and !dyn_b and !rep_a and !rep_b {
		return { flags, still, contacts, scratch, fresh }
	}
	pa = seen.p.get(sa) ?? zero
	pb = seen.p.get(sb) ?? zero
	# A speculative gap: the bodies may close in by their relative motion in this step, up
	# to `ahead` (a faster body needs `bullet`).
	gap = Collide.margin + (Vec3.length(Vec3.sub(seen.v.get(sb) ?? zero, seen.v.get(sa) ?? zero)) * dt).min(ahead)
	got = Collide.pair(scratch.clear(), meshes, gap, seen.shape.get(sa) ?? Bodies.no_shape, pa, seen.q.get(sa) ?? Quat.identity, seen.shape.get(sb) ?? Bodies.no_shape, pb, seen.q.get(sb) ?? Quat.identity)
	if got.is_empty() {
		return { flags, still, contacts, scratch: got, fresh }
	}
	touching = got.any(|c| c.depth > -Collide.margin)
	wake_a = touching and dyn_a and Bodies.is_on(fa, Bodies.asleep)
	wake_b = touching and dyn_b and Bodies.is_on(fb, Bodies.asleep)
	flags1 = if (wake_a) flags.set(sa, Bodies.set_bit(fa, Bodies.asleep, False)) ?? [] else flags
	still1 = if (wake_a) still.set(sa, 0) ?? [] else still
	flags2 = if (wake_b) flags1.set(sb, Bodies.set_bit(fb, Bodies.asleep, False)) ?? [] else flags1
	still2 = if (wake_b) still1.set(sb, 0) ?? [] else still1
	first = contacts.len()
	var $contacts = contacts
	if dyn_a or dyn_b {
		(k0, k1, k2, k3) = four_of(got)
		var $at = 0.U64
		for c in got {
			chosen = $at == k0 or $at == k1 or $at == k2 or $at == k3
			$at = $at + 1
			if chosen {
				n = c.normal
				t1 = Vec3.normalize(if (n.x.abs() < 0.57735) Vec3.cross(n, ex) else Vec3.cross(n, ey))
				vmin = if (c.depth < 0.0) c.depth / dt else push_back * (c.depth - slop).max(0.0) / dt
				$contacts = $contacts.append({
					a: sa.to_u32_wrap(),
					b: sb.to_u32_wrap(),
					ra: Vec3.sub(c.point, pa),
					rb: Vec3.sub(c.point, pb),
					n,
					t1,
					t2: Vec3.cross(n, t1),
					mn: 0.0,
					mt1: 0.0,
					mt2: 0.0,
					vmin,
					jn: 0.0,
					jt1: 0.0,
					jt2: 0.0,
					id: c.id,
					kind: Narrow.touching,
					most: 0.0,
					soft: 0.0,
				})
			}
		}
	}
	fresh2 =
		if touching and (rep_a or rep_b) {
			fresh.append({ a: sa.to_u32_wrap(), ga: seen.gen.get(sa) ?? 0, b: sb.to_u32_wrap(), gb: seen.gen.get(sb) ?? 0, first: first.to_u32_wrap(), count: ($contacts.len() - first).to_u32_wrap(), impulse: 0.0, at: zero, normal: zero })
		} else {
			fresh
		}
	{ flags: flags2, still: still2, contacts: $contacts, scratch: got, fresh: fresh2 }
}

## At most 4 points of a pair (positions in `got`; `none_found` for no point): all of them when
## there are 4 or fewer; else the deepest, the one furthest from it, the one that makes the
## largest triangle with those two, and the one furthest out of an edge of that triangle.
four_of : List(Collide.Contact) -> (U64, U64, U64, U64)
four_of = |got| {
	n = got.len()
	if n <= 4 {
		return (0, 1, 2, 3)
	}
	no = { point: zero, normal: ey, depth: 0.0, id: 0 }
	var $i0 = 0.U64
	var $best = -F32.infinity
	var $k = 0.U64
	for c in got {
		if c.depth > $best {
			$best = c.depth
			$i0 = $k
		}
		$k = $k + 1
	}
	p0 = (got.get($i0) ?? no).point
	var $i1 = none_found
	$best = -1.0
	$k = 0
	for c in got {
		d = Vec3.sub(c.point, p0)
		far = Vec3.dot(d, d)
		if $k != $i0 and far > $best {
			$best = far
			$i1 = $k
		}
		$k = $k + 1
	}
	p1 = (got.get($i1) ?? no).point
	normal = (got.get($i0) ?? no).normal
	var $i2 = none_found
	$best = -1.0
	$k = 0
	for c in got {
		area = Vec3.dot(Vec3.cross(Vec3.sub(p1, p0), Vec3.sub(c.point, p0)), normal).abs()
		if $k != $i0 and $k != $i1 and area > $best {
			$best = area
			$i2 = $k
		}
		$k = $k + 1
	}
	p2 = (got.get($i2) ?? no).point
	turn = if (Vec3.dot(Vec3.cross(Vec3.sub(p1, p0), Vec3.sub(p2, p0)), normal) < 0.0) -1.0 else 1.0
	out_of = |a, b, x| -turn * Vec3.dot(Vec3.cross(Vec3.sub(b, a), Vec3.sub(x, a)), normal)
	var $i3 = none_found
	$best = -F32.infinity
	$k = 0
	for c in got {
		x = c.point
		o = out_of(p0, p1, x).max(out_of(p1, p2, x)).max(out_of(p2, p0, x))
		if $k != $i0 and $k != $i1 and $k != $i2 and o > $best {
			$best = o
			$i3 = $k
		}
		$k = $k + 1
	}
	($i0, $i1, $i2, $i3)
}
