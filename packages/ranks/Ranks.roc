import navgrid.Flows
import navgrid.Grid

## Formations on the ground (x and z, in metres). A squad has a pose: its middle and the unit
## vector (`dx`, `dz`) that it faces. A shape gives the place of each number relative to that
## pose. In each step the game moves the pose along a field of `navgrid`, then each unit toward its
## place:
##
##     pose2 = Ranks.march(pose, { way, to: goal, speed, turn: 2, dt })
##     to = Ranks.fit(grid, pose2, Ranks.slot(shape, unit.number, pose2))
##     at = Ranks.steer(grid, { at: unit.at, to, push, way: flows.way(grid, route, unit.at), speed: 4.5, dt })
##
## `steer` never moves a unit into a wall. Only `+`, `-`, `*`, `/` and `sqrt` of `F32` are
## used, so the positions have the same bits on every target.
Ranks :: [].{
	Point : Grid.Point

	## A middle and the unit vector that is ahead.
	Pose : { x : F32, z : F32, dx : F32, dz : F32 }

	## `files` units side by side in `ranks` ranks, `file` metres from one to the next and `rank`
	## metres from one rank to the next. A square has four sides of that size around a hole, each
	## facing out: it has `4 * files * ranks` places.
	Shape : [
		Block({ files : U32, ranks : U32, file : F32, rank : F32 }),
		Square({ files : U32, ranks : U32, file : F32, rank : F32 }),
	]

	## The number of places. Numbers above it stand in more ranks behind a block, and inside of a
	## square.
	size : Ranks.Shape -> U32
	size = |shape| match shape {
		Block(s) => s.files * s.ranks
		Square(s) => 4 * s.files * s.ranks
	}

	## The place of `number`. Number 0 is on the left of the front rank of a block, number
	## `files` behind it. A square fills its outer rank first: front, right, back, left.
	slot : Ranks.Shape, U32, Ranks.Pose -> Ranks.Point
	slot = |shape, number, pose| {
		at = local(shape, number)
		# Right of (dx, dz) is (-dz, dx).
		{ x: pose.x + at.ahead * pose.dx - at.right * pose.dz, z: pose.z + at.ahead * pose.dz + at.right * pose.dx }
	}

	## The unit vector that the unit of `number` faces when it stands.
	facing : Ranks.Shape, U32, Ranks.Pose -> Ranks.Point
	facing = |shape, number, pose| match shape {
		Block(_) => { x: pose.dx, z: pose.dz }
		Square(s) => match side_of(s.files, number) {
			0 => { x: pose.dx, z: pose.dz }
			1 => { x: -pose.dz, z: pose.dx }
			2 => { x: -pose.dx, z: -pose.dz }
			_ => { x: pose.dz, z: -pose.dx }
		}
	}

	## The pose of a squad after `dt` seconds: it goes along `way`, the answer of `Flows.way` at
	## its middle, and straight to `to` when that is `Near`. Give `Near` yourself when
	## `grid.open` says that the line is free. It turns toward where it goes, by about `turn`
	## radians a second.
	march : Ranks.Pose, { way : Flows.Way, to : Ranks.Point, speed : F32, turn : F32, dt : F32 } -> Ranks.Pose
	march = |pose, { way, to, speed, turn, dt }| {
		step = speed * dt
		to_x = to.x - pose.x
		to_z = to.z - pose.z
		left = (to_x * to_x + to_z * to_z).sqrt()
		match way {
			Go(dir) => turned({ ..pose, x: pose.x + dir.x * step, z: pose.z + dir.z * step }, dir, turn * dt)
			Near => if left <= step or left == 0 {
				{ ..pose, x: to.x, z: to.z }
			} else {
				dir = { x: to_x / left, z: to_z / left }
				turned({ ..pose, x: pose.x + dir.x * step, z: pose.z + dir.z * step }, dir, turn * dt)
			}
			_ => pose
		}
	}

	## The pose after `dt` seconds of a squad that goes straight to `to` and turns to `look`, a unit
	## vector, on the way: a step to the side or back, for which a line does not wheel.
	shift : Ranks.Pose, { to : Ranks.Point, look : Ranks.Point, speed : F32, turn : F32, dt : F32 } -> Ranks.Pose
	shift = |pose, { to, look, speed, turn, dt }| {
		(x, z) = (to.x - pose.x, to.z - pose.z)
		left = (x * x + z * z).sqrt()
		part = if (left <= speed * dt) 1 else speed * dt / left
		at = if (part == 1) to else { x: pose.x + x * part, z: pose.z + z * part }
		turned({ ..pose, x: at.x, z: at.z }, look, turn * dt)
	}

	## The speed of a squad when `behind` of its `count` units are not at their places: slower, at
	## least a quarter, so that they can follow.
	pace : F32, U32, U32 -> F32
	pace = |speed, behind, count|
		if (count == 0) speed else speed * (1 - behind.to_f32() / count.to_f32()).max(0.25)

	## `place`, or, when it is in a wall, a point on the line from it to the middle of the squad
	## that is not. A unit behind a wall from its place finds it with the field, so only a place
	## in a wall needs this.
	fit : Grid, Ranks.Pose, Ranks.Point -> Ranks.Point
	fit = |grid, middle, place| {
		var $part = 1.F32
		while $part > 0 {
			at = { x: middle.x + (place.x - middle.x) * $part, z: middle.z + (place.z - middle.z) * $part }
			if grid.cost(at) != Grid.wall {
				return at
			}
			$part = $part - 0.25
		}
		{ x: middle.x, z: middle.z }
	}

	## The place of a unit after `dt` seconds. It walks straight to `to` when the line is free,
	## and else along `way`: the answer of `Flows.way` at `at` for the route of its squad, or
	## of `Flows.lead` for a unit with a goal of its own.
	## `push` is `Near.push3`, which keeps it apart from the others. It goes at most `speed`, and
	## it slides along a wall that it would walk into.
	steer : Grid, { at : Ranks.Point, to : Ranks.Point, push : Ranks.Point, way : Flows.Way, speed : F32, dt : F32 } -> Ranks.Point
	steer = |grid, { at, to, push, way, speed, dt }| {
		step = speed * dt
		if grid.cost(at) == Grid.wall {
			# A wall was built where the unit stands: the field leads it out.
			return match way {
				Go(dir) => { x: at.x + dir.x * step, z: at.z + dir.z * step }
				_ => at
			}
		}
		to_x = to.x - at.x
		to_z = to.z - at.z
		left = (to_x * to_x + to_z * to_z).sqrt()
		straight = if (left <= step) { x: to_x, z: to_z } else { x: to_x / left * step, z: to_z / left * step }
		want = if grid.open(at, to) {
			straight
		} else {
			match way {
				Go(dir) => { x: dir.x * step, z: dir.z * step }
				_ => straight
			}
		}
		off = bent(want, push, step)
		moved = (off.x * off.x + off.z * off.z).sqrt()
		scale = if (moved > step) step / moved else 1
		move_x = off.x * scale
		move_z = off.z * scale
		next = { x: at.x + move_x, z: at.z + move_z }
		if grid.open(at, next) {
			next
		} else if grid.open(at, { x: next.x, z: at.z }) {
			{ x: next.x, z: at.z }
		} else if grid.open(at, { x: at.x, z: next.z }) {
			{ x: at.x, z: next.z }
		} else {
			at
		}
	}

	## The part of its speed at which a squad goes over the ground under it, so that it keeps
	## its ranks. The paces (`Grid.pace`) are read at 9 places: front, middle and back, at both
	## wings and between, `wide` metres to each side of the pose and `deep` metres ahead and
	## behind. Walls are left out. It is the mean, but at most `reserve` times the slowest of
	## them: a unit at that place can go no faster than its own pace.
	##
	## `reserve` is how many times faster than the squad a unit may go, less a margin with
	## which a late unit catches up. With units 1.6 times as fast as the squad take 1.2. March
	## the squad at its speed times `under`, and each unit at its own pace:
	##
	##     under = Ranks.under(grid, pose, { wide, deep, reserve: 1.2 }, class)
	##     pose2 = Ranks.march(pose, { way, to: goal, speed: speed * under, turn: 2, dt })
	under : Grid, Ranks.Pose, { wide : F32, deep : F32, reserve : F32 }, U32 -> F32
	under = |grid, pose, half, class| {
		var $sum = 0.F32
		var $places = 0.F32
		var $least = 1000000.F32
		var $i = 0.U32
		while $i < 9 {
			side = (($i % 3).to_f32() - 1) * half.wide
			ahead = (($i // 3).to_f32() - 1) * half.deep
			at = { x: pose.x + ahead * pose.dx - side * pose.dz, z: pose.z + ahead * pose.dz + side * pose.dx }
			if grid.cost(at) != Grid.wall {
				here = grid.pace(at, class)
				$sum = $sum + here
				$least = $least.min(here)
				$places = $places + 1
			}
			$i = $i + 1
		}
		if ($places == 0) 1 else ($sum / $places).min($least * half.reserve)
	}

	## The numbers after some units fell: each gap in a file goes to the units behind it, so the
	## front ranks stay full. `numbers` are those of the units that are left, in any order, and
	## the answer is in the same order. It allocates.
	close : Ranks.Shape, List(U32) -> List(U32)
	close = |shape, numbers| {
		files = file_step(shape)
		if files == 0 {
			return numbers
		}
		order = indexed(numbers).sort_with(|a, b| if (a.number < b.number) Before else if (a.number > b.number) After else Same)
		var $depth = List.repeat(0.U32, files.to_u64())
		var $out = numbers
		for unit in order {
			file = unit.number % files
			depth = $depth.get(file.to_u64()) ?? 0
			$out = $out.set(unit.of, file + files * depth) ?? []
			$depth = $depth.set(file.to_u64(), depth + 1) ?? []
		}
		$out
	}

	## `close` for one unit that fell, in a list of the units by their numbers: `seats` has the unit
	## of number n at `first + n`, for `room` numbers, and `empty` where nobody stands. Each unit
	## behind the gap goes one place forward, and `moved` hears its new number. It changes the list
	## in place and allocates nothing.
	##
	##     (seats, units) = Ranks.step_up(shape, all.seats, { first: 0, room: 100, gap: unit.number, empty: Store.Id.none }, all.units, |units, id, n| units.update(id, |u| { ..u, number: n }))
	step_up : Ranks.Shape, List(s), { first : U64, room : U32, gap : U32, empty : s }, c, (c, s, U32 -> c) -> (List(s), c) where [s.is_eq : s, s -> Bool]
	step_up = |shape, seats, at, c, moved| stepped(seats, at, file_step(shape), c, moved)

	## The smallest square with `ranks` ranks that has room for `count`. Its corners are
	## free, so it holds 4 x `files` x `ranks` units.
	square_for : U32, { ranks : U32, file : F32, rank : F32 } -> Ranks.Shape
	square_for = |count, { ranks, file, rank }| {
		sides = 4 * ranks.max(1)
		Square({ files: ((count + sides - 1) // sides).max(1), ranks: ranks.max(1), file, rank })
	}

	## The first `count` numbers that no unit has, for units that join a squad.
	free : List(U32), U32 -> List(U32)
	free = |numbers, count| {
		taken = numbers.sort_with(|a, b| if (a < b) Before else if (a > b) After else Same)
		var $out = List.with_capacity(count.to_u64())
		var $next = 0.U32
		var $i = 0.U64
		while $out.len() < count.to_u64() {
			match taken.get($i) {
				Ok(n) => if n <= $next {
					if n == $next {
						$next = $next + 1
					}
					$i = $i + 1
				} else {
					$out = $out.append($next)
					$next = $next + 1
				}
				Err(_) => {
					$out = $out.append($next)
					$next = $next + 1
				}
			}
		}
		$out
	}
}

# From a number to the one behind it in its file. In a square, a rank goes around all sides.
file_step : Ranks.Shape -> U32
file_step = |shape| match shape {
	Block(s) => s.files
	Square(s) => 4 * s.files
}

# A shape with no files has nobody behind a gap.
stepped : List(s), { first : U64, room : U32, gap : U32, empty : s }, U32, c, (c, s, U32 -> c) -> (List(s), c) where [s.is_eq : s, s -> Bool]
stepped = |seats, { first, room, gap, empty }, files, c, moved| {
	behind = gap + files
	next = if (files > 0 and behind < room) (seats.get(first + behind.to_u64()) ?? empty) else empty
	seats1 = seats.set(first + gap.to_u64(), next) ?? []
	if (next == empty) (seats1, c) else stepped(seats1, { first, room, gap: behind, empty }, files, moved(c, next, gap), moved)
}

# How much a unit gives way to the others, as a multiple of its step, and the share of its step
# that it goes toward its place whatever they do. With no such share, units that wait for each
# other stand for ever: the last of a squad could not pass those that are at their places.
give_way : F32
give_way = 2

least_ahead : F32
least_ahead = 0.25

# The step `want` of a unit, bent by the push of the units around it.
bent : Ranks.Point, Ranks.Point, F32 -> Ranks.Point
bent = |want, push, step| {
	pushed = (push.x * push.x + push.z * push.z).sqrt()
	share = if (pushed > 1) step * give_way / pushed else step * give_way
	x = want.x + push.x * share
	z = want.z + push.z * share
	wanted = (want.x * want.x + want.z * want.z).sqrt()
	if !(wanted > 0) {
		return { x, z }
	}
	along = (x * want.x + z * want.z) / wanted
	missing = (wanted * least_ahead - along).max(0) / wanted
	{ x: x + want.x * missing, z: z + want.z * missing }
}

# The place of a number in the frame of the pose: metres ahead and to the right.
local : Ranks.Shape, U32 -> { ahead : F32, right : F32 }
local = |shape, number| match shape {
	Block({ files, ranks, file, rank }) => {
		wide = files.max(1)
		{
			ahead: ((ranks.to_f32() - 1) / 2 - (number / wide).to_f32()) * rank,
			right: ((number % wide).to_f32() - (wide.to_f32() - 1) / 2) * file,
		}
	}
	Square({ files, ranks, file, rank }) => {
		wide = files.max(1)
		# The inner rank of a side is as far from the middle as half of its width.
		out = wide.to_f32() * file / 2 + (ranks.to_f32() - 1 - (number / (4 * wide)).to_f32()) * rank
		along = ((number % wide).to_f32() - (wide.to_f32() - 1) / 2) * file
		match side_of(wide, number) {
			0 => { ahead: out, right: along }
			1 => { ahead: -along, right: out }
			2 => { ahead: -out, right: -along }
			_ => { ahead: along, right: -out }
		}
	}
}

side_of : U32, U32 -> U32
side_of = |files, number| number % (4 * files.max(1)) / files.max(1)

# The pose turned toward `dir`, a unit vector, by about `angle`.
turned : Ranks.Pose, Ranks.Point, F32 -> Ranks.Pose
turned = |pose, dir, angle| {
	# The way to the opposite side goes through no point of length 0.
	toward = if (pose.dx * dir.x + pose.dz * dir.z < -0.9) { x: -pose.dz, z: pose.dx } else dir
	share = angle.min(1)
	x = pose.dx + (toward.x - pose.dx) * share
	z = pose.dz + (toward.z - pose.dz) * share
	length = (x * x + z * z).sqrt()
	if (length > 0) { ..pose, dx: x / length, dz: z / length } else pose
}

indexed : List(U32) -> List({ number : U32, of : U64 })
indexed = |numbers| numbers.map_with_index(|number, of| { number, of })

# ------------------------------------------------------------ tests

north : Ranks.Pose
north = { x: 10, z: 20, dx: 0, dz: 1 }

east : Ranks.Pose
east = { x: 10, z: 20, dx: 1, dz: 0 }

block : Ranks.Shape
block = Block({ files: 3, ranks: 2, file: 2, rank: 4 })

# The places of a block, and the same block turned.
expect {
	[0, 1, 2, 3].map(|n| Ranks.slot(block, n, north)) == [{ x: 12, z: 22 }, { x: 10, z: 22 }, { x: 8, z: 22 }, { x: 12, z: 18 }]
		and Ranks.slot(block, 0, east) == { x: 12, z: 18 } and Ranks.size(block) == 6 and Ranks.slot(block, 6, north).z == 14
}

# A square: four sides face out, the outer rank first, and no two places at one point.
expect {
	square : Ranks.Shape
	square = Square({ files: 3, ranks: 2, file: 1, rank: 1 })
	places = count_up(24).map(|n| Ranks.slot(square, n, north))
	apart = places.all(|a| places.keep_if(|b| (a.x - b.x).abs() < 0.5 and (a.z - b.z).abs() < 0.5).len() == 1)
	outward = count_up(24).all(|n| {
		at = Ranks.slot(square, n, north)
		f = Ranks.facing(square, n, north)
		(at.x - north.x) * f.x + (at.z - north.z) * f.z > 1
	})
	Ranks.size(square) == 24 and apart and outward and places.get(1) == Ok({ x: 10, z: 22.5 }) and places.get(13) == Ok({ x: 10, z: 21.5 })
		and places.get(4) == Ok({ x: 7.5, z: 20 })
}

count_up : U32 -> List(U32)
count_up = |n| {
	var $l = []
	var $i = 0.U32
	while $i < n {
		$l = $l.append($i)
		$i = $i + 1
	}
	$l
}

# `shift` goes to the side with the look of the order, and stops at its point.
expect {
	side = Ranks.shift(north, { to: { x: 30, z: 20 }, look: { x: 0, z: 1 }, speed: 2, turn: 1, dt: 1 })
	turns = Ranks.shift(north, { to: { x: 30, z: 20 }, look: { x: 1, z: 0 }, speed: 2, turn: 4, dt: 1 })
	end = Ranks.shift(north, { to: { x: 11, z: 20 }, look: { x: 0, z: 1 }, speed: 2, turn: 1, dt: 1 })
	stays = Ranks.shift(north, { to: { x: 10, z: 20 }, look: { x: 0, z: 1 }, speed: 2, turn: 1, dt: 1 })
	side == { x: 12, z: 20, dx: 0, dz: 1 } and turns == { x: 12, z: 20, dx: 1, dz: 0 } and end == { x: 11, z: 20, dx: 0, dz: 1 } and stays == north
}

# A squad walks along the way, ends at its goal, and turns at its rate, also to the opposite side.
expect {
	go = Ranks.march(north, { way: Go({ x: 1, z: 0 }), to: { x: 30, z: 20 }, speed: 2, turn: 0.5, dt: 1 })
	end = Ranks.march(north, { way: Near, to: { x: 11, z: 20 }, speed: 2, turn: 4, dt: 1 })
	near = Ranks.march(north, { way: Near, to: { x: 10, z: 30 }, speed: 2, turn: 4, dt: 1 })
	back = Ranks.march(north, { way: Go({ x: 0, z: -1 }), to: { x: 10, z: 0 }, speed: 2, turn: 1, dt: 1 })
	go.x == 12 and go.z == 20 and go.dx > 0.6 and go.dz > 0.6 and end.x == 11 and end.dz == 1 and near.z == 22
		and back.dx == -1 and back.dz == 0 and Ranks.march(north, { way: Wait, to: { x: 0, z: 0 }, speed: 2, turn: 1, dt: 1 }) == north
}

expect Ranks.pace(4, 0, 10) == 4 and Ranks.pace(4, 5, 10) == 2 and Ranks.pace(4, 10, 10) == 1 and Ranks.pace(4, 0, 0) == 4

# A wall from z = 0 to 8 at x = 8 to 10, with cells of 2 m.
walled : Grid
walled = Grid.square({ width: 10, height: 8, cell: 2, x: 0, z: 0 }).stamp({ x: 4, z: 0, width: 1, height: 4 }, Wall)

# A place in a wall moves toward the middle, one behind a wall stays.
expect {
	middle = { x: 2, z: 2, dx: 1, dz: 0 }
	Ranks.fit(walled, middle, { x: 14, z: 2 }) == { x: 14, z: 2 } and Ranks.fit(walled, middle, { x: 9, z: 2 }) == { x: 7.25, z: 2 }
}

# A unit stops and slides at a wall, keeps its speed, follows the way when the line is not free,
# and leaves a wall that was built on it.
expect {
	walk = |at, to, push, way| Ranks.steer(walled, { at, to, push, way, speed: 2, dt: 1 })
	still = { x: 0, z: 0 }
	walk({ x: 2, z: 2 }, { x: 2.5, z: 2 }, still, Wait) == { x: 2.5, z: 2 }
		and walk({ x: 2, z: 2 }, { x: 2, z: 12 }, still, Wait) == { x: 2, z: 4 }
		and walk({ x: 7, z: 2 }, { x: 14, z: 2 }, still, Wait) == { x: 7, z: 2 }
		and walk({ x: 7, z: 2 }, { x: 14, z: 2 }, still, Go({ x: 0, z: 1 })) == { x: 7, z: 4 }
		and walk({ x: 2, z: 2 }, { x: 2, z: 2 }, { x: 0, z: 9 }, Wait) == { x: 2, z: 4 }
		and walk({ x: 7, z: 2 }, { x: 2, z: 2 }, { x: 9, z: 9 }, Wait).z > 2
		and walk({ x: 9, z: 2 }, { x: 14, z: 2 }, still, Go({ x: -1, z: 0 })) == { x: 7, z: 2 }
		and walk({ x: 7, z: 2 }, { x: 14, z: 9 }, still, Go({ x: 0.5, z: 0.5 })) == { x: 7, z: 3 }
}

# However hard the others push against it, a unit goes a quarter of its step toward its place.
expect Ranks.steer(walled, { at: { x: 2, z: 2 }, to: { x: 6, z: 2 }, push: { x: -9, z: 0 }, way: Wait, speed: 2, dt: 1 }) == { x: 2.5, z: 2 }

# A gap goes to the unit behind it, in the file and only there.
expect Ranks.close(block, [0, 2, 3, 4, 5, 6, 7]) == [0, 2, 3, 1, 5, 6, 4]

expect Ranks.close(Square({ files: 2, ranks: 2, file: 1, rank: 1 }), [9, 2]) == [1, 2]

# The unit of number 1 fell in the second of two squads of 8 seats, three files wide: 4 and 7 go
# forward, and the seats of the first squad stay. A gap in the last rank only gets empty, also when
# another squad has the seats after it.
expect {
	seats = [90, 91, 92, 93, 94, 95, 96, 97, 10, 11, 12, 13, 14, 15, 16, 17]
	up = |shape_, gap| Ranks.step_up(shape_, seats, { first: 8, room: 8, gap, empty: 0.U32 }, [], |all, unit, n| all.append((unit, n)))
	first = seats.take_first(8)
	up(block, 1) == (first.concat([10, 14, 12, 13, 17, 15, 16, 0]), [(14, 1), (17, 4)])
		and up(block, 6) == (first.concat([10, 11, 12, 13, 14, 15, 0, 17]), [])
		and up(Square({ files: 1, ranks: 2, file: 1, rank: 1 }), 3) == (first.concat([10, 11, 12, 17, 14, 15, 16, 0]), [(17, 3)])
		and up(Block({ files: 0, ranks: 0, file: 1, rank: 1 }), 2).1 == []
		and Ranks.step_up(block, seats, { first: 0, room: 8, gap: 6, empty: 0 }, 0.U32, |n, _, _| n + 1).1 == 0
}

# A gap behind another gap: the file is closed as far as somebody stands in it.
expect Ranks.step_up(block, [1, 2, 3, 0, 5, 6, 7], { first: 0, room: 7, gap: 0, empty: 0.U32 }, 0.U32, |n, _, _| n + 1) == ([0, 2, 3, 0, 5, 6, 7], 0)

expect {
	files = |count| match Ranks.square_for(count, { ranks: 2, file: 1, rank: 1 }) {
		Square(s) => s.files
		Block(_) => 0
	}
	[0, 1, 8, 9, 72].map(files) == [1, 1, 1, 2, 9] and Ranks.size(Ranks.square_for(72, { ranks: 2, file: 1, rank: 1 })) == 72
		and Ranks.size(Ranks.square_for(5, { ranks: 0, file: 1, rank: 1 })) == 8
}

expect Ranks.free([0, 1, 4, 1], 4) == [2, 3, 5, 6] and Ranks.free([], 2) == [0, 1]

# 20 x 16 m with cells of 2 m: mud (a quarter of the pace) from x = 10, and a wall from x = 18.
boggy : Grid
boggy = Grid.square({ width: 10, height: 8, cell: 2, x: 0, z: 0 })
	.paint([[100, 50], [25, 25], [0, 0]], |at| if (at.x >= 18) 2 else if (at.x >= 10) 1 else 0)

# The mean of the ground at the 9 places: a squad that looks north has one wing of three in the
# mud, one that looks east its front. Walls are not ground, and each class has its pace.
expect {
	half = { wide: 3, deep: 3, reserve: 100 }
	sideways = { x: 8, z: 8, dx: 0, dz: 1 }
	head_on = { x: 8, z: 8, dx: 1, dz: 0 }
	at_wall = { x: 17, z: 8, dx: 0, dz: 1 }
	Ranks.under(boggy, sideways, half, 0) == 0.75 and Ranks.under(boggy, head_on, half, 0) == 0.75
		and Ranks.under(boggy, sideways, { ..half, wide: 6 }, 1) == 5 / 12
		and Ranks.under(boggy, sideways, { ..half, wide: 1.5, deep: 6 }, 0) == 1
		and Ranks.under(boggy, at_wall, half, 0) == 0.25
		and Ranks.under(boggy, { x: 19, z: 8, dx: 0, dz: 1 }, { ..half, wide: 0, deep: 0 }, 0) == 1
}

# The slowest place bounds it: the wing in the mud goes at 0.25, so a squad with units 1.2
# times as fast goes at 0.3, and one with 4 in reserve at the mean.
expect {
	at = { x: 8, z: 8, dx: 0, dz: 1 }
	under = |reserve| Ranks.under(boggy, at, { wide: 3, deep: 3, reserve }, 0)
	(under(1.2) - 0.3).abs() < 0.001 and under(4) == 0.75 and under(1) == 0.25
}
