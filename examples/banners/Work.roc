import navgrid.Flows
import navgrid.Grid
import ranks.Ranks
import rb.Near
import rb.Store
import Going
import Land

## The peasants: the walk to their work, the trees, stones, fields and mines, the carrying to a
## store and the building. A peasant changes no building and no stock: what he does goes into
## `Work.Done`, and the town reads it after all peasants moved.
Work :: [].{

	Task : [Idle, Chop(U32), Farm(Store.Id), Dig(Store.Id), Raise(Store.Id), Walk]

	## `Go`: on the way to the work. `Busy`: at it until the step `until`. `Bring`: on the way to
	## a store with `carry` of the resource `what`.
	Phase : [Go, Busy, Bring]

	Peasant := {
		x : F32,
		y : F32,
		z : F32,
		fx : F32,
		fz : F32,
		side : U32,
		hp : I32,
		task : Work.Task,
		phase : Work.Phase,
		# Where he walks, and the field that leads there.
		to : Grid.Point,
		carry : U32,
		what : U32,
		until : U32,
		# For the steps that an enemy stood by him with no friend.
		held : U32,
		moves : Bool,
	}.{
		encoder_for : _
		parser_for : _

		pose3 : Peasant -> Store.Pose3
		pose3 = |p| Work.stand_at(p.x, p.y, p.z, p.fx, p.fz)

		alive : Peasant -> Bool
		alive = |p| p.hp > 0
	}

	## A wood or a stone that peasants can use until nothing is left. `what` is the number of a
	## resource.
	Site : { what : U32, x : F32, z : F32, r : F32, left : U32 }

	## A building that takes a load, or that peasants work at. A mine has in `deposit` the
	## resource that it digs, any other building 0.
	Spot : {
		id : Store.Id,
		side : U32,
		x : F32,
		z : F32,
		half : F32,
		# Bit n: it takes resource n.
		takes : U32,
		done : Bool,
		deposit : U32,
	}

	## What the peasants did in a step: `gain` has 6 numbers for each side, `raised` one entry
	## for each step of work at a building, and `taken` the number of a site for each load
	## taken from it.
	Done : { gain : List(U32), raised : List(Store.Id), taken : List(U32) }

	Around : {
		tick : U32,
		grid : Grid,
		crowd : Near.Within,
		sites : List(Work.Site),
		spots : List(Work.Spot),
		# Percent more of each resource, 6 numbers for each side.
		yields : List(U32),
		speed : F32,
	}

	## Whether peasants stay at a building to work: a mine, or a mill, which takes food only.
	employs : Work.Spot -> Bool
	employs = |spot| spot.deposit != 0 or spot.takes == 1

	load : U32
	load = 10

	## The steps of one load at a tree or a stone, on a field, and of one unit in a mine.
	chop_ticks : U32
	chop_ticks = 60

	farm_ticks : U32
	farm_ticks = 80

	dig_ticks : U32
	dig_ticks = 40

	dt : F32
	dt = 0.05

	## The quaternion that turns +z to the unit vector (fx, fz).
	stand_at : F32, F32, F32, F32, F32 -> Store.Pose3
	stand_at = |x, y, z, fx, fz| {
		qw = ((1 + fz).max(0) / 2).sqrt()
		if (qw < 0.001) { x, y, z, qx: 0, qy: 1, qz: 0, qw: 0 } else { x, y, z, qx: 0, qy: fx / (2 * qw), qz: 0, qw }
	}

	## A point beside (x, z) at a distance of `r`, one of 16 by the number `n`.
	beside : F32, F32, F32, U32 -> Grid.Point
	beside = |x, z, r, n| {
		(dx, dz) = turns.get((n % 16).to_u64()) ?? (1, 0)
		{ x: x + dx * r, z: z + dz * r }
	}

	## Where to stand at a building whose middle is at (x, z): at the distance `r` on its square,
	## on the side from which one comes, at (from_x, from_z). The number `n` spreads those who
	## come from the same side over five places.
	at_wall : F32, F32, F32, F32, F32, U32 -> Grid.Point
	at_wall = |x, z, r, from_x, from_z, n| {
		(ax, az) = (from_x - x, from_z - z)
		(_, facing, _) = turns.fold(
			(-1.0e30.F32, 0.U32, 0.U32),
			|(most, best, i), (dx, dz)| {
				dot = dx * ax + dz * az
				if (dot > most) (dot, i, i + 1) else (most, best, i + 1)
			},
		)
		(dx, dz) = turns.get(((facing + 14 + n % 5) % 16).to_u64()) ?? (1, 0)
		to_edge = r / dx.abs().max(dz.abs())
		{ x: x + dx * to_edge, z: z + dz * to_edge }
	}

	## The metres from the middle of a building of half side `half` at which people stand: a
	## building walls the whole cells of the paths that it touches.
	doorstep : F32 -> F32
	doorstep = |half| half + Land.cell / 2 + 0.6

	## Where to stand at a building with the half side `half`: an open cell beside its walls on
	## the side from which one comes (`Grid.beside`), else a point on its square.
	door : Grid, { x : F32, z : F32, half : F32, .. }, Grid.Point, U32 -> Grid.Point
	door = |grid, { x, z, half, .. }, from, n|
		grid.beside({ x0: x - half, z0: z - half, x1: x + half, z1: z + half }, from, n)
			?? Work.at_wall(x, z, Work.doorstep(half), from.x, from.z, n)

	## A new peasant who stands at a point.
	new : U32, I32, Grid.Point -> Work.Peasant
	new = |side, hp, at| {
		x: at.x,
		y: Land.height(at.x, at.z),
		z: at.z,
		fx: 0,
		fz: 1,
		side,
		hp,
		task: Idle,
		phase: Go,
		to: at,
		carry: 0,
		what: 0,
		until: 0,
		held: 0,
		moves: False,
	}

	## Give a peasant a new work and send him there.
	sent : Work.Peasant, Work.Task, Grid.Point -> Work.Peasant
	sent = |p, task, to| { ..p, task, phase: Go, to, carry: 0 }

	halted : Work.Peasant -> Work.Peasant
	halted = |p| { ..p, task: Idle, phase: Go, to: { x: p.x, z: p.z }, moves: False }

	## One step of one peasant. The number of his slot gives him his own place at his work.
	step : Work.Peasant, Store.Id, Work.Around, Flows, Work.Done -> (Work.Peasant, Flows, Work.Done)
	step = |p, id, around, flows, done| {
		key = id.parts().slot
		if p.hp <= 0 {
			(p, flows, done)
		} else {
			match (p.task, p.phase) {
				(Idle, _) => (still(p), flows, done)
				(_, Go) =>
					if near_to(p) {
						(arrived(p, around), flows, done)
					} else {
						(moved, more) = walked(p, id, around, flows)
						(moved, more, done)
					}
				(_, Bring) =>
					if near_to(p) {
						delivered(p, key, around, flows, done)
					} else {
						(moved, more) = walked(p, id, around, flows)
						(moved, more, done)
					}
				(_, Busy) => busy(p, key, around, flows, done)
			}
		}
	}
}

