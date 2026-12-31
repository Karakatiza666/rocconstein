import Area
import Shape

## What the areas of a map do to the height of the ground: `map.heights()`. The type knows no kinds.
Heights :: { items : List(Item) }.{

	## The areas of a map from the lowest one, for `Areas`: what each does, and its outline with those of its
	## owners.
	new : List({ does : Area.Heights, shells : List(Heights.Shell) }) -> Heights
	new = |list| {
		items: list.map(
			|{ does, shells }| {
				outside = match does.outline {
					Ground => 0
					Level({ bank, .. }) => bank
					Flat({ bank, .. }) => bank
				}
				inside = match does.inside {
					Even => 0
					Up({ bank, .. }) => bank
				}
				{ does, shells, outside, reach: (outside.max(inside) * 16).max(1), box: grown(box_of(shells), outside * 16) }
			},
		),
	}

	## An outline for the distance to it. `half`: of the width of a line, whose sides are its middle, or 0
	## for a closed outline.
	Shell : { half : F32, sides : List(Side), groups : List(Rect), box : Rect }

	## In units of 1/16 m. A side with `hidden` is on the border of the map: nothing slopes from it.
	shell : F32, List(Side) -> Heights.Shell
	shell = |half, sides| {
		var $groups = []
		var $at = 0.U64
		while $at < sides.len() {
			$groups = $groups.append(sides.sublist({ start: $at, len: group }).fold(no_box, |box, s| wider(wider(box, s.a), s.b)))
			$at = $at + group
		}
		{ half, sides, groups: $groups, box: grown($groups.fold(no_box, both), half) }
	}

	## Whether no area does anything to the ground.
	is_none : Heights -> Bool
	is_none = |h| h.items.is_empty()

	## The height at (x, z). `ground` gives the height below all areas, and is called once, and once more
	## for each `flat` line that reaches the point.
	at : Heights, (F32, F32 -> F32), F32, F32 -> F32
	at = |{ items }, ground, x, z| height(items, items.len(), ground, { x: x * 16, z: z * 16 })

	## The boxes in metres outside of which two maps have the same heights on the same ground.
	changed : Heights, Heights -> List({ min : { x : F32, z : F32 }, max : { x : F32, z : F32 } })
	changed = |{ items: old }, { items: now }| {
		(old_count, count) = (old.len(), now.len())
		least = old_count.min(count)
		var $first = 0.U64
		while $first < least and old.get($first) == now.get($first) {
			$first = $first + 1
		}
		var $last = 0.U64
		while $last < least - $first and old.get(old_count - 1 - $last) == now.get(count - 1 - $last) {
			$last = $last + 1
		}
		var $boxes = old.sublist({ start: $first, len: old_count - $last - $first }).concat(now.sublist({ start: $first, len: count - $last - $first })).map(|item| item.box)
		# A flat line takes the height of its middle to its whole width.
		for item in now.drop_first($first) {
			match (item.does.outline, item.shells.first()) {
				(Flat(_), Ok(line)) => {
					more = line.half + item.outside * 16
					$boxes = $boxes.concat($boxes.keep_if(|box| line.sides.any(|s| meets(box, wider(wider(no_box, s.a), s.b)))).map(|box| grown(box, more)))
				}
				_ => {}
			}
		}
		$boxes.keep_if(|box| box.x0 <= box.x1).map(|box| { min: { x: box.x0 / 16, z: box.z0 / 16 }, max: { x: box.x1 / 16, z: box.z1 / 16 } })
	}
}

# `outside`: the bank outside of the outline in metres. `reach`: the wider bank in units, and at least one
# unit, which tells the inside of an area with no bank. `box`: with the bank.
Item : { does : Area.Heights, shells : List(Heights.Shell), outside : F32, reach : F32, box : Rect }

Side : { a : Shape.Point, b : Shape.Point, hidden : Bool }

# In units of 1/16 m.
Rect : { x0 : F32, z0 : F32, x1 : F32, z1 : F32 }

# So many sides have one box.
group : U64
group = 8

