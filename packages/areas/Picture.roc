import math.Math
import Shape
import "picture.wgsl" as source_file : Str

## The data of `Areas.Built.picture`: what a fragment shader needs to draw the areas with exact
## edges. A grid of cells lists, for each cell, the areas that reach it, from the bottom up, and
## the sides of each that are near the cell. An area that covers a whole cell hides those below.
##
## | Words | Content |
## | --- | --- |
## | 0 to 3 | cells per side, cell size, where the styles start, side of the map in metres |
## | 4 to 8 | where the amounts start (0: none), their cells per side, cell size, colour and roughness |
## | 16 on | for each cell the word where its list starts, or 0 for none |
## | styles | 4 words for `below` and then for each area: colour, roughness, vary, hold |
## | a list | the number of entries, then the entries |
## | an entry | style and a bit for a line; winding number near the middle of the cell; soft; half width; the entry of its owner, or 0; the numbers of near sides and of sides on the map border; 4 numbers for each side |
Picture :: [].{

	## The WGSL function `paint_ground`.
	source : Str
	source = source_file

	## One area of the map: the rings of its form, or the middle of a line with its half width in
	## units.
	Area : { form : Shape.Form, soft : F32, half : F32, spine : List(Shape.Point) }

	## `colour` is sRGB with r in the low byte, and keeps what is below the areas when its alpha
	## is 0. `vary`: how much the brightness varies. `hold`: the share of the amounts that shows.
	Look : { colour : U32, rough : F32, vary : F32, hold : F32 }

	## The layer from amounts: cells of `cell` metres, `wide` on each side. 0 cells: none.
	Amounts : { wide : U32, cell : F32, colour : U32, rough : F32 }

	## How far from the outline of an area with this soft width its picture reaches, in metres.
	margin : F32 -> F32
	margin = |soft| soft.max(0.75) + 0.25

	## `looks` has one more item than `areas`, the first for `below`. `cell` is in metres.
	encode : { limit : I32, cell : F32, points : List(Shape.Point), rings : List(Shape.Ring), areas : List(Picture.Area), looks : List(Picture.Look), amounts : Picture.Amounts } -> { data : List(U8), amounts_at : U64 }
	encode = |{ limit, cell, points, rings, areas, looks, amounts }| {
		side = limit.to_f32() / 16
		count = ((side / cell + 0.999).floor_to_u64_try() ?? 1).max(1).min(2048)
		grid = { count, size: cell, limit }
		var $found = { heads: List.repeat(none, count * count), items: [], sides: [] }
		var $i = 0.U64
		while $i < areas.len() {
			$found = add($found, grid, points, rings, areas.get($i) ?? no_area, $i)
			$i = $i + 1
		}
		styles_at = 16 + count * count
		var $words = List.with_capacity(styles_at + 4 * looks.len() + 8 * $found.items.len() + $found.sides.len())
		$words = $words.append(count.to_u32_wrap()).append(cell.to_bits()).append(styles_at.to_u32_wrap()).append(side.to_bits())
		$words = $words.append(0).append(amounts.wide).append(amounts.cell.to_bits()).append(amounts.colour).append(amounts.rough.to_bits())
		for _ in 9.U64..<styles_at {
			$words = $words.append(0)
		}
		for look in looks {
			$words = $words.append(look.colour).append(look.rough.to_bits()).append(look.vary.to_bits()).append(look.hold.to_bits())
		}
		$words = lists($words, $found, areas, count)
		amounts_at = $words.len()
		if amounts.wide > 0 {
			$words = $words.set(4, amounts_at.to_u32_wrap()) ?? []
			for _ in 0.U64..<(amounts.wide.to_u64() * amounts.wide.to_u64() + 3) // 4 {
				$words = $words.append(0)
			}
		}
		var $data = List.with_capacity($words.len() * 4)
		for word in $words {
			$data = word.to_u64().append_le_bytes_to($data, 4) ?? crash "areas: 4 bytes of a word"
		}
		{ data: $data, amounts_at: amounts_at * 4 }
	}
}