turns : List((F32, F32))
turns = [
	(1, 0),
	(0.92387953, 0.38268343),
	(0.70710677, 0.70710677),
	(0.38268343, 0.92387953),
	(0, 1),
	(-0.38268343, 0.92387953),
	(-0.70710677, 0.70710677),
	(-0.92387953, 0.38268343),
	(-1, 0),
	(-0.92387953, -0.38268343),
	(-0.70710677, -0.70710677),
	(-0.38268343, -0.92387953),
	(0, -1),
	(0.38268343, -0.92387953),
	(0.70710677, -0.70710677),
	(0.92387953, -0.38268343),
]

reach : F32
reach = 1.0

near_to : Work.Peasant -> Bool
near_to = |p| {
	(x, z) = (p.to.x - p.x, p.to.z - p.z)
	x * x + z * z <= reach * reach
}

still : Work.Peasant -> Work.Peasant
still = |p| if (p.moves) { ..p, moves: False } else p

walked : Work.Peasant, Store.Id, Work.Around, Flows -> (Work.Peasant, Flows)
walked = |p, id, around, flows| {
	at = { x: p.x, z: p.z }
	(asked, way) = flows.lead(around.grid, at, { goal: p.to, reach: 3 })
	push = around.crowd.push3({ x: p.x, z: p.z, r: 0.7, marks: Near.all_marks, self: id })
	(ax, az) = (p.to.x - p.x, p.to.z - p.z)
	left = (ax * ax + az * az).sqrt().max(0.001)
	speed = around.speed * Going.pace(around.grid, { x: p.x, y: p.y, z: p.z, dx: ax / left, dz: az / left })
	next = Ranks.steer(around.grid, { at, to: p.to, push, way, speed, dt: Work.dt })
	(gx, gz) = (next.x - p.x, next.z - p.z)
	gone = (gx * gx + gz * gz).sqrt()
	(fx, fz) = if (gone > 0.01) (gx / gone, gz / gone) else (p.fx, p.fz)
	({ ..p, x: next.x, y: Land.height(next.x, next.z), z: next.z, fx, fz, moves: True }, asked)
}

arrived : Work.Peasant, Work.Around -> Work.Peasant
arrived = |p, around| {
	until = match p.task {
		Chop(_) => around.tick + Work.chop_ticks
		Farm(_) => around.tick + Work.farm_ticks
		Dig(_) => around.tick + dig_time(p.side, around.yields)
		_ => around.tick
	}
	{ ..p, phase: Busy, until, moves: False }
}

