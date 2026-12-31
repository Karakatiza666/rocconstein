import Net

## The time from each corner of a `Net` to one goal, and the direction in which the way begins, by
## fast marching over the triangles.
##
## Between two corners the time is linear, and a way leaves a triangle through one of `parts`
## places on each side, so the time at a corner grows with the times it comes from, also after
## rounding. It is later than the times at both ends of the side that it uses. So the times are
## the only solution for a net: the order of the work does not change a bit, and a field that is
## mended equals a new one.
Field :: {
	time : List(F32),
	# The ends of the side through which the way of each corner leaves, twice the same when it goes to
	# that end.
	from : List(I32),
	# What units read, 4 words for each corner: the vector to the place through which its way leaves, in
	# metres, the time to the goal, and the time to that place. They change only when the work is complete.
	shown : List(F32),
	heap : List(U64),
	moved : List(I32),
	pops : U64,
}.{
	new : Field
	new = { time: [], from: [], shown: [], heap: [], moved: [], pops: 0 }

	time : Field -> List(F32)
	time = |f| f.time

	shown : Field -> List(F32)
	shown = |f| f.shown

	pops : Field -> U64
	pops = |f| f.pops

	## Show nothing, for a field that gets another goal.
	hidden : Field -> Field
	hidden = |{ time, from, shown, heap, moved, pops }| {
		var $shown = shown
		var $i = 2.U64
		while $i < $shown.len() {
			$shown = $shown.set($i, never) ?? []
			$i = $i + 4
		}
		{ time, from, shown: $shown, heap, moved, pops }
	}

	## Forget all times and begin at the goal: corners with the time from each to the goal.
	start : Field, Net, List({ corner : I32, time : F32 }) -> Field
	start = |{ time, from, shown, heap, moved, pops: _ }, net, seeds| {
		count = net.first().len()
		var $time = time
		var $from = from
		var $shown = shown
		var $i = 0.U64
		while $i < $time.len() {
			$time = $time.set($i, never) ?? []
			$i = $i + 1
		}
		while $time.len() < count {
			$time = $time.append(never)
			$from = $from.append(-1).append(-1)
			$shown = $shown.append(0).append(0).append(never).append(0)
		}
		seeded({ time: $time, from: $from, heap: heap.clear(), moved: moved.clear() }, seeds) |> with($shown)
	}

	## Forget what a change of the net made wrong. `touched`: the corners that came and went.
	mend : Field, Net, List(I32), List(I32), List({ corner : I32, time : F32 }) -> Field
	mend = |{ time, from, shown, heap, moved, pops: _ }, net, tri_words, touched, seeds| {
		words = net.words()
		first = net.first()
		var $time = time
		var $from = from
		var $shown = shown
		while $time.len() < first.len() {
			$time = $time.append(never)
			$from = $from.append(-1).append(-1)
			$shown = $shown.append(0).append(0).append(never).append(0)
		}
		# What an earlier change moved still has to be shown.
		var $gone = []
		for v in touched {
			$time = $time.set(v.to_u64_wrap(), never) ?? []
			$shown = write4($shown, v, nowhere, never)
			$gone = $gone.append(v)
		}
		# A corner whose way leaves beside a lost one is lost too. The corners that stay around the lost ones
		# are where the work begins.
		var $heap = heap
		var $i = 0.U64
		while $i < $gone.len() {
			v = $gone.get($i) ?? 0
			begin = at(first, v)
			var $at = begin
			while $at >= 0 {
				(t, k) = ($at // 4, $at.bitwise_and(3))
				for j in [1.I32, 2] {
					u = at(words, t * 4 + (k + j) % 3)
					i = u.to_u64_wrap()
					if ($time.get(i) ?? never) < never and (lost($time, at($from, u * 2)) or lost($time, at($from, u * 2 + 1))) {
						$time = $time.set(i, never) ?? []
						$gone = $gone.append(u)
					}
				}
				next = Net.left_of(words, tri_words, $at)
				$at = if (next == begin) -1 else next
			}
			$i = $i + 1
		}
		for v in $gone {
			begin = at(first, v)
			var $at = begin
			while $at >= 0 {
				(t, k) = ($at // 4, $at.bitwise_and(3))
				for j in [1.I32, 2] {
					u = at(words, t * 4 + (k + j) % 3)
					d = $time.get(u.to_u64_wrap()) ?? never
					if d < never {
						$heap = push($heap, key(d, u))
					}
				}
				next = Net.left_of(words, tri_words, $at)
				$at = if (next == begin) -1 else next
			}
		}
		seeded({ time: $time, from: $from, heap: $heap, moved: moved.concat($gone) }, seeds) |> with($shown)
	}

	## At most `limit` corners of the work.
	work : Field, Net, List(I32), U64 -> Field
	work = |{ time, from, shown, heap, moved, pops }, net, tri_words, limit| {
		words = net.words()
		first = net.first()
		xz = net.xz()
		var $s = { time, from, heap, moved }
		var $pops = 0.U64
		while $s.heap.len() > 0 and $pops < limit {
			{ time: time1, from: from1, heap: heap1, moved: moved1 } = $s
			top = heap1.get(0) ?? 0
			a = top.to_i32_wrap()
			$s = { time: time1, from: from1, heap: pop(heap1), moved: moved1 }
			ta = $s.time.get(a.to_u64_wrap()) ?? never
			if top.shr_zf_wrap(32).to_u32_wrap() == ta.to_bits() {
				$pops = $pops + 1
				ax = xz.get(a.to_u64_wrap() * 2) ?? 0
				az = xz.get(a.to_u64_wrap() * 2 + 1) ?? 0
				begin = at(first, a)
				var $at = begin
				while $at >= 0 {
					(t, k) = ($at // 4, $at.bitwise_and(3))
					c = at(words, t * 4 + 3).bitwise_and(0xFFFF).to_f64() / 256
					p = at(words, t * 4 + (k + 1) % 3)
					q = at(words, t * 4 + (k + 2) % 3)
					(m, n) = ((k + 1) % 3, (k + 2) % 3)
					split = Net.split(words, t)
					if !Net.barred(words, t, n) {
						$s = relax($s, xz, p, a, q, ax, az, ta, c, !split and !Net.shut(words, t, m))
					}
					if !Net.barred(words, t, m) {
						$s = relax($s, xz, q, a, p, ax, az, ta, c, !split and !Net.shut(words, t, n))
					}
					next = Net.left_of(words, tri_words, $at)
					$at = if (next == begin) -1 else next
				}
			}
		}
		{ time: $s.time, from: $s.from, shown, heap: $s.heap, moved: $s.moved, pops: pops + $pops }
	}

	## Whether the times of these corners are final, or no work is left.
	settled : Field, List(I32) -> Bool
	settled = |f, corners| match f.heap.first() {
		Ok(top) => corners.all(|v| (f.time.get(v.to_u64_wrap()) ?? never).to_bits() <= top.shr_zf_wrap(32).to_u32_wrap())
		Err(_) => True
	}

	## The directions of all corners whose time is new.
	aimed : Field, Net, List(I32), { x : F64, z : F64 } -> Field
	aimed = |{ time, from, shown, heap, moved, pops }, net, tri_words, goal| {
		words = net.words()
		first = net.first()
		xz = net.xz()
		var $shown = shown
		# A whole field writes most corners more than once, so then each corner has one turn.
		whole = moved.len() > first.len() // 2
		var $i = 0.U64
		end = if (whole) first.len() else moved.len()
		while $i < end {
			v = if (whole) $i.to_i32_wrap() else moved.get($i) ?? 0
			$i = $i + 1
			begin = at(first, v)
			if begin >= 0 and (time.get(v.to_u64_wrap()) ?? never) < never {
				own = time.get(v.to_u64_wrap()) ?? never
				$shown = write4($shown, v, aim(time, from, words, tri_words, xz, goal, begin, v), own)
			} else {
				$shown = write4($shown, v, nowhere, never)
			}
		}
		{ time, from, shown: $shown, heap, moved: moved.clear(), pops }
	}

	never : F32
	never = 1.0e30
}

never : F32
never = 1.0e30

parts : I64
parts = 16

at : List(I32), I32 -> I32
at = |l, i| l.get(i.to_u64_wrap()) ?? -1

key : F32, I32 -> U64
key = |d, v| d.to_bits().to_u64().shl_wrap(32).bitwise_or(v.to_u64_wrap())

# The way from a corner to the next place: the vector in metres and its time.
Leg : { x : F32, z : F32, time : F32 }

nowhere : Leg
nowhere = { x: 0, z: 0, time: 0 }

write4 : List(F32), I32, Leg, F32 -> List(F32)
write4 = |l, v, leg, t| {
	i = v.to_u64_wrap() * 4
	(((l.set(i, leg.x) ?? []).set(i + 1, leg.z) ?? []).set(i + 2, t) ?? []).set(i + 3, leg.time) ?? []
}

# Whether an end of a way is a corner without a time. A corner can get another number while its neighbours
# stay, so this looks at the time and not at the number.
lost : List(F32), I32 -> Bool
lost = |time, v| v >= 0 and (time.get(v.to_u64_wrap()) ?? never) == never

Work : { time : List(F32), from : List(I32), heap : List(U64), moved : List(I32) }

with : Work, List(F32) -> Field
with = |{ time, from, heap, moved }, shown| { time, from, shown, heap, moved, pops: 0 }

write : Work, I32, F32, I32, I32 -> Work
write = |{ time, from, heap, moved }, v, d, a, b| {
	i = v.to_u64_wrap()
	{
		time: time.set(i, d) ?? [],
		from: (from.set(i * 2, a) ?? []).set(i * 2 + 1, b) ?? [],
		heap: push(heap, key(d, v)),
		moved: moved.append(v),
	}
}

seeded : Work, List({ corner : I32, time : F32 }) -> Work
seeded = |s, seeds| seeds.fold(s, |w, seed| if (seed.time < w.time.get(seed.corner.to_u64_wrap()) ?? 0) write(w, seed.corner, seed.time, -1, -1) else w)

# The time of v by the side from a to b, of which a has just got its time. No way leaves between the ends of a
# side that is not `open`.
relax : Work, List(F64), I32, I32, I32, F64, F64, F32, F64, Bool -> Work
relax = |s, xz, v, a, b, ax, az, ta, c, open| {
	old = s.time.get(v.to_u64_wrap()) ?? 0
	if old <= ta {
		s
	} else {
		vx = xz.get(v.to_u64_wrap() * 2) ?? 0
		vz = xz.get(v.to_u64_wrap() * 2 + 1) ?? 0
		tb = s.time.get(b.to_u64_wrap()) ?? never
		straight = (ta.to_f64() + c * ((ax - vx) * (ax - vx) + (az - vz) * (az - vz)).sqrt()).to_f32_wrap()
		s1 = if (straight < old) write(s, v, straight, a, a) else if (straight == old) tied(s, xz, v, a, a) else s
		if open and tb < never {
			bx = xz.get(b.to_u64_wrap() * 2) ?? 0
			bz = xz.get(b.to_u64_wrap() * 2 + 1) ?? 0
			between = if ta <= tb {
				inner(ax - vx, az - vz, ta.to_f64(), bx - vx, bz - vz, tb.to_f64(), c)
			} else {
				inner(bx - vx, bz - vz, tb.to_f64(), ax - vx, az - vz, ta.to_f64(), c)
			}
			now = s1.time.get(v.to_u64_wrap()) ?? 0
			if (between < now) write(s1, v, between, a, b) else if (between == now and between < never) tied(s1, xz, v, a, b) else s1
		} else {
			s1
		}
	}
}

# Of two ways with one time the one whose ends come first by place, so that the order of the work does
# not matter for the direction.
tied : Work, List(F64), I32, I32, I32 -> Work
tied = |s, xz, v, a, b| {
	{ time, from, heap, moved } = s
	i = v.to_u64_wrap() * 2
	(a2, b2) = (from.get(i) ?? -1, from.get(i + 1) ?? -1)
	same = (a == a2 and b == b2) or (a == b2 and b == a2)
	if same and a != b {
		# The time of an end changed too little for the time of v, but the direction can change.
		{ time, from, heap, moved: moved.append(v) }
	} else if a2 < 0 or same or !first_of(xz, a, b, a2, b2) {
		{ time, from, heap, moved }
	} else {
		{ time, from: (from.set(i, a) ?? []).set(i + 1, b) ?? [], heap, moved: moved.append(v) }
	}
}

# Whether the pair a b comes before the pair c d, each with its first place first.
first_of : List(F64), I32, I32, I32, I32 -> Bool
first_of = |xz, a, b, c, d| {
	place = |v| (xz.get(v.to_u64_wrap() * 2) ?? 0) * 1048576 + (xz.get(v.to_u64_wrap() * 2 + 1) ?? 0)
	(pa, pb, pc, pd) = (place(a), place(b), place(c), place(d))
	(low1, high1, low2, high2) = (pa.min(pb), pa.max(pb), pc.min(pd), pc.max(pd))
	low1 < low2 or (low1 == low2 and high1 < high2)
}

# The least time from 0 through a place between a and b, ends excluded. a has the lesser time. It is
# above the times of both.
inner : F64, F64, F64, F64, F64, F64, F64 -> F32
inner = |ax, az, ta, bx, bz, tb, c| {
	(dx, dz) = ((bx - ax) / 16, (bz - az) / 16)
	step = (tb - ta) / 16
	time = |k| {
		x = ax + k * dx
		z = az + k * dz
		ta + k * step + c * (x * x + z * z).sqrt()
	}
	first = time(1)
	if first > c * (ax * ax + az * az).sqrt() + ta {
		# The time only grows from a on.
		never
	} else {
		# The place with the least time on the whole line, from the angle of the way to the side. The least
		# of the 15 places is near it.
		l = (dx * dx + dz * dz).sqrt()
		m = 0 - (ax * dx + az * dz) / l
		h = ((ax * dz - az * dx) / l).abs()
		g = step / l
		r = c * c - g * g
		guess = if (r > 0) (((m - h * g / r.sqrt()) / l).round_to_i64_try() ?? 15).max(1).min(15) else 15
		var $best = time(guess.to_f64())
		# The times are convex up to rounding, so the search ends at one that is clearly larger.
		var $k = guess - 1
		while $k >= 1 {
			t = time($k.to_f64())
			$k = if (t > $best * 1.000000001) 0 else $k - 1
			$best = $best.min(t)
		}
		$k = guess + 1
		while $k <= 15 {
			t = time($k.to_f64())
			$k = if (t > $best * 1.000000001) 99 else $k + 1
			$best = $best.min(t)
		}
		after(tb, $best)
	}
}

# The time as F32, above `tb`, which is an F32.
after : F64, F64 -> F32
after = |tb, t| {
	short = t.to_f32_wrap()
	end = tb.to_f32_wrap()
	if (short > end) short else F32.from_bits(end.to_bits() + 1)
}

# The leg from corner v, whose triangles begin at `begin`, to the place through which its way leaves.
aim : List(F32), List(I32), List(I32), List(I32), List(F64), { x : F64, z : F64 }, I32, I32 -> Leg
aim = |time, from, words, tri_words, xz, goal, begin, v| {
	place = |u| { x: xz.get(u.to_u64_wrap() * 2) ?? 0, z: xz.get(u.to_u64_wrap() * 2 + 1) ?? 0 }
	here = place(v)
	(a, b) = (at(from, v * 2), at(from, v * 2 + 1))
	if a < 0 {
		{ x: (goal.x - here.x).to_f32_wrap(), z: (goal.z - here.z).to_f32_wrap(), time: time.get(v.to_u64_wrap()) ?? 0 }
	} else {
		pa = place(a)
		(ax, az) = (pa.x - here.x, pa.z - here.z)
		# The triangles with a and b as corners: one, or up to two when the way goes along a side.
		var $one = { cost: 0.I32, other: a }
		var $two = $one
		var $at = begin
		while $at >= 0 {
			(t, k) = ($at // 4, $at.bitwise_and(3))
			(p, q) = (at(words, t * 4 + (k + 1) % 3), at(words, t * 4 + (k + 2) % 3))
			if (a == p or a == q) and (b == p or b == q) {
				$two = $one
				$one = { cost: at(words, t * 4 + 3).bitwise_and(0xFFFF), other: if (p == a) q else p }
			}
			next = Net.left_of(words, tri_words, $at)
			$at = if (next == begin) -1 else next
		}
		if a == b {
			(one, two) = if ($two.cost == 0) ($one, $one) else if ($one.cost < $two.cost) ($one, $two) else ($two, $one)
			c1 = one.cost.to_f64() / 256
			if one.cost == two.cost {
				leg(ax, az, c1)
			} else {
				# Along the edge of cheaper ground: a little to the inside, so that who walks at the edge of a
				# road walks on the road.
				o = place(one.other)
				(ex, ez) = (o.x - here.x, o.z - here.z)
				q = (ex * ax + ez * az) / (ax * ax + az * az)
				(nx, nz) = (ex - q * ax, ez - q * az)
				tilt = 0.1 * ((ax * ax + az * az) / (nx * nx + nz * nz)).sqrt()
				# At most half way to the other side of that triangle.
				l = if (q > 0) tilt.min(0.5 / q) else tilt
				leg(ax + nx * l, az + nz * l, c1)
			}
		} else {
			c = $one.cost.to_f64() / 256
			pb = place(b)
			(ta, tb) = ((time.get(a.to_u64_wrap()) ?? 0).to_f64(), (time.get(b.to_u64_wrap()) ?? 0).to_f64())
			(bx, bz) = (pb.x - here.x, pb.z - here.z)
			# From the end that comes first by place, so that the answer has the same bits for a b and b a.
			if (first_of(xz, a, a, b, b)) through(ax, az, ta, bx, bz, tb, c) else through(bx, bz, tb, ax, az, ta, c)
		}
	}
}

leg : F64, F64, F64 -> Leg
leg = |x, z, c| { x: x.to_f32_wrap(), z: z.to_f32_wrap(), time: (c * (x * x + z * z).sqrt()).to_f32_wrap() }

# The leg from 0 to the best place between a and b, not rounded to one of the parts.
through : F64, F64, F64, F64, F64, F64, F64 -> Leg
through = |ax, az, ta, bx, bz, tb, c| {
	(dx, dz) = (bx - ax, bz - az)
	l = (dx * dx + dz * dz).sqrt()
	m = 0 - (ax * dx + az * dz) / l
	h = ((ax * dz - az * dx) / l).abs()
	g = (tb - ta) / l
	r = c * c - g * g
	x = if (r > 0) (m - h * g / r.sqrt()).max(0).min(l) else if (g > 0) 0 else l
	leg(ax + dx * x / l, az + dz * x / l, c)
}

push : List(U64), U64 -> List(U64)
push = |h, v| {
	var $h = h.append(v)
	var $i = $h.len() - 1
	while $i > 0 and ($h.get(($i - 1) // 2) ?? 0) > v {
		up = $h.get(($i - 1) // 2) ?? 0
		$h = $h.set($i, up) ?? []
		$i = ($i - 1) // 2
	}
	$h.set($i, v) ?? []
}

pop : List(U64) -> List(U64)
pop = |h| {
	n = h.len() - 1
	v = h.get(n) ?? 0
	var $h = h.drop_last(1)
	var $i = 0.U64
	var $go = n > 0
	while $go {
		l = $i * 2 + 1
		r = l + 1
		c = if (r < n and ($h.get(r) ?? 0) < ($h.get(l) ?? 0)) r else l
		if c < n and ($h.get(c) ?? 0) < v {
			down = $h.get(c) ?? 0
			$h = $h.set($i, down) ?? []
			$i = c
		} else {
			$go = False
		}
	}
	if (n > 0) $h.set($i, v) ?? [] else $h
}