Grid : { count : U64, size : F32, limit : I32 }

# An area in one cell. `next` is the item below it, or `none`. `first` is where its sides start
# in `sides`: `near` sides, and then `border` sides of the map.
Item : { area : U64, winding : I32, first : U64, near : U64, border : U64, next : U64 }

Found : { heads : List(U64), items : List(Item), sides : List(U32) }

Side : { a : Shape.Point, b : Shape.Point, border : Bool }

none : U64
none = 0xFFFF_FFFF_FFFF_FFFF

no_area : Picture.Area
no_area = { form: { ring: 0, rings: 0, owner: Shape.none, x0: 1, z0: 1, x1: 0, z1: 0 }, soft: 0, half: 0, spine: [] }

no_item : Item
no_item = { area: 0, winding: 0, first: 0, near: 0, border: 0, next: none }

# The sides of a line are its middle, those of another form its rings.
sides_of : List(Shape.Point), List(Shape.Ring), Picture.Area, I32 -> List(Side)
sides_of = |points, rings, area, limit| {
	var $sides = []
	if area.half > 0 {
		for k in 1.U64..<area.spine.len() {
			a = area.spine.get(k - 1) ?? { x: 0, z: 0 }
			b = area.spine.get(k) ?? { x: 0, z: 0 }
			$sides = $sides.append({ a, b, border: False })
		}
		return $sides
	}
	for r in area.form.ring.to_u64()..<area.form.ring.to_u64() + area.form.rings.to_u64() {
		ring = rings.get(r) ?? { first: 0, count: 0 }
		for k in 0.U32..<ring.count {
			a = points.get((ring.first + k).to_u64()) ?? { x: 0, z: 0 }
			b = points.get((ring.first + (if (k + 1 == ring.count) 0 else k + 1)).to_u64()) ?? { x: 0, z: 0 }
			border = (a.x == b.x and (a.x == 0 or a.x == limit)) or (a.z == b.z and (a.z == 0 or a.z == limit))
			$sides = $sides.append({ a, b, border })
		}
	}
	$sides
}

# The first and the last column of cells that a span of metres touches.
span : F32, F32, Grid -> { from : U64, to : U64 }
span = |low, high, grid| {
	of = |v| ((v / grid.size).floor_to_u64_try() ?? 0).min(grid.count - 1)
	{ from: of(low), to: of(high) }
}