busy : Work.Peasant, U32, Work.Around, Flows, Work.Done -> (Work.Peasant, Flows, Work.Done)
busy = |p, key, around, flows, done|
	match p.task {
		Raise(house) =>
			match spot_of(around.spots, house) {
				Ok(spot) if spot.side == p.side and !spot.done => (p, flows, { ..done, raised: done.raised.append(house) })
				# A mill and a mine keep their builders as their first workers.
				Ok(spot) if spot.side == p.side and Work.employs(spot) => (at_work(p, around.grid, key, spot), flows, done)
				_ => (Work.halted(p), flows, done)
			}
		Dig(house) =>
			match spot_of(around.spots, house) {
				Ok(spot) if spot.side == p.side and spot.done =>
					if around.tick < p.until {
						(p, flows, done)
					} else {
						dug = { ..p, until: around.tick + dig_time(p.side, around.yields) }
						(dug, flows, { ..done, gain: gained(done.gain, p.side, spot.deposit, 1) })
					}
				_ => (Work.halted(p), flows, done)
			}
		Chop(n) =>
			if around.tick < p.until {
				(p, flows, done)
			} else {
				match around.sites.get(n.to_u64()) {
					Ok(site) if site.left > 0 => (brought(p, key, site.what, around), flows, { ..done, taken: done.taken.append(n) })
					_ => (next_site(p, key, around), flows, done)
				}
			}
		Farm(house) =>
			match spot_of(around.spots, house) {
				Ok(spot) if spot.side == p.side and spot.done =>
					if (around.tick < p.until) (p, flows, done) else (brought(p, key, 0, around), flows, done)
				_ => (Work.halted(p), flows, done)
			}
		Walk => (Work.halted(p), flows, done)
		Idle => (p, flows, done)
	}

# He picks up his load and goes to the nearest store of his side that takes it.
brought : Work.Peasant, U32, U32, Work.Around -> Work.Peasant
brought = |p, key, what, around| {
	carry = Work.load * (100 + (around.yields.get((p.side * 6 + what).to_u64()) ?? 0)) // 100
	bit = 1.U32.shl_wrap(what.to_u8_wrap())
	found = around.spots.fold(
		Err(NoStore),
		|best, s|
			if s.side == p.side and s.done and s.takes.bitwise_and(bit) != 0 {
				d = (s.x - p.x) * (s.x - p.x) + (s.z - p.z) * (s.z - p.z)
				match best {
					Ok((least, _)) if least <= d => best
					_ => Ok((d, s))
				}
			} else {
				best
			},
	)
	match found {
		Ok((_, store)) => { ..p, phase: Bring, carry, what, to: Work.door(around.grid, store, { x: p.x, z: p.z }, key), moves: True }
		Err(_) => Work.halted(p)
	}
}

delivered : Work.Peasant, U32, Work.Around, Flows, Work.Done -> (Work.Peasant, Flows, Work.Done)
delivered = |p, key, around, flows, done| {
	gain = gained(done.gain, p.side, p.what, p.carry)
	back = match p.task {
		Chop(n) =>
			match around.sites.get(n.to_u64()) {
				Ok(site) if site.left > 0 => Work.sent(p, Chop(n), Work.beside(site.x, site.z, site.r * 0.7, key))
				_ => next_site({ ..p, carry: 0 }, key, around)
			}
		Farm(house) =>
			match spot_of(around.spots, house) {
				Ok(spot) => at_work(p, around.grid, key, spot)
				Err(_) => Work.halted(p)
			}
		_ => Work.halted(p)
	}
	(back, flows, { ..done, gain })
}

gained : List(U32), U32, U32, U32 -> List(U32)
gained = |gain, side, what, n| {
	at = (side * 6 + what).to_u64()
	gain.set(at, (gain.get(at) ?? 0) + n) ?? []
}

# A yield shortens the time of a unit, since a miner brings one unit at a time. Gold stands for
# the three metals: the lessons raise them together.
dig_time : U32, List(U32) -> U32
dig_time = |side, yields| Work.dig_ticks * 100 // (100 + (yields.get((side * 6 + 3).to_u64()) ?? 0))

next_site : Work.Peasant, U32, Work.Around -> Work.Peasant
next_site = |p, key, around| {
	what = match p.task {
		Chop(n) => around.sites.get(n.to_u64()).map_ok(|s| s.what) ?? 1
		_ => 1
	}
	found = around.sites.fold_with_index(
		Err(NoSite),
		|best, s, i|
			if s.what == what and s.left > 0 {
				d = (s.x - p.x) * (s.x - p.x) + (s.z - p.z) * (s.z - p.z)
				match best {
					Ok((least, _, _)) if least <= d => best
					_ => Ok((d, i.to_u32_wrap(), s))
				}
			} else {
				best
			},
	)
	match found {
		Ok((_, n, site)) => Work.sent(p, Chop(n), Work.beside(site.x, site.z, site.r * 0.7, key))
		Err(_) => Work.halted(p)
	}
}

at_work : Work.Peasant, Grid, U32, Work.Spot -> Work.Peasant
at_work = |p, grid, key, spot| {
	task = if (spot.deposit == 0) Farm(spot.id) else Dig(spot.id)
	# The fields of a mill lie around it, a miner goes to the door.
	to =
		if spot.deposit == 0 {
			Work.at_wall(spot.x, spot.z, Work.doorstep(spot.half) + 2, p.x, p.z, key)
		} else {
			Work.door(grid, spot, { x: p.x, z: p.z }, key)
		}
	Work.sent(p, task, to)
}

spot_of : List(Work.Spot), Store.Id -> Try(Work.Spot, [NoSpot])
spot_of = |spots, id| spots.find_first(|s| s.id == id).map_err(|_| NoSpot)
