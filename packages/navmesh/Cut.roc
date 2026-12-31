import Exact
import Mesh
import Near
import Sides
import Tris

## The triangles of a mesh with houses cut into them. The triangles depend only on the mesh and
## the set of houses, in whatever order they came: each side of a house or of the mesh runs
## through the points that `Sides` gives for the whole set, and `Tris` has one triangulation for
## these.
Cut :: {
	width : I64,
	base : Tris,
	base_kinds : List(I32),
	sides : List(Sides.Side),
	near_sides : Near,
	near_points : Near,
	tris : Tris,
	# How many ends and crossings lie at each point. Points of the mesh count one more, so they stay.
	uses : List(I32),
	# The triangle of the mesh below the middle of each triangle.
	under : List(I32),
	# The house around the middle of each triangle, -1 for none.
	house_at : List(I32),
	# The points between the ends of each side of the mesh.
	routes : List(List(Stop)),
	houses : List(House),
	free : List(U64),
	fresh : List(I32),
	round : I32,
	# How far from a house the ground is looked at again, in 1/16 m.
	reach : I64,
}.{

	## `reach` in metres: how far around a house a wall can matter, the largest width of a unit.
	new : Mesh(k), F32 -> Cut
	new = |mesh, reach| {
		tris = mesh.tris()
		count = tris.len().to_u64_wrap()
		{
			width: mesh.side_units(),
			base: tris,
			base_kinds: mesh.kind_under(),
			sides: mesh.sides(),
			near_sides: mesh.near_sides(),
			near_points: mesh.near_points(),
			tris,
			uses: List.repeat(1.I32, tris.all_points().len()),
			under: List.repeat(0.I32, count).map_with_index(|_, i| i.to_i32_wrap()),
			house_at: List.repeat(-1.I32, count),
			routes: List.repeat([], mesh.sides().len()),
			houses: [],
			free: [],
			fresh: [],
			round: 0,
			reach: (reach * 16).ceiling_to_i64_try() ?? 0,
		}
	}

	tris : Cut -> Tris
	tris = |c| c.tris

	base : Cut -> Tris
	base = |c| c.base

	## The rank of a house.
	rank : Cut, U64 -> I32
	rank = |c, number| c.houses.get(number).map_ok(|h| h.rank) ?? 0

	under : Cut -> List(I32)
	under = |c| c.under

	house_at : Cut -> List(I32)
	house_at = |c| c.house_at

	## The rank of the house around the middle of a triangle, -1 for none.
	rank_at : Cut, I32 -> I32
	rank_at = |c, t| {
		h = c.house_at.get(t.to_u64_wrap()) ?? -1
		if (h < 0) -1 else c.houses.get(h.to_u64_wrap()).map_ok(|house| house.rank) ?? -1
	}

	## The triangles that the last change made, took away or gave another ground, each once. One
	## that is away has a first corner below 0 in `tris`.
	fresh : Cut -> List(I32)
	fresh = |c| c.fresh

	## Put a house with these corners in 1/16 m, inside of the map. A
	## triangle inside of several houses belongs to the one of the highest `rank`. The answer has
	## the number of the house for `clear`.
	build : Cut, List(Exact.Point), I32 -> (Cut, U64)
	build = |c, given, rank| {
		corners = tidy(given)
		{ width, base, base_kinds, sides, near_sides, near_points, tris, uses, under, house_at, routes, houses, free, fresh, round, reach } = c
		box = around_all(corners)
		others = beside(sides, near_sides, houses, box)
		start = tris.find(0, corners.first() ?? { x: 0, z: 0 })
		own = sides_of(corners)
		var $t = tris
		var $uses = uses
		var $new = []
		for p in stops_of(own, corners, others) {
			(t, id) = $t.add(p)
			$t = t
			i = id.to_u64_wrap()
			$uses = if (i < $uses.len()) $uses else $uses.append(0)
			n = $uses.get(i) ?? 0
			$uses = $uses.set(i, n + 1) ?? []
			if n == 0 {
				$new = $new.append({ p, id })
			}
		}
		# The sides that run through one of the new points.
		var $changes = []
		var $routes = routes
		var $houses = houses
		for o in others {
			old = route_of($routes, $houses, $t, start, o)
			next = $new.fold(old, |r, stop| if (Exact.meets(o.side.a, o.side.b, stop.p)) Sides.insert(r, o.side, stop) else r)
			if next.len() > old.len() {
				$changes = $changes.append({ old, next })
				(r, h) = with_route($routes, $houses, o, next)
				$routes = r
				$houses = h
			}
		}
		# The routes of the house run through all points that its sides meet.
		var $stops = $new
		for i in near_points.add_to([], wider(box)) {
			p = base.all_points().get(i.to_u64()) ?? { x: 0, z: 0 }
			$stops = $stops.append({ p, id: i.to_i32_wrap() })
		}
		for o in others {
			$stops = $stops.concat(route_of($routes, $houses, $t, start, o))
		}
		var $own = []
		for side in own {
			ends = [{ p: side.a, id: $t.vertex(start, side.a) }, { p: side.b, id: $t.vertex(start, side.b) }]
			route = $stops.fold(ends, |r, stop| if (Exact.meets(side.a, side.b, stop.p)) Sides.insert(r, side, stop) else r)
			$own = $own.append(route)
			$changes = $changes.append({ old: [], next: route })
		}
		house = { corners, rank, box, routes: $own, stands: True }
		(houses2, free2, number) = match free.last() {
			Ok(slot) => ($houses.set(slot, house) ?? [], free.drop_last(1), slot)
			Err(_) => ($houses.append(house), free, $houses.len())
		}
		$t = fixed(loosened($t, $changes), $changes)
		({ width, base, base_kinds, sides, near_sides, near_points, tris: $t, uses: $uses, under, house_at, routes: $routes, houses: houses2, free: free2, fresh, round, reach } |> grounded(box), number)
	}

	## The corners of a house, empty when none has this number.
	corners : Cut, U64 -> List(Exact.Point)
	corners = |c, number| c.houses.get(number).map_ok(|h| h.corners) ?? []

	## The houses for a save, with their numbers, and the numbers that are free.
	saved : Cut -> { houses : List({ number : U64, corners : List(Exact.Point), rank : I32 }), free : List(U64) }
	saved = |c| {
		houses: c.houses.map_with_index(|h, number| { number, h }).keep_if(|x| x.h.stands).map(|{ number, h }| { number, corners: h.corners, rank: h.rank }),
		free: c.free,
	}

	## The houses of a save on a mesh without one. They get their numbers again.
	restored : Cut, { houses : List({ number : U64, corners : List(Exact.Point), rank : I32 }), free : List(U64) } -> Cut
	restored = |c, { houses, free }| {
		away = { corners: [], rank: 0, box: { x0: 0, z0: 0, x1: 0, z1: 0 }, routes: [], stands: False }
		empty = { ..c, houses: List.repeat(away, houses.len() + free.len()), free: [] }
		done = houses.fold(empty, |cut, h| ({ ..cut, free: [h.number] }).build(h.corners, h.rank).0)
		{ ..done, free }
	}

	## Take away the house with this number.
	clear : Cut, U64 -> Cut
	clear = |c, number| match c.houses.get(number) {
		Ok(house) if house.stands => {
			{ width, base, base_kinds, sides, near_sides, near_points, tris, uses, under, house_at, routes, houses, free, fresh, round, reach } = c
			houses1 = houses.set(number, { corners: [], rank: 0, box: house.box, routes: [], stands: False }) ?? []
			others = beside(sides, near_sides, houses1, house.box)
			start = tris.find(0, house.corners.first() ?? { x: 0, z: 0 })
			var $uses = uses
			var $gone = []
			for p in stops_of(sides_of(house.corners), house.corners, others) {
				id = tris.vertex(start, p)
				i = id.to_u64_wrap()
				n = ($uses.get(i) ?? 0) - 1
				$uses = $uses.set(i, n) ?? []
				if n == 0 {
					$gone = $gone.append(id)
				}
			}
			gone = $gone
			var $changes = house.routes.map(|old| { old, next: [] })
			var $routes = routes
			var $houses = houses1
			for o in others {
				old = route_of($routes, $houses, tris, start, o)
				next = old.drop_if(|stop| gone.contains(stop.id))
				if next.len() < old.len() {
					$changes = $changes.append({ old, next })
					(r, h) = with_route($routes, $houses, o, next)
					$routes = r
					$houses = h
				}
			}
			var $t = loosened(tris, $changes)
			for id in gone {
				$t = $t.drop(id)
			}
			$t = fixed($t, $changes)
			{ width, base, base_kinds, sides, near_sides, near_points, tris: $t, uses: $uses, under, house_at, routes: $routes, houses: $houses, free: free.append(number), fresh, round, reach } |> grounded(house.box)
		}
		_ => c
	}
}