# Put area `number` on top of the cells that it reaches.
add : Found, Grid, List(Shape.Point), List(Shape.Ring), Picture.Area, U64 -> Found
add = |found, grid, points, rings, area, number| {
	form = area.form
	if form.x0 > form.x1 {
		return found
	}
	soft_margin = Picture.margin(area.soft)
	half = area.half / 16
	across = span(form.x0.to_f32() / 16 - soft_margin, form.x1.to_f32() / 16 + soft_margin, grid)
	down = span(form.z0.to_f32() / 16 - soft_margin, form.z1.to_f32() / 16 + soft_margin, grid)
	wide = across.to - across.from + 1
	high = down.to - down.from + 1
	sides = sides_of(points, rings, area, grid.limit)
	# Half of the diagonal of a cell.
	corner = grid.size * 0.7072
	reach = half + soft_margin + corner
	var $near = []
	var $solid = List.repeat(False, wide * high)
	for side in sides {
		(ax, az) = (side.a.x.to_f32() / 16, side.a.z.to_f32() / 16)
		(bx, bz) = (side.b.x.to_f32() / 16, side.b.z.to_f32() / 16)
		columns = span(ax.min(bx) - reach, ax.max(bx) + reach, grid)
		rows = span(az.min(bz) - reach, az.max(bz) + reach, grid)
		(sx, sz) = (bx - ax, bz - az)
		square = sx * sx + sz * sz
		var $j = rows.from.max(down.from)
		while $j <= rows.to.min(down.to) {
			var $i = columns.from.max(across.from)
			while $i <= columns.to.min(across.to) {
				(x, z) = (($i.to_f32() + 0.5) * grid.size, ($j.to_f32() + 0.5) * grid.size)
				t = if (square > 0) (((x - ax) * sx + (z - az) * sz) / square).max(0).min(1) else 0
				(dx, dz) = (ax + t * sx - x, az + t * sz - z)
				far = Math.sqrt(dx * dx + dz * dz)
				if far <= reach {
					local = ($j - down.from) * wide + ($i - across.from)
					$near = $near.append({ cell: local, a: side.a, b: side.b, border: side.border })
					# All of the cell is deep inside of this part of a line.
					if half > 0 and far + corner + soft_margin <= half {
						$solid = $solid.set(local, True) ?? []
					}
				}
				$i = $i + 1
			}
			$j = $j + 1
		}
	}
	# By cell, and the sides of the map border last.
	near = $near.sort_with(|p, q| if (p.cell < q.cell) Before else if (p.cell > q.cell) After else if (!p.border and q.border) Before else if (p.border and !q.border) After else Same)
	var $found = found
	var $next = 0.U64
	for j in down.from..=down.to {
		# The point of the winding numbers is off the lattice of the points, as in picture.wgsl.
		z = (j.to_f32() + 0.5) * grid.size + 0.0331
		# The crossings of the rings with the line through the middles of this row.
		var $crossings = []
		if area.half == 0 {
			for side in sides {
				(ax, az) = (side.a.x.to_f32() / 16, side.a.z.to_f32() / 16)
				(bx, bz) = (side.b.x.to_f32() / 16, side.b.z.to_f32() / 16)
				if (az <= z and z < bz) or (bz <= z and z < az) {
					$crossings = $crossings.append({ x: ax + (z - az) * (bx - ax) / (bz - az), turn: if (bz > az) 1.I32 else -1.I32 })
				}
			}
		}
		for i in across.from..=across.to {
			local = (j - down.from) * wide + (i - across.from)
			x = (i.to_f32() + 0.5) * grid.size + 0.0217
			winding = $crossings.fold(0.I32, |w, c| if (c.x > x) w + c.turn else w)
			first = $found.sides.len()
			var $count = 0.U64
			var $border = 0.U64
			while (near.get($next).map_ok(|s| s.cell == local) ?? False) {
				s = near.get($next) ?? { cell: 0, a: { x: 0, z: 0 }, b: { x: 0, z: 0 }, border: False }
				$found = push_side($found, s.a, s.b)
				if s.border {
					$border = $border + 1
				} else {
					$count = $count + 1
				}
				$next = $next + 1
			}
			# A cell with no near side is all inside or all outside.
			inside = $count == 0 and (if (area.half > 0) False else winding != 0)
			if ($solid.get(local) ?? False) or inside {
				$found = push_item($found, j * grid.count + i, { area: number, winding, first, near: 0, border: 0, next: none })
			} else if $count > 0 {
				$found = push_item($found, j * grid.count + i, { area: number, winding, first, near: $count, border: $border, next: none })
			}
		}
	}
	$found
}

push_side : Found, Shape.Point, Shape.Point -> Found
push_side = |found, a, b| {
	{ heads, items, sides } = found
	bits = |v| (v.to_f32() / 16).to_bits()
	{ heads, items, sides: sides.append(bits(a.x)).append(bits(a.z)).append(bits(b.x)).append(bits(b.z)) }
}

push_item : Found, U64, Item -> Found
push_item = |found, cell, item| {
	{ heads, items, sides } = found
	below = heads.get(cell) ?? none
	{ heads: heads.set(cell, items.len()) ?? [], items: items.append({ ..item, next: below }), sides }
}

