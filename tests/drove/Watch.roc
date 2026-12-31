import core.Store
import flocks.Drove
import navgrid.Grid

## Measures the walk of the animals from outside: it only compares places.
Watch :: { marks : List(Watch.Mark), sums : Watch.Sums }.{

	## `x5`, `z5`: the place at the last check, one each 5 s. `stuck`: the checks in a row with no way.
	## `free`: the looks since then, one each second, with free ground toward the goal beside it.
	Mark : { x : F32, z : F32, dx : F32, dz : F32, x5 : F32, z5 : F32, stuck : U32, free : U32 }

	## `turns`: steps of an animal straight back from its last one. `close`, `inside`: pairs of animals with less than
	## 0.7 m and 0.45 m between them, in the checks. `stuck`: animals with no way in 5 s that want to go,
	## and `stuck_long` in 10 s or more. `idle`: those of `stuck` that had free ground beside them for most of the time, so
	## no queue holds them. `walls`: animals in a wall in the checks. `scared`: the most that fled at once.
	Sums : { walked : U64, turns : U64, seen : U64, close : U64, inside : U64, stuck : U64, stuck_long : U64, idle : U64, walls : U64, walls_long : U64, longest : U64, scared : U64 }

	new : Drove.World -> Watch
	new = |w| {
		marks: w.beasts.fold(List.with_capacity(w.beasts.len()), |l, _, b| l.append({ x: b.x, z: b.z, dx: 0, dz: 0, x5: b.x, z5: b.z, stuck: 0, free: 0 })),
		sums: { walked: 0, turns: 0, seen: 0, close: 0, inside: 0, stuck: 0, stuck_long: 0, idle: 0, walls: 0, walls_long: 0, longest: 0, scared: 0 },
	}

	## Call it after each step.
	look : Watch, Drove.World -> Watch
	look = |{ marks, sums }, w| {
		checks = w.tick % 100 == 0
		asks = w.tick % 20 == 0
		near = if (asks) w.near.fill3(w.beasts) else w.near
		n = marks.len()
		beasts = w.beasts.saved().items
		var $marks = marks
		var $s = sums
		var $i = 0.U64
		while $i < n {
			m = $marks.get($i) ?? { x: 0, z: 0, dx: 0, dz: 0, x5: 0, z5: 0, stuck: 0, free: 0 }
			match beasts.get($i) {
				Ok(b) => {
					(dx, dz) = (b.x - m.x, b.z - m.z)
					is_step = dx * dx + dz * dz > 0.0004 and m.dx * m.dx + m.dz * m.dz > 0.0004
					turns = is_step and dx * m.dx + dz * m.dz < 0
					$s = { ..$s, walked: if (is_step) $s.walked + 1 else $s.walked, turns: if (turns) $s.turns + 1 else $s.turns }
					(fx, fz) = (b.x - m.x5, b.z - m.z5)
					is_stuck = !b.rests and fx * fx + fz * fz < 0.09
					free = if (asks and is_stuck and has_room(w, near, b)) m.free + 1 else m.free
					if checks {
						in_wall = w.grid.cost({ x: b.x, z: b.z }) == Grid.wall
						stuck = if (is_stuck) m.stuck + 1 else 0
						(close, inside) = near.fold3({ x: b.x, y: b.y, z: b.z, r: 0.7 }, (0.U64, 0.U64), |(c, k), _, d| (c + 1, if (d < 0.45) k + 1 else k))
						$s = {
							..$s,
							seen: $s.seen + 1,
							close: if (close > 1) $s.close + 1 else $s.close,
							inside: if (inside > 1) $s.inside + 1 else $s.inside,
							stuck: if (is_stuck) $s.stuck + 1 else $s.stuck,
							stuck_long: if (stuck == 2) $s.stuck_long + 1 else $s.stuck_long,
							idle: if (is_stuck and free >= 3) $s.idle + 1 else $s.idle,
							walls: if (in_wall) $s.walls + 1 else $s.walls,
							walls_long: if (in_wall and is_stuck) $s.walls_long + 1 else $s.walls_long,
							longest: $s.longest.max(stuck.to_u64()),
						}
						$marks = $marks.set($i, { x: b.x, z: b.z, dx, dz, x5: b.x, z5: b.z, stuck, free: 0 }) ?? []
					} else {
						$marks = $marks.set($i, { ..m, x: b.x, z: b.z, dx, dz, free }) ?? []
					}
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		scared = beasts.fold(0.U64, |k, b| if (b.fear > 0) k + 1 else k)
		{ marks: $marks, sums: { ..$s, scared: $s.scared.max(scared) } }
	}

	result : Watch -> Watch.Sums
	result = |w| w.sums

	## The animals that rest in the pasture of their flock.
	home : Drove.World -> U64
	home = |w| w.beasts.fold(0.U64, |n, _, b| if (b.rests) n + 1 else n)

	## The animals farther from the middle of their flock than twice the radius of its pasture.
	strays : Drove.World -> U64
	strays = |w| w.beasts.fold(
		0.U64,
		|n, _, b| match w.flocks.get(b.flock.to_u64()) {
			Ok(f) => {
				(dx, dz) = (b.x - f.x, b.z - f.z)
				if (dx * dx + dz * dz > 4 * f.radius * f.radius) n + 1 else n
			}
			Err(_) => n
		},
	)

	## A hash of all places.
	hash : Drove.World -> U64
	hash = |w| w.beasts.fold(
		0xcbf2_9ce4_8422_2325,
		|h, _, b| h.bitwise_xor(b.x.to_bits().to_u64()).times_wrap(0x100_0000_01b3).bitwise_xor(b.z.to_bits().to_u64()).times_wrap(0x100_0000_01b3),
	)
}

# Whether an animal could go 1 m toward its goal, straight on or up to 60 degrees to a side, to a place with nobody
# within 0.9 m. Between two in a dense crowd there is no such place.
has_room = |w, near, b| {
	turns : List((F32, F32))
	turns = [(1, 0), (0.866, 0.5), (0.866, -0.5), (0.5, 0.866), (0.5, -0.866)]
	(b.hx != 0 or b.hz != 0) and turns.any(
		|(along, aside)| {
			to = { x: b.x + b.hx * along - b.hz * aside, z: b.z + b.hz * along + b.hx * aside }
			others = near.fold3({ x: to.x, y: b.y, z: to.z, r: 0.9 }, 0.U64, |n, _, _| n + 1)
			others == 0 and w.grid.open({ x: b.x, z: b.z }, to)
		},
	)
}