# A point on the way of a side.
Stop : { p : Exact.Point, id : I32 }

House : { corners : List(Exact.Point), rank : I32, box : Near.Span, routes : List(List(Stop)), stands : Bool }

# A side near a change: side `n` of the mesh, or side `n` of a house.
Other : { side : Sides.Side, house : [Ground, House(U64)], n : U64 }

Change : { old : List(Stop), next : List(Stop) }

around_all : List(Exact.Point) -> Near.Span
around_all = |corners| {
	first = corners.first() ?? { x: 0, z: 0 }
	corners.fold(Near.around(first, first, 0), |b, p| { x0: b.x0.min(p.x), z0: b.z0.min(p.z), x1: b.x1.max(p.x), z1: b.z1.max(p.z) })
}

wider : Near.Span -> Near.Span
wider = |b| { x0: b.x0 - 1, z0: b.z0 - 1, x1: b.x1 + 1, z1: b.z1 + 1 }

# Without corners that are at the same place as the one before. Less than three corners are no house.
tidy : List(Exact.Point) -> List(Exact.Point)
tidy = |given| {
	var $out = []
	for p in given {
		if $out.last() != Ok(p) {
			$out = $out.append(p)
		}
	}
	if $out.len() > 1 and $out.last() == $out.first() {
		$out = $out.drop_last(1)
	}
	if ($out.len() < 3) [] else $out
}

