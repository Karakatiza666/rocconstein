## What each side of a game sees on the ground. A unit adds a disc for its side, and `publish`
## makes the discs of the cells the visible ones. A cell that was in a disc stays explored.
## Nothing hides anything: no hills and no walls.
##
##     sight = Sight.new({ width: 256, height: 256, cell: 2, x: 0, z: 0, sides: 4 })
##     sight2 = sight.disc(side, { x, z, r: 24 }).publish()
##     sight2.sees(side, { x: 30, z: 8 })
##
## The discs since the last `publish` do not have to come in one step: a game can add a quarter
## of its units in each step and publish after the fourth.
##
## The simulation can read `sees` and `explored`: only `+`, `-`, `*`, `/` and `sqrt` of `F32`
## decide which cells a disc has.
Sight :: {
	width : U64,
	height : U64,
	cell : F32,
	x : F32,
	z : F32,
	sides : U32,
	# A bit for each side in each cell.
	visible : List(U8),
	known : List(U8),
	# The discs since the last `publish`.
	coming : List(U8),
}.{
	## A point of the ground.
	Point : { x : F32, z : F32 }

	## The state for a save: plain data.
	Saved : { width : U64, height : U64, cell : F32, x : F32, z : F32, sides : U32, visible : List(U8), known : List(U8), coming : List(U8) }

	## Cells as those of `Grid.square`: `width` x `height` of `cell` metres, the corner of cell
	## (0, 0) at (`x`, `z`). `sides` is 1 to 8.
	new : { width : U32, height : U32, cell : F32, x : F32, z : F32, sides : U32 } -> Sight
	new = |spec| {
		n = spec.width.to_u64() * spec.height.to_u64()
		if n == 0 or n > 4194304 or !(spec.cell > 0) or spec.sides == 0 or spec.sides > 8 {
			crash "navgrid: Sight.new needs cells, a cell size above 0 and 1 to 8 sides"
		}
		{
			width: spec.width.to_u64(),
			height: spec.height.to_u64(),
			cell: spec.cell,
			x: spec.x,
			z: spec.z,
			sides: spec.sides,
			visible: List.repeat(0, n),
			known: List.repeat(0, n),
			coming: List.repeat(0, n),
		}
	}

	## The cells whose centre is at most `r` metres from (`x`, `z`), and the cell of the point.
	## They are visible and explored from the next `publish` on.
	disc : Sight, U32, { x : F32, z : F32, r : F32 } -> Sight
	disc = |sight, side, at| {
		bit = bit_of(sight, side)
		{ width, height, cell, x, z, sides, visible, known, coming } = sight
		# In cells from the corner of cell (0, 0).
		u = (at.x - x) / cell
		v = (at.z - z) / cell
		r = at.r / cell
		var $coming = coming
		if r >= 0 and u - u == 0 and v - v == 0 {
			var $row = first_centre(v - r, height)
			while $row < height and $row.to_f32() + 0.5 <= v + r {
				dz = $row.to_f32() + 0.5 - v
				half = (r * r - dz * dz).max(0).sqrt()
				start = $row * width
				var $k = start + first_centre(u - half, width)
				end = start + centres_to(u + half, width)
				while $k < end {
					$coming = mark($coming, $k, bit)
					$k = $k + 1
				}
				$row = $row + 1
			}
			if u >= 0 and v >= 0 and u < width.to_f32() and v < height.to_f32() {
				$coming = mark($coming, v.to_u64_wrap() * width + u.to_u64_wrap(), bit)
			}
		}
		{ width, height, cell, x, z, sides, visible, known, coming: $coming }
	}

	## Make the discs since the last `publish` the visible cells.
	publish : Sight -> Sight
	publish = |sight| {
		{ width, height, cell, x, z, sides, visible, known, coming } = sight
		var $known = known
		var $k = 0.U64
		n = width * height
		while $k < n {
			$known = mark($known, $k, coming.get($k) ?? 0)
			$k = $k + 1
		}
		# The list of the old visible cells becomes that of the next discs.
		{ width, height, cell, x, z, sides, visible: coming, known: $known, coming: visible.map(|_| 0) }
	}

	## Whether a side sees the cell of a point. A point outside of the cells is not seen.
	sees : Sight, U32, Sight.Point -> Bool
	sees = |sight, side, at| has(sight, sight.visible, side, at)

	## Whether the cell of a point was ever in a disc of the side.
	explored : Sight, U32, Sight.Point -> Bool
	explored = |sight, side, at| has(sight, sight.known, side, at)

	## One byte for each cell, rows of x one after the other in z: 0 for a cell that the side
	## never saw, 128 for an explored one and 255 for a visible one. `Stage.veil` takes them.
	bytes : Sight, U32 -> List(U8)
	bytes = |sight, side| Sight.fade(sight, List.repeat(0, sight.width * sight.height), side, 255)

	## Move each byte of `shown` by at most `step` toward that of `bytes`, so that the edge of
	## the veil does not jump. It is for the picture, and `shown` changes in place. `shown` of
	## another length is returned as it is.
	fade : Sight, List(U8), U32, U8 -> List(U8)
	fade = |sight, shown, side, step| {
		bit = bit_of(sight, side)
		var $shown = shown
		n = sight.width * sight.height
		var $k = if (shown.len() == n) 0.U64 else n
		while $k < n {
			goal =
				if (sight.visible.get($k) ?? 0).bitwise_and(bit) != 0 {
					255.U8
				} else if (sight.known.get($k) ?? 0).bitwise_and(bit) != 0 {
					128
				} else {
					0
				}
			now = $shown.get($k) ?? 0
			if now != goal {
				next = if (now < goal) now + (goal - now).min(step) else now - (now - goal).min(step)
				$shown = $shown.set($k, next) ?? []
			}
			$k = $k + 1
		}
		$shown
	}

	## The state for a save, also between two `publish`.
	saved : Sight -> Sight.Saved
	saved = |sight| {
		{ width, height, cell, x, z, sides, visible, known, coming } = sight
		{ width, height, cell, x, z, sides, visible, known, coming }
	}

	## The `Sight` of a save.
	restored : Sight.Saved -> Try(Sight, [BadSave])
	restored = |data| {
		{ width, height, cell, x, z, sides, visible, known, coming } = data
		fits = |list| list.len() == width * height
		if width == 0 or width > 4194304 or height == 0 or height > 4194304 or !(cell > 0) or sides == 0 or sides > 8 or !fits(visible) or !fits(known) or !fits(coming) {
			Err(BadSave)
		} else {
			Ok({ width, height, cell, x, z, sides, visible, known, coming })
		}
	}
}

