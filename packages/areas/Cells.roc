import Shape

## The index of `Areas.Built.indexed`: a grid of square cells. A cell knows the one form that
## covers all of it, or a block with the forms that it needs and the sides of them that are in
## the cell (the idea of Nehab and Hoppe for drawing vector pictures). All tests are exact,
## so the index gives the answers of a loop over all forms.
##
## A block in `blocks` is the number of its entries, then the entries from the top form down.
## An entry is the number of the form, the winding number at the corner of the cell with the
## largest x and the smallest z, the number of sides, and two point numbers for each side.
Cells :: {
	size : I64,
	n : U64,
	cells : List(U32),
	blocks : List(U32),
	garbage : U64,
}.{

	## No index.
	no : Cells
	no = { size: 0, n: 0, cells: [], blocks: [], garbage: 0 }

	is_on : Cells -> Bool
	is_on = |c| c.n != 0

	## The side of a cell in units.
	cell_size : Cells -> I64
	cell_size = |c| c.size

	## Cells of `size` units over a map of `limit` units.
	make : List(Shape.Point), List(Shape.Ring), List(Shape.Form), I64, I64 -> Cells
	make = |points, rings, forms, size, limit| {
		n = ((limit + size - 1) // size).max(1).to_u64_wrap()
		empty = { size, n, cells: List.repeat(0, n * n), blocks: [], garbage: 0 }
		fill(empty, points, rings, forms, { i0: 0, j0: 0, i1: n - 1, j1: n - 1 })
	}

	## Make the cells again that the box of units touches, after forms came.
	update : Cells, List(Shape.Point), List(Shape.Ring), List(Shape.Form), { x0 : I64, z0 : I64, x1 : I64, z1 : I64 } -> Cells
	update = |c, points, rings, forms, box| {
		if box.x0 > box.x1 {
			return c
		}
		range = {
			i0: column(c, box.x0 - 1),
			j0: column(c, box.z0 - 1),
			i1: column(c, box.x1),
			j1: column(c, box.z1),
		}
		made = fill(c, points, rings, forms, range)
		# Blocks that no cell uses any more. All is made again when they are more than half.
		if made.garbage * 2 > made.blocks.len() {
			fill({ ..made, blocks: [], cells: List.repeat(0, made.n * made.n), garbage: 0 }, points, rings, forms, { i0: 0, j0: 0, i1: made.n - 1, j1: made.n - 1 })
		} else {
			made
		}
	}

	## The top form at a point of the map, in units: its number plus 1, or 0 for none.
	find : Cells, List(Shape.Point), List(Shape.Form), I64, I64 -> U32
	find = |c, points, forms, x, z| {
		i = column(c, x)
		j = column(c, z)
		value = c.cells.get(j * c.n + i) ?? 0
		if value < block_bit {
			return value
		}
		start = (value - block_bit).to_u64()
		here = { x, z, x1: (i + 1).to_i64_wrap() * c.size, z0: j.to_i64_wrap() * c.size }
		var $entries = word(c.blocks, start)
		var $at = start + 1
		while $entries > 0 {
			shape = word(c.blocks, $at)
			if inside(c.blocks, points, $at, here) and owners_inside(c.blocks, points, forms, start, shape, here) {
				return shape + 1
			}
			$at = $at + 3 + 2 * word(c.blocks, $at + 2).to_u64()
			$entries = $entries - 1
		}
		0
	}
}

block_bit : U32
block_bit = 0x8000_0000

Here : { x : I64, z : I64, x1 : I64, z0 : I64 }

word : List(U32), U64 -> U32
word = |list, i| list.get(i) ?? 0

# The column or row of a coordinate, in the grid.
column : Cells, I64 -> U64
column = |c, v| if (v <= 0) 0 else (v // c.size).to_u64_wrap().min(c.n - 1)

# Whether the entry at `at` covers the point: the winding number at the corner of the cell,
# plus what changes on the way up to the height of the point and then to the left to it.
inside : List(U32), List(Shape.Point), U64, Here -> Bool
inside = |blocks, points, at, here| {
	var $winding = word(blocks, at + 1).to_i32_wrap()
	var $sides = word(blocks, at + 2)
	var $i = at + 3
	while $sides > 0 {
		a = points.get(word(blocks, $i).to_u64()) ?? { x: 0, z: 0 }
		b = points.get(word(blocks, $i + 1).to_u64()) ?? { x: 0, z: 0 }
		$winding = $winding + up(a, b, here) + Shape.wind(a, b, here.x, here.z) - Shape.wind(a, b, here.x1, here.z)
		$i = $i + 2
		$sides = $sides - 1
	}
	$winding != 0
}

# The change of the winding number from the corner `(x1, z0)` up to `(x1, z)`, both taken just
# above and to the right, as `Shape.wind` takes them.
up : Shape.Point, Shape.Point, Here -> I32
up = |a, b, here| {
	(ax, az, bx, bz) = (a.x.to_i64(), a.z.to_i64(), b.x.to_i64(), b.z.to_i64())
	x = here.x1
	if ax.min(bx) > x or x >= ax.max(bx) {
		return 0
	}
	(dx, dz) = (bx - ax, bz - az)
	# Whether the side is above the point at the height `z`.
	above = |z| {
		cross = dx * (z - az) - dz * (x - ax)
		if (cross == 0) (dz > 0 and dx > 0) or (dz < 0 and dx < 0) else (cross < 0) == (dx > 0)
	}
	if above(here.z0) and !above(here.z) {
		if (dx > 0) 1 else -1
	} else {
		0
	}
}

# Whether the owners of a form cover the point too. Each owner has an entry in the block.
owners_inside : List(U32), List(Shape.Point), List(Shape.Form), U64, U32, Here -> Bool
owners_inside = |blocks, points, forms, start, shape, here| {
	owner = forms.get(shape.to_u64()).map_ok(|f| f.owner) ?? Shape.none
	if owner == Shape.none {
		True
	} else {
		var $entries = word(blocks, start)
		var $at = start + 1
		while $entries > 0 and word(blocks, $at) != owner {
			$at = $at + 3 + 2 * word(blocks, $at + 2).to_u64()
			$entries = $entries - 1
		}
		$entries > 0 and inside(blocks, points, $at, here) and owners_inside(blocks, points, forms, start, owner, here)
	}
}

Span : { i0 : U64, j0 : U64, i1 : U64, j1 : U64 }

# A form in one cell: a link to the next lower form of the cell, and its sides in `sides`.
Entry : { shape : U32, winding : I32, first : U64, count : U64, next : U64 }

Found : { heads : List(U64), tails : List(U64), entries : List(Entry), sides : List(U32) }

end_of_chain : U64
end_of_chain = 0xFFFF_FFFF_FFFF_FFFF

# Make the cells of a range from the forms.
fill : Cells, List(Shape.Point), List(Shape.Ring), List(Shape.Form), Span -> Cells
fill = |c, points, rings, forms, range| {
	wide = range.i1 - range.i0 + 1
	high = range.j1 - range.j0 + 1
	var $found = { heads: List.repeat(end_of_chain, wide * high), tails: List.repeat(end_of_chain, wide * high), entries: [], sides: [] }
	var $shape = forms.len()
	while $shape > 0 {
		$shape = $shape - 1
		form = forms.get($shape) ?? { ring: 0, rings: 0, owner: Shape.none, x0: 1, z0: 1, x1: 0, z1: 0 }
		if form.x0 <= form.x1 {
			$found = add_form($found, c, points, rings, form, $shape.to_u32_wrap(), range)
		}
	}
	emit(c, forms, $found, range)
}

Side : { cell : U64, a : U32, b : U32 }

Crossing : { row : U64, x : I64, sign : I32 }

# The cells that a form covers or has sides in.
add_form : Found, Cells, List(Shape.Point), List(Shape.Ring), Shape.Form, U32, Span -> Found
add_form = |found, c, points, rings, form, shape, range| {
	i0 = column(c, form.x0.to_i64() - 1).max(range.i0)
	i1 = column(c, form.x1.to_i64()).min(range.i1)
	j0 = column(c, form.z0.to_i64() - 1).max(range.j0)
	j1 = column(c, form.z1.to_i64()).min(range.j1)
	if i0 > i1 or j0 > j1 {
		return found
	}
	var $sides = []
	var $crossings = []
	for r in form.ring.to_u64()..<form.ring.to_u64() + form.rings.to_u64() {
		ring = rings.get(r) ?? { first: 0, count: 0 }
		for k in 0.U32..<ring.count {
			a = ring.first + k
			b = ring.first + (if (k + 1 == ring.count) 0 else k + 1)
			from = points.get(a.to_u64()) ?? { x: 0, z: 0 }
			to = points.get(b.to_u64()) ?? { x: 0, z: 0 }
			(ax, az, bx, bz) = (from.x.to_i64(), from.z.to_i64(), to.x.to_i64(), to.z.to_i64())
			(low_z, high_z) = (az.min(bz), az.max(bz))
			first_row = column(c, low_z - 1).max(j0)
			last_row = column(c, high_z).min(j1)
			var $j = first_row
			while $j <= last_row {
				floor = $j.to_i64_wrap() * c.size
				# The part of the side in the row, one unit wider than it is.
				(low_x, high_x) =
					if az == bz {
						(ax.min(bx), ax.max(bx))
					} else {
						p = ax + (floor.max(low_z) - az) * (bx - ax) // (bz - az)
						q = ax + ((floor + c.size).min(high_z) - az) * (bx - ax) // (bz - az)
						(p.min(q) - 1, p.max(q) + 1)
					}
				if column(c, high_x) >= i0 and column(c, low_x - 1) <= i1 {
					var $i = column(c, low_x - 1).max(i0)
					last = column(c, high_x).min(i1)
					while $i <= last {
						$sides = $sides.append({ cell: ($j - j0) * (i1 - i0 + 1) + ($i - i0), a, b })
						$i = $i + 1
					}
				}
				if low_z <= floor and floor < high_z {
					$crossings = $crossings.append({ row: $j, x: ceiling((floor - az) * (bx - ax), bz - az) + ax, sign: if (bz > az) 1 else -1 })
				}
				$j = $j + 1
			}
		}
	}
	# By cell, and by row with the largest x first.
	sides = $sides.sort_with(|p, q| if (p.cell < q.cell) Before else if (p.cell > q.cell) After else Same)
	crossings = $crossings.sort_with(|p, q| if (p.row < q.row or (p.row == q.row and p.x > q.x)) Before else if (p.row == q.row and p.x == q.x) Same else After)
	var $found = found
	var $side = 0.U64
	var $crossing = 0.U64
	for j in j0..=j1 {
		var $winding = 0.I32
		var $i = i1 + 1
		# From the right: the crossings to the right of the corner of each cell add up.
		var $cells = []
		while $i > i0 {
			$i = $i - 1
			x1 = ($i + 1).to_i64_wrap() * c.size
			while (crossings.get($crossing).map_ok(|x| x.row == j and x.x > x1) ?? False) {
				$winding = $winding + (crossings.get($crossing).map_ok(|x| x.sign) ?? 0)
				$crossing = $crossing + 1
			}
			$cells = $cells.append($winding)
		}
		while (crossings.get($crossing).map_ok(|x| x.row == j) ?? False) {
			$crossing = $crossing + 1
		}
		for i in i0..=i1 {
			cell = (j - j0) * (i1 - i0 + 1) + (i - i0)
			winding = $cells.get(i1 - i) ?? 0
			first = $found.sides.len()
			var $count = 0.U64
			while (sides.get($side).map_ok(|s| s.cell == cell) ?? False) {
				s = sides.get($side) ?? { cell: 0, a: 0, b: 0 }
				$found = push_side($found, s.a, s.b)
				$side = $side + 1
				$count = $count + 1
			}
			if $count > 0 or winding != 0 {
				at = (j - range.j0) * (range.i1 - range.i0 + 1) + (i - range.i0)
				$found = push_entry($found, at, { shape, winding, first, count: $count, next: end_of_chain })
			}
		}
	}
	$found
}

push_side : Found, U32, U32 -> Found
push_side = |found, a, b| {
	{ heads, tails, entries, sides } = found
	{ heads, tails, entries, sides: sides.append(a).append(b) }
}

# Add an entry at the low end of the chain of a cell.
push_entry : Found, U64, Entry -> Found
push_entry = |found, cell, entry| {
	{ heads, tails, entries, sides } = found
	number = entries.len()
	tail = tails.get(cell) ?? end_of_chain
	added = entries.append(entry)
	if tail == end_of_chain {
		{ heads: heads.set(cell, number) ?? [], tails: tails.set(cell, number) ?? [], entries: added, sides }
	} else {
		above = added.get(tail) ?? entry
		{ heads, tails: tails.set(cell, number) ?? [], entries: added.set(tail, { ..above, next: number }) ?? [], sides }
	}
}

# The smallest integer not below `a / b`, for `b != 0`.
ceiling : I64, I64 -> I64
ceiling = |a, b| {
	(n, d) = if (b < 0) (-a, -b) else (a, b)
	if (n >= 0) (n + d - 1) // d else -((-n) // d)
}

# Write the cells of a range from what was found in them.
emit : Cells, List(Shape.Form), Found, Span -> Cells
emit = |c, forms, found, range| {
	var $cells = c.cells
	var $blocks = c.blocks
	var $garbage = c.garbage
	var $kept = []
	var $wanted = []
	for j in range.j0..=range.j1 {
		for i in range.i0..=range.i1 {
			local = (j - range.j0) * (range.i1 - range.i0 + 1) + (i - range.i0)
			cell = j * c.n + i
			old = $cells.get(cell) ?? 0
			if old >= block_bit {
				$garbage = $garbage + block_len($blocks, (old - block_bit).to_u64())
			}
			# The entries that an answer can need: all down to the first that surely covers
			# the whole cell, and the owners of those.
			$kept = $kept.clear()
			$wanted = $wanted.clear()
			var $closed = False
			var $next = found.heads.get(local) ?? end_of_chain
			while $next != end_of_chain {
				entry = found.entries.get($next) ?? { shape: 0, winding: 0, first: 0, count: 0, next: end_of_chain }
				$next = entry.next
				if (!$closed or $wanted.contains(entry.shape)) and owners_found(forms, found, local, entry.shape) {
					$kept = $kept.append(entry)
					owner = forms.get(entry.shape.to_u64()).map_ok(|f| f.owner) ?? Shape.none
					if owner != Shape.none {
						$wanted = $wanted.append(owner)
					}
					if !$closed and whole(forms, found, local, entry.shape) {
						$closed = True
					}
				}
			}
			value =
				match $kept.first() {
					Err(_) => 0
					Ok(top) =>
						if whole(forms, found, local, top.shape) {
							top.shape + 1
						} else {
							block_bit + $blocks.len().to_u32_wrap()
						}
				}
			if value >= block_bit {
				$blocks = $blocks.append($kept.len().to_u32_wrap())
				for entry in $kept {
					$blocks = $blocks.append(entry.shape).append(entry.winding.to_u32_wrap()).append(entry.count.to_u32_wrap())
					for k in entry.first..<entry.first + 2 * entry.count {
						$blocks = $blocks.append(found.sides.get(k) ?? 0)
					}
				}
			}
			$cells = $cells.set(cell, value) ?? []
		}
	}
	{ size: c.size, n: c.n, cells: $cells, blocks: $blocks, garbage: $garbage }
}

block_len : List(U32), U64 -> U64
block_len = |blocks, start| {
	var $entries = word(blocks, start)
	var $at = start + 1
	while $entries > 0 {
		$at = $at + 3 + 2 * word(blocks, $at + 2).to_u64()
		$entries = $entries - 1
	}
	$at - start
}

entry_of : Found, U64, U32 -> [Found(Entry), Absent]
entry_of = |found, cell, shape| {
	var $next = found.heads.get(cell) ?? end_of_chain
	while $next != end_of_chain {
		entry = found.entries.get($next) ?? { shape: 0, winding: 0, first: 0, count: 0, next: end_of_chain }
		if entry.shape == shape {
			return Found(entry)
		}
		$next = entry.next
	}
	Absent
}

# Whether each owner of a form reaches the cell. A form whose owner does not is nowhere in it.
owners_found : List(Shape.Form), Found, U64, U32 -> Bool
owners_found = |forms, found, cell, shape| {
	owner = forms.get(shape.to_u64()).map_ok(|f| f.owner) ?? Shape.none
	owner == Shape.none or (entry_of(found, cell, owner) != Absent and owners_found(forms, found, cell, owner))
}

# Whether a form and its owners cover the whole cell, with no side in it.
whole : List(Shape.Form), Found, U64, U32 -> Bool
whole = |forms, found, cell, shape| {
	match entry_of(found, cell, shape) {
		Found(entry) => {
			owner = forms.get(shape.to_u64()).map_ok(|f| f.owner) ?? Shape.none
			entry.count == 0 and (owner == Shape.none or whole(forms, found, cell, owner))
		}
		Absent => False
	}
}