sides_of : List(Exact.Point) -> List(Sides.Side)
sides_of = |corners| corners.map_with_index(|a, i| { a, b: corners.get((i + 1) % corners.len()) ?? a })

# The sides that can meet a side in this box.
beside : List(Sides.Side), Near, List(House), Near.Span -> List(Other)
beside = |sides, near_sides, houses, box| {
	reach = wider(box)
	var $out = near_sides.add_to([], reach).map(|n| { side: side_at(sides, n.to_u64()), house: Ground, n: n.to_u64() })
	var $h = 0.U64
	while $h < houses.len() {
		match houses.get($h) {
			Ok(house) if house.stands and Near.meet(house.box, reach) => {
				var $n = 0.U64
				for side in sides_of(house.corners) {
					if Near.meet(Near.around(side.a, side.b, 0), reach) {
						$out = $out.append({ side, house: House($h), n: $n })
					}
					$n = $n + 1
				}
			}
			_ => {}
		}
		$h = $h + 1
	}
	$out
}

side_at : List(Sides.Side), U64 -> Sides.Side
side_at = |sides, i| sides.get(i) ?? { a: { x: 0, z: 0 }, b: { x: 0, z: 0 } }

# The corners of a house and each crossing of its sides, one entry for each.
stops_of : List(Sides.Side), List(Exact.Point), List(Other) -> List(Exact.Point)
stops_of = |own, corners, others| {
	var $out = corners
	var $i = 0.U64
	for side in own {
		$i = $i + 1
		# The sides of the house itself cross when it is no simple polygon.
		for later in own.drop_first($i) {
			match Exact.crossing(side.a, side.b, later.a, later.b) {
				Ok(p) => {
					$out = $out.append(p)
				}
				Err(Apart) => {}
			}
		}
		for o in others {
			match Exact.crossing(side.a, side.b, o.side.a, o.side.b) {
				Ok(p) => {
					$out = $out.append(p)
				}
				Err(Apart) => {}
			}
		}
	}
	$out
}

route_of : List(List(Stop)), List(House), Tris, I32, Other -> List(Stop)
route_of = |routes, houses, tris, start, o| match o.house {
	House(h) => houses.get(h).map_ok(|house| house.routes.get(o.n) ?? []) ?? []
	Ground => {
		route = routes.get(o.n) ?? []
		if (route.is_empty()) [{ p: o.side.a, id: tris.vertex(start, o.side.a) }, { p: o.side.b, id: tris.vertex(start, o.side.b) }] else route
	}
}