bit_of : Sight, U32 -> U8
bit_of = |sight, side| {
	if side >= sight.sides {
		crash "navgrid: a side of Sight is not below sides"
	}
	1.U8.shl_wrap(side.to_u8_wrap())
}

has : Sight, List(U8), U32, Sight.Point -> Bool
has = |sight, cells, side, at| {
	bit = bit_of(sight, side)
	{ width, height, cell, x, z, .. } = sight
	u = (at.x - x) / cell
	v = (at.z - z) / cell
	u >= 0 and v >= 0 and u < width.to_f32() and v < height.to_f32()
		and (cells.get(v.to_u64_wrap() * width + u.to_u64_wrap()) ?? 0).bitwise_and(bit) != 0
}

# The first of `n` cells whose centre, at the cell's number plus 0.5, is not below `from`.
first_centre : F32, U64 -> U64
first_centre = |from, n| {
	low = (from - 0.5).max(0).min(n.to_f32())
	whole = low.to_u64_wrap()
	if (whole.to_f32() < low) whole + 1 else whole
}

# The number of the first cells whose centre is at most `to`.
centres_to : F32, U64 -> U64
centres_to = |to, n| (to + 0.5).max(0).min(n.to_f32()).to_u64_wrap()

mark : List(U8), U64, U8 -> List(U8)
mark = |cells, k, bit| cells.set(k, (cells.get(k) ?? 0).bitwise_or(bit)) ?? []

# 8 x 8 cells of 1 m, corner at (0, 0), 2 sides.
field : Sight
field = Sight.new({ width: 8, height: 8, cell: 1, x: 0, z: 0, sides: 2 })

# The cells that a side sees, as rows of text.
picture : Sight, U32 -> List(Str)
picture = |sight, side|
	[0.U64, 1, 2, 3, 4, 5, 6, 7].map(
		|row|
			[0.U64, 1, 2, 3, 4, 5, 6, 7].fold(
				"",
				|text, i| {
					at = { x: i.to_f32() + 0.5, z: row.to_f32() + 0.5 }
					Str.concat(text, if (sight.sees(side, at)) "#" else if (sight.explored(side, at)) "+" else ".")
				},
			),
	)

# A disc has the cells whose centre is within the radius. It is seen after `publish`.
expect {
	added = field.disc(0, { x: 3.5, z: 3.5, r: 2 })
	!added.explored(0, { x: 3.5, z: 1.5 }) and !added.sees(0, { x: 3.5, z: 3.5 })
		and picture(added.publish(), 0) == ["........", "...#....", "..###...", ".#####..", "..###...", "...#....", "........", "........"]
}

