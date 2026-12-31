import Ranks

## Who takes which place of a shape. The desk keeps its lists, so a game with one desk in its
## world gives a squad a new shape in each step without a new list.
##
## ```roc
## desk1 = men_of(squad).fold(desk.clear(), |d, man| d.stand({ x: man.x, z: man.z }))
## desk2 = desk1.assign(shape, pose)
## number = desk2.number(0)            # of the first man
## ```
Desk :: { units : List(Placed), slots : List(Placed), numbers : List(U32) }.{

	## With room for the units of one squad. More units make the lists grow.
	new : U64 -> Desk
	new = |room| { units: List.with_capacity(room), slots: List.with_capacity(room), numbers: List.with_capacity(room) }

	## Start with another squad.
	clear : Desk -> Desk
	clear = |{ units, slots, numbers }| { units: units.clear(), slots: slots.clear(), numbers: numbers.clear() }

	## One more unit, and where it stands.
	stand : Desk, Ranks.Point -> Desk
	stand = |{ units, slots, numbers }, at| {
		of = units.len()
		{ units: units.append({ ahead: at.z, right: at.x, of }), slots, numbers: numbers.append(0) }
	}

	## The numbers for these units, so that they take up `shape` at `pose` with few paths that
	## cross: the front rank goes to those in front, and in a rank the left goes left. Call it
	## once after the last `stand`, when the shape or the facing changes.
	assign : Desk, Ranks.Shape, Ranks.Pose -> Desk
	assign = |{ units, slots, numbers }, shape, pose| {
		count = units.len()
		var $units = units
		var $slots = slots
		var $i = 0.U64
		while $i < count {
			at = $units.get($i) ?? nobody
			x = at.right - pose.x
			z = at.ahead - pose.z
			$units = $units.set($i, { ahead: x * pose.dx + z * pose.dz, right: z * pose.dx - x * pose.dz, of: $i }) ?? []
			# With the look along +z, right is -x.
			seat = Ranks.slot(shape, $i.to_u32_wrap(), { x: 0, z: 0, dx: 0, dz: 1 })
			$slots = $slots.append({ ahead: seat.z, right: 0 - seat.x, of: $i })
			$i = $i + 1
		}
		$units = sorted($units, 0, count, front_first)
		$slots = sorted($slots, 0, count, front_first)
		half = match shape {
			Block(s) => s.rank / 2
			Square(s) => s.rank / 2
		}
		var $numbers = numbers
		var $from = 0.U64
		while $from < count {
			front = ($slots.get($from) ?? nobody).ahead
			var $end = $from + 1
			while $end < count and ($slots.get($end) ?? nobody).ahead > front - half {
				$end = $end + 1
			}
			$units = sorted($units, $from, $end, left_first)
			$slots = sorted($slots, $from, $end, left_first)
			while $from < $end {
				$numbers = $numbers.set(($units.get($from) ?? nobody).of, ($slots.get($from) ?? nobody).of.to_u32_wrap()) ?? []
				$from = $from + 1
			}
		}
		{ units: $units, slots: $slots, numbers: $numbers }
	}

	## The number of unit `i`, in the order of `stand`.
	number : Desk, U64 -> U32
	number = |desk, i| desk.numbers.get(i) ?? 0
}

Placed : { ahead : F32, right : F32, of : U64 }

nobody : Placed
nobody = { ahead: 0, right: 0, of: 0 }

front_first : Placed, Placed -> Bool
front_first = |a, b| a.ahead > b.ahead or (a.ahead == b.ahead and left_first(a, b))

left_first : Placed, Placed -> Bool
left_first = |a, b| a.right < b.right or (a.right == b.right and a.of < b.of)

# The rows from `start` to `end` in order, in place: a shell sort, for a few hundred rows.
sorted : List(Placed), U64, U64, (Placed, Placed -> Bool) -> List(Placed)
sorted = |rows, start, end, before| {
	var $rows = rows
	for gap in gaps {
		var $i = start + gap
		while $i < end {
			row = $rows.get($i) ?? nobody
			var $k = $i
			while $k >= start + gap and before(row, $rows.get($k - gap) ?? nobody) {
				$rows = $rows.set($k, $rows.get($k - gap) ?? nobody) ?? []
				$k = $k - gap
			}
			$rows = $rows.set($k, row) ?? []
			$i = $i + 1
		}
	}
	$rows
}

gaps : List(U64)
gaps = [701, 301, 132, 57, 23, 10, 4, 1]

# ------------------------------------------------------------ tests

block : Ranks.Shape
block = Block({ files: 3, ranks: 2, file: 2, rank: 4 })

north : Ranks.Pose
north = { x: 10, z: 20, dx: 0, dz: 1 }

numbers_of : Ranks.Shape, Ranks.Pose, List(Ranks.Point) -> List(U32)
numbers_of = |shape, pose, places| {
	desk = places.fold(Desk.new(2).stand({ x: 99, z: 99 }).clear(), Desk.stand).assign(shape, pose)
	places.map_with_index(|_, i| desk.number(i))
}

# Units that stand as the shape already keep their places; turned around, the file order flips.
expect {
	places = [0, 1, 2, 3, 4, 5].map(|n| Ranks.slot(block, n, north))
	back = { ..north, dz: -1.F32 }
	mixed = [2, 1, 0, 5, 3, 4].map(|n| Ranks.slot(block, n, north))
	numbers_of(block, north, places) == [0, 1, 2, 3, 4, 5] and numbers_of(block, back, places) == [5, 4, 3, 2, 1, 0]
		and numbers_of(block, north, mixed) == [2, 1, 0, 5, 3, 4]
}

# In a rank the left takes the left place, also when the units do not stand level.
expect {
	places = [{ x: 12, z: 22.1 }, { x: 10, z: 22.3 }, { x: 8, z: 22.2 }, { x: 12, z: 18 }, { x: 10, z: 18 }, { x: 8, z: 18 }]
	numbers_of(block, north, places) == [0, 1, 2, 3, 4, 5]
}

# Each unit gets its own number, also in a square and with more units than places.
expect {
	square : Ranks.Shape
	square = Square({ files: 4, ranks: 2, file: 1, rank: 1.5 })
	places = List.repeat({}, 40).map_with_index(|_, n| { x: (n * 7 % 13).to_f32(), z: (n * 5 % 11).to_f32() })
	[block, square].all(|shape| {
		numbers = numbers_of(shape, { x: 2, z: 3, dx: 1, dz: 0 }, places)
		Ranks.free(numbers, 2) == [40, 41] and numbers.len() == 40
	})
}

# The sort of a part leaves the rest alone, and it gives the order of `sort_with`.
expect {
	rows = List.repeat({}, 300).map_with_index(|_, n| { ahead: (n * 7919 % 101).to_f32(), right: (n * 31 % 17).to_f32(), of: n })
	part = sorted(rows, 20, 290, front_first)
	want = rows.sublist({ start: 20, len: 270 }).sort_with(|a, b| if (front_first(a, b)) Before else if (front_first(b, a)) After else Same)
	of = |list| list.map(|r| r.of)
	of(part.sublist({ start: 20, len: 270 })) == of(want) and of(part.take_first(20)) == of(rows.take_first(20)) and of(part.drop_first(290)) == of(rows.drop_first(290))
}