with_route : List(List(Stop)), List(House), Other, List(Stop) -> (List(List(Stop)), List(House))
with_route = |routes, houses, o, next| match o.house {
	House(h) => {
		house = houses.get(h) ?? { corners: [], rank: 0, box: { x0: 0, z0: 0, x1: 0, z1: 0 }, routes: [], stands: False }
		(routes, houses.set(h, { ..house, routes: house.routes.set(o.n, next) ?? [] }) ?? [])
	}
	Ground => (routes.set(o.n, if (next.len() == 2) [] else next) ?? [], houses)
}

# Only the parts of a route that the other route does not have.
each_part : Tris, List(Stop), List(Stop), (Tris, I32, I32 -> Tris) -> Tris
each_part = |tris, route, other, act| {
	var $t = tris
	var $i = 1.U64
	while $i < route.len() {
		u = (route.get($i - 1) ?? { p: { x: 0, z: 0 }, id: 0 }).id
		v = (route.get($i) ?? { p: { x: 0, z: 0 }, id: 0 }).id
		same = match other.find_first_index(|stop| stop.id == u) {
			Ok(n) => (other.get(n + 1).map_ok(|stop| stop.id) ?? -1) == v
			Err(_) => False
		}
		if !same {
			$t = act($t, u, v)
		}
		$i = $i + 1
	}
	$t
}

loosened : Tris, List(Change) -> Tris
loosened = |tris, changes| changes.fold(tris, |t, { old, next }| each_part(t, old, next, |t1, u, v| t1.loosen(u, v)))

fixed : Tris, List(Change) -> Tris
fixed = |tris, changes| changes.fold(tris, |t, { old, next }| each_part(t, next, old, |t1, u, v| t1.fix(u, v)))

# Find the ground anew for each triangle that a change made, and for all that meet the box of the house.
grounded : Cut, Near.Span -> Cut
grounded = |{ width, base, base_kinds, sides, near_sides, near_points, tris, uses, under, house_at, routes, houses, free, fresh, round: last_round, reach }, house_box| {
	round = last_round + 1
	box = { x0: house_box.x0 - reach, z0: house_box.z0 - reach, x1: house_box.x1 + reach, z1: house_box.z1 + reach }
	points = base.all_points()
	base_words = base.all_words()
	start = tris.find(0, { x: house_box.x0, z: house_box.z0 })
	var $t = tris
	var $under = under
	var $house_at = house_at
	var $fresh = fresh.clear()
	var $hint = base.find(0, { x: house_box.x0, z: house_box.z0 })
	# The triangles of the box come from a flood, the others from the notes of `Tris`.
	var $list = tris.changes().append(start)
	near = near_houses(houses, tris.changes().fold(box, |all, i| if (tris.lives(i)) joined(all, span_of(tris, i)) else all))
	$t = $t.forget()
	var $n = 0.U64
	while $n < $list.len() {
		i = $list.get($n) ?? 0
		$n = $n + 1
		if !$t.lives(i) and $t.marked(i) != round {
			$t = $t.mark(i, round)
			$fresh = $fresh.append(i)
		} else if $t.lives(i) and $t.marked(i) != round {
			$t = $t.mark(i, round)
			(a, b, c) = $t.corners(i)
			middle = { x: a.x + b.x + c.x, z: a.z + b.z + c.z }
			$hint = below(base_words, points, $hint, middle)
			$under = set_at($under, i, $hint)
			$house_at = set_at($house_at, i, house_around(houses, near, middle))
			$fresh = $fresh.append(i)
			for k in [0.I32, 1, 2] {
				next = $t.next(i, k)
				if next >= 0 and $t.marked(next) != round {
					meets = Near.meet(box, span_of($t, next))
					$list = if (meets) $list.append(next) else $list
				}
			}
		}
	}
	{ width, base, base_kinds, sides, near_sides, near_points, tris: $t, uses, under: $under, house_at: $house_at, routes, houses, free, fresh: $fresh, round, reach }
}