# The height that the first `count` items give at a point.
height : List(Item), U64, (F32, F32 -> F32), Shape.Metres -> F32
height = |items, count, ground, p| {
	var $h = ground(p.x / 16, p.z / 16)
	var $i = 0.U64
	while $i < count {
		match items.get($i) {
			Ok(item) if holds(item.box, p, 0) => {
				$h = shaped(items, $i, item, ground, p, $h)
			}
			_ => {}
		}
		$i = $i + 1
	}
	$h
}

# What item `i` makes of the height `under` it.
shaped : List(Item), U64, Item, (F32, F32 -> F32), Shape.Metres, F32 -> F32
shaped = |items, i, { does, shells, outside, reach, .. }, ground, p, under| {
	(first, owners) = match shells {
		[own, .. as rest] => (own, rest)
		[] => return under
	}
	near = distance(first, p, reach)
	units = owners.fold(near.distance, |far, owner| if (far >= reach) far else far.max(distance(owner, p, reach).distance))
	far = units / 16
	if far > 0 and far >= outside {
		return under
	}
	edge = match does.outline {
		Ground => under
		Level({ at, .. }) => at
		Flat({ by, .. }) => height(items, i, ground, { x: p.x + near.dx, z: p.z + near.dz }) + by
	}
	above = under - edge
	if far > 0 {
		t = far / outside
		return edge + above * t * (2 - t)
	}
	match does.inside {
		Up({ height: up, bank }) if up != 0 and far < 0 => {
			t = if (bank > 0) (0 - far / bank).min(1) else 1
			# The slope at the outline is that of the bank outside.
			start = if (outside > 0) (0 - 2 * above * bank / (outside * up)).max(0).min(3) else 0
			edge + up * t * (start + t * ((3 - 2 * start) + t * (start - 2)))
		}
		_ => edge
	}
}

# The distance to the outline in units, below 0 inside and at most about `reach`, and the way to the
# nearest side when one is that near.
distance : Heights.Shell, Shape.Metres, F32 -> { distance : F32, dx : F32, dz : F32 }
distance = |{ half, sides, groups, box }, p, reach| {
	if !holds(box, p, reach) {
		return { distance: reach, dx: 0, dz: 0 }
	}
	var $near = { distance: half + reach, dx: 0.F32, dz: 0.F32 }
	for g in 0.U64..<groups.len() {
		if holds(groups.get(g) ?? no_box, p, $near.distance) {
			for k in g * group..<(g * group + group).min(sides.len()) {
				match sides.get(k) {
					Ok({ a, b, hidden: False }) => {
						found = Shape.nearest(p, a, b)
						if found.distance < $near.distance {
							$near = found
						}
					}
					_ => {}
				}
			}
		}
	}
	if half > 0 {
		{ ..$near, distance: $near.distance - half }
	} else {
		(x, z) = ((p.x + 0.5).floor_to_i64_try() ?? 0, (p.z + 0.5).floor_to_i64_try() ?? 0)
		winding = sides.fold(0.I32, |sum, { a, b, .. }| sum + Shape.wind(a, b, x, z))
		if (winding != 0) { ..$near, distance: 0 - $near.distance } else $near
	}
}

no_box : Rect
no_box = { x0: 1.0e12, z0: 1.0e12, x1: -1.0e12, z1: -1.0e12 }

wider : Rect, Shape.Point -> Rect
wider = |box, p| both(box, { x0: p.x.to_f32(), z0: p.z.to_f32(), x1: p.x.to_f32(), z1: p.z.to_f32() })

both : Rect, Rect -> Rect
both = |a, b| { x0: a.x0.min(b.x0), z0: a.z0.min(b.z0), x1: a.x1.max(b.x1), z1: a.z1.max(b.z1) }

grown : Rect, F32 -> Rect
grown = |box, by| { x0: box.x0 - by, z0: box.z0 - by, x1: box.x1 + by, z1: box.z1 + by }

holds : Rect, Shape.Metres, F32 -> Bool
holds = |box, p, more| p.x >= box.x0 - more and p.x <= box.x1 + more and p.z >= box.z0 - more and p.z <= box.z1 + more

meets : Rect, Rect -> Bool
meets = |a, b| a.x0 <= b.x1 and b.x0 <= a.x1 and a.z0 <= b.z1 and b.z0 <= a.z1

# The box of the first outline. The owners only make it smaller.
box_of : List(Heights.Shell) -> Rect
box_of = |shells| shells.first().map_ok(|s| s.box) ?? no_box