# The next `publish` has only the new discs, and the old cells stay explored. Sides are apart.
expect {
	moved = field.disc(0, { x: 1.5, z: 1.5, r: 1 }).publish().disc(0, { x: 5.5, z: 1.5, r: 1 }).disc(1, { x: 1.5, z: 6.5, r: 1 }).publish()
	picture(moved, 0) == [".+..." |> Str.concat("#.."), "+++.###.", ".+...#..", "........", "........", "........", "........", "........"]
		and picture(moved, 1) == ["........", "........", "........", "........", "........", ".#......", "###.....", ".#......"]
}

# A `publish` with no discs before it leaves no cell visible, also after several.
expect {
	gone = field.disc(0, { x: 1.5, z: 1.5, r: 1 }).publish().disc(0, { x: 5.5, z: 1.5, r: 1 }).publish().publish()
	!gone.sees(0, { x: 1.5, z: 1.5 }) and !gone.sees(0, { x: 5.5, z: 1.5 }) and gone.explored(0, { x: 1.5, z: 1.5 })
}

# A disc of no radius has the cell of its point. One outside of the cells has the part inside,
# and one with no number has nothing.
expect {
	point = field.disc(0, { x: 7.9, z: 7.1, r: 0 }).publish()
	outside = field.disc(0, { x: -1.5, z: 0.5, r: 2 }).publish()
	nothing = field.disc(0, { x: 3, z: 3, r: -1 }).disc(0, { x: 0.F32 / 0.F32, z: 3, r: 2 }).disc(0, { x: 100, z: 100, r: 5 }).publish()
	point.sees(0, { x: 7.5, z: 7.5 }) and !point.sees(0, { x: 6.5, z: 7.5 })
		and outside.sees(0, { x: 0.5, z: 0.5 }) and !outside.sees(0, { x: 1.5, z: 0.5 })
		and picture(nothing, 0) == List.repeat("........", 8)
}

# A point outside of the cells is not seen, also right beside them.
expect {
	all = field.disc(0, { x: 4, z: 4, r: 20 }).publish()
	all.sees(0, { x: 7.99, z: 7.99 }) and !all.sees(0, { x: 8, z: 1 }) and !all.sees(0, { x: 1, z: 8 })
		and !all.sees(0, { x: -0.01, z: 1 }) and !all.sees(0, { x: 1, z: -0.01 })
}

# The grid can be away from the origin, with larger cells.
expect {
	wide = Sight.new({ width: 4, height: 2, cell: 10, x: 100, z: -20, sides: 1 }).disc(0, { x: 135, z: -5, r: 10 }).publish()
	wide.sees(0, { x: 139, z: -1 }) and wide.sees(0, { x: 121, z: -5 }) and wide.sees(0, { x: 135, z: -15 })
		and !wide.sees(0, { x: 115, z: -5 }) and !wide.sees(0, { x: 125, z: -15 })
}

# The bytes of a side, and the steps toward them.
expect {
	two = Sight.new({ width: 3, height: 1, cell: 1, x: 0, z: 0, sides: 8 }).disc(7, { x: 0.5, z: 0.5, r: 0 }).publish().disc(7, { x: 1.5, z: 0.5, r: 0 }).publish()
	first = two.fade([0, 0, 200], 7, 100)
	two.bytes(7) == [128, 255, 0] and two.bytes(0) == [0, 0, 0]
		and first == [100, 100, 100] and two.fade(first, 7, 100) == [128, 200, 0]
		and two.fade([1, 2], 7, 100) == [1, 2]
}

# A loaded sight goes on as the saved one does, also between two `publish`. Data that does not
# fit is refused.
expect {
	half = field.disc(0, { x: 2, z: 2, r: 2 }).publish().disc(1, { x: 5, z: 5, r: 2 })
	data = half.saved()
	match Sight.restored(data) {
		Ok(loaded) => {
			a = loaded.disc(0, { x: 6, z: 2, r: 1 }).publish()
			b = half.disc(0, { x: 6, z: 2, r: 1 }).publish()
			a.saved() == b.saved()
		}
		Err(_) => Bool.False
	}
		and Sight.restored({ ..data, known: [] }).is_err()
		and Sight.restored({ ..data, visible: [] }).is_err()
		and Sight.restored({ ..data, coming: [] }).is_err()
		and Sight.restored({ ..data, sides: 9 }).is_err()
		and Sight.restored({ ..data, cell: 0 }).is_err()
}