span_of : Tris, I32 -> Near.Span
span_of = |tris, i| {
	(a, b, c) = tris.corners(i)
	{ x0: a.x.min(b.x).min(c.x), z0: a.z.min(b.z).min(c.z), x1: a.x.max(b.x).max(c.x), z1: a.z.max(b.z).max(c.z) }
}

joined : Near.Span, Near.Span -> Near.Span
joined = |a, b| { x0: a.x0.min(b.x0), z0: a.z0.min(b.z0), x1: a.x1.max(b.x1), z1: a.z1.max(b.z1) }

set_at : List(I32), I32, I32 -> List(I32)
set_at = |list, i, value| {
	var $list = list
	while $list.len() <= i.to_u64_wrap() {
		$list = $list.append(-1)
	}
	$list.set(i.to_u64_wrap(), value) ?? []
}

# The houses that meet a box.
near_houses : List(House), Near.Span -> List(U64)
near_houses = |houses, box| {
	var $out = []
	var $h = 0.U64
	while $h < houses.len() {
		if houses.get($h).map_ok(|house| house.stands and Near.meet(house.box, box)) ?? False {
			$out = $out.append($h)
		}
		$h = $h + 1
	}
	$out
}

# The house with the highest rank around a point in thirds of a unit. Of two with one rank it is the one whose
# corners come first by place, so the order in which they were built does not count.
house_around : List(House), List(U64), Exact.Point -> I32
house_around = |houses, near, p| {
	var $best = -1.I32
	var $rank = -1.I32
	var $corners = []
	for h in near {
		match houses.get(h) {
			Ok({ box, rank, corners, .. }) if rank >= $rank and 3 * box.x0 <= p.x and p.x <= 3 * box.x1 and 3 * box.z0 <= p.z and p.z <= 3 * box.z1 => {
				if inside(corners, p) and (rank > $rank or before(corners, $corners)) {
					$best = h.to_i32_wrap()
					$rank = rank
					$corners = corners
				}
			}
			_ => {}
		}
	}
	$best
}

before : List(Exact.Point), List(Exact.Point) -> Bool
before = |a, b| {
	var $i = 0.U64
	while $i < a.len() and a.get($i) == b.get($i) {
		$i = $i + 1
	}
	match (a.get($i), b.get($i)) {
		(Ok(p), Ok(q)) => p.x < q.x or (p.x == q.x and p.z < q.z)
		(Err(_), Ok(_)) => True
		_ => False
	}
}

inside : List(Exact.Point), Exact.Point -> Bool
inside = |corners, p| {
	var $in = False
	var $i = 0.U64
	var $a = triple(corners.last() ?? { x: 0, z: 0 })
	while $i < corners.len() {
		b = triple(corners.get($i) ?? { x: 0, z: 0 })
		a = $a
		if (a.z <= p.z) != (b.z <= p.z) and (Exact.cross(a, b, p) > 0) == (b.z > a.z) {
			$in = !$in
		}
		$a = b
		$i = $i + 1
	}
	$in
}

triple : Exact.Point -> Exact.Point
triple = |p| { x: 3 * p.x, z: 3 * p.z }

# The triangle of the mesh around a point in thirds of a unit. On a side it is the one with the lesser
# number, so the way there does not matter.
below : List(I32), List(Exact.Point), I32, Exact.Point -> I32
below = |words, points, from, p| {
	at = |i| words.get(i.to_u64_wrap()) ?? -1
	corner = |t, k| triple(points.get(at(t * 10 + k % 3).to_u64_wrap()) ?? { x: 0, z: 0 })
	var $t = from
	var $dice = 1.I32
	var $go = True
	while $go {
		$go = False
		var $n = 0.I32
		while $n < 3 {
			k = ($dice // 8 + $n) % 3
			if Exact.cross(corner($t, k + 1), corner($t, k + 2), p) < 0 {
				$t = at($t * 10 + 3 + k)
				$go = True
				$n = 3
			}
			$n = $n + 1
		}
		$dice = ($dice * 141 + 28411) % 134456
	}
	var $least = $t
	for k in [0.I32, 1, 2] {
		if Exact.cross(corner($t, k + 1), corner($t, k + 2), p) == 0 {
			$least = $least.min(at($t * 10 + 3 + k))
		}
	}
	$least
}