# Write the list of each cell. Cells that one area covers alone share one list.
lists : List(U32), Found, List(Picture.Area), U64 -> List(U32)
lists = |words, found, areas, count| {
	var $words = words
	var $alone = List.repeat(0.U32, areas.len())
	var $kept = []
	var $places = []
	for cell in 0.U64..<count * count {
		# From the top down to the first area that covers the whole cell. An owner of a kept area
		# is above that one, or covers the whole cell too and cuts nothing.
		$kept = $kept.clear()
		var $closed = False
		var $next = found.heads.get(cell) ?? none
		while $next != none {
			item = found.items.get($next) ?? no_item
			$next = item.next
			if !$closed and owners_reach(found, areas, cell, item.area) {
				$kept = $kept.append(item)
				$closed = whole(found, areas, cell, item.area)
			}
		}
		if !$kept.is_empty() {
			only = if ($kept.len() == 1) $kept.first().map_ok(|k| if (k.near == 0) k.area else none) ?? none else none
			shared = if (only == none) 0 else $alone.get(only) ?? 0
			if shared != 0 {
				$words = $words.set(16 + cell, shared) ?? []
			} else {
				start = $words.len().to_u32_wrap()
				$words = $words.set(16 + cell, start) ?? []
				$words = $words.append($kept.len().to_u32_wrap())
				if only != none {
					$alone = $alone.set(only, start) ?? []
				}
				# Bottom up, so an owner is written before what it owns.
				$places = $places.clear()
				var $k = $kept.len()
				while $k > 0 {
					$k = $k - 1
					item = $kept.get($k) ?? no_item
					area = areas.get(item.area) ?? no_area
					owner = owner_of(areas, item.area)
					# An owner that covers the whole cell cuts nothing.
					above =
						if owner == none or whole(found, areas, cell, owner) {
							0
						} else {
							$places.find_first(|p| p.area == owner).map_ok(|p| p.at) ?? 0
						}
					$places = $places.append({ area: item.area, at: $words.len().to_u32_wrap() })
					line = if (area.half > 0) 0x8000_0000.U32 else 0
					$words = $words.append((item.area + 1).to_u32_wrap().bitwise_or(line))
						.append(item.winding.to_u32_wrap())
						.append(area.soft.to_bits())
						.append((area.half / 16).to_bits())
						.append(above)
						.append(item.near.to_u32_wrap())
						.append(item.border.to_u32_wrap())
					for s in item.first..<item.first + 4 * (item.near + item.border) {
						$words = $words.append(found.sides.get(s) ?? 0)
					}
				}
			}
		}
	}
	$words
}

owner_of : List(Picture.Area), U64 -> U64
owner_of = |areas, number| {
	owner = areas.get(number).map_ok(|a| a.form.owner) ?? Shape.none
	if (owner == Shape.none) none else owner.to_u64()
}

item_of : Found, U64, U64 -> [Here(Item), Absent]
item_of = |found, cell, area| {
	var $next = found.heads.get(cell) ?? none
	while $next != none {
		item = found.items.get($next) ?? no_item
		if item.area == area {
			return Here(item)
		}
		$next = item.next
	}
	Absent
}

# Whether each owner of an area reaches the cell. An area whose owner does not is nowhere in it.
owners_reach : Found, List(Picture.Area), U64, U64 -> Bool
owners_reach = |found, areas, cell, number| {
	owner = owner_of(areas, number)
	owner == none or (item_of(found, cell, owner) != Absent and owners_reach(found, areas, cell, owner))
}

# Whether an area and its owners cover the whole cell and all near it.
whole : Found, List(Picture.Area), U64, U64 -> Bool
whole = |found, areas, cell, number|
	match item_of(found, cell, number) {
		Here(item) => {
			owner = owner_of(areas, number)
			item.near == 0 and (owner == none or whole(found, areas, cell, owner))
		}
		Absent => False
	}
