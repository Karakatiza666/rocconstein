import Exact
import Near

## Fixed sides that never cross. Each side runs through the middle of every grid square that
## holds an end or a crossing and that the side meets (snap rounding). A side moves by less than
## one unit, and the answer depends only on the set of sides, not on their order.
Sides :: [].{
	Side : { a : Exact.Point, b : Exact.Point }

	## Cut and move the sides until none meets the square of a point that is not its end.
	## `points` are more points that sides have to run through when they meet their squares.
	arranged : I64, List(Sides.Side), List(Exact.Point) -> List(Sides.Side)
	arranged = |width, sides, points| {
		var $sides = distinct(sides)
		var $more = True
		var $round = 0.U64
		while $more {
			next = distinct(cut_all(width, $sides, points))
			$more = next != $sides
			$sides = next
			$round = $round + 1
			if $round > 50 {
				crash "navmesh: the outlines of this map do not settle on the grid"
			}
		}
		$sides
	}

	## Put a point into a route, which runs from `a` in the direction of `b`.
	insert : List({ p : Exact.Point, id : I32 }), Sides.Side, { p : Exact.Point, id : I32 } -> List({ p : Exact.Point, id : I32 })
	insert = |route, { a, b }, new| {
		far = |p| (p.x - a.x) * (b.x - a.x) + (p.z - a.z) * (b.z - a.z)
		here = far(new.p)
		var $i = route.len()
		while $i > 0 and far((route.get($i - 1) ?? new).p) > here {
			$i = $i - 1
		}
		if $i > 0 and (route.get($i - 1) ?? new).p == new.p {
			route
		} else {
			route.take_first($i).append(new).concat(route.drop_first($i))
		}
	}
}

cut_all : I64, List(Sides.Side), List(Exact.Point) -> List(Sides.Side)
cut_all = |width, sides, points| {
	near = Near.of(width, sides.map(|s| Near.around(s.a, s.b, 1)))
	var $hot = points
	var $found = List.with_capacity(64)
	var $i = 0.U64
	while $i < sides.len() {
		s = side(sides, $i)
		$hot = $hot.append(s.a).append(s.b)
		$found = near.add_to($found.clear(), Near.around(s.a, s.b, 0))
		var $n = 0.U64
		while $n < $found.len() {
			j = ($found.get($n) ?? 0).to_u64()
			if j > $i {
				o = side(sides, j)
				match Exact.crossing(s.a, s.b, o.a, o.b) {
					Ok(p) => {
						$hot = $hot.append(p)
					}
					Err(Apart) => {}
				}
			}
			$n = $n + 1
		}
		$i = $i + 1
	}
	hot = $hot.sort_with(by_place)
	near_hot = Near.of(width, hot.map(|p| Near.around(p, p, 0)))
	var $out = List.with_capacity(sides.len() * 2)
	for s in sides {
		$found = near_hot.add_to($found.clear(), Near.around(s.a, s.b, 1))
		var $route = [{ p: s.a, id: 0 }, { p: s.b, id: 0 }]
		for n in $found {
			p = hot.get(n.to_u64()) ?? s.a
			if Exact.meets(s.a, s.b, p) {
				$route = Sides.insert($route, s, { p, id: 0 })
			}
		}
		var $k = 1.U64
		while $k < $route.len() {
			$out = $out.append({ a: ($route.get($k - 1) ?? { p: s.a, id: 0 }).p, b: ($route.get($k) ?? { p: s.a, id: 0 }).p })
			$k = $k + 1
		}
	}
	$out
}

side : List(Sides.Side), U64 -> Sides.Side
side = |sides, i| sides.get(i) ?? { a: { x: 0, z: 0 }, b: { x: 0, z: 0 } }

by_place : Exact.Point, Exact.Point -> [Before, After, Same]
by_place = |a, b| if (a == b) Same else if (Exact.less(a, b)) Before else After

# Each side once, from its lesser end, in order. A side without length goes.
distinct : List(Sides.Side) -> List(Sides.Side)
distinct = |sides| {
	sorted = sides
		.keep_if(|s| s.a != s.b)
		.map(|s| if (Exact.less(s.a, s.b)) s else { a: s.b, b: s.a })
		.sort_with(|s, o| if (s.a == o.a) by_place(s.b, o.b) else by_place(s.a, o.a))
	var $out = List.with_capacity(sorted.len())
	for s in sorted {
		if $out.last() != Ok(s) {
			$out = $out.append(s)
		}
	}
	$out
}
