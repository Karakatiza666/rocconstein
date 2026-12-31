import navgrid.Flows
import navgrid.Grid
import phys.Hash
import rb.Near
import rb.Store
import scene.Ref
import Deed
import Ground
import Land
import Rule
import Stats
import Work

## The towns of all sides: what they own, their buildings and their peasants, and all that
## happens to them in a step. Soldiers are not here: the town hands over those that it trained
## (`recruits`), and hears how many there are and what they eat.
Town :: [].{

	## `need`: the steps of work of one peasant until it stands. `making` and `lesson`: a row of
	## the rules, or `Stats.none`. `paid`: the steps of the unit that is in training, 0 when none.
	House := {
		kind : U32,
		side : U32,
		x : F32,
		z : F32,
		half : F32,
		built : U32,
		need : U32,
		hp : I32,
		deposit : U32,
		making : U64,
		left : U32,
		paid : U32,
		lesson : U64,
		learned : U32,
		held : U32,
	}.{
		encoder_for : _
		parser_for : _

		pose3 : House -> Store.Pose3
		pose3 = |h| Work.stand_at(h.x, Land.height(h.x, h.z), h.z, 0, 1)

		alive : House -> Bool
		alive = |h| h.hp > 0

		done : House -> Bool
		done = |h| h.built >= h.need
	}

	## `room` and `people`: places for people and those who have one, as of the last step of
	## the town.
	Side : {
		stats : Stats,
		# Food and pay that are owed, in 240ths.
		owed_food : U32,
		owed_gold : U32,
		hungry : Bool,
		unpaid : Bool,
		room : U32,
		people : U32,
		# The row of the peasant.
		peasant : U64,
	}

	## A soldier or a ship that a building trained: the caller puts it into its world.
	Recruit : { side : U32, row : U64, x : F32, z : F32, house : Store.Id }

	State : {
		peasants : Store(Work.Peasant),
		houses : Store(Town.House),
		sides : List(Town.Side),
		# What each side owns: 6 numbers for each, in the order of `Rule.Resource`.
		stock : List(U32),
		sites : List(Work.Site),
		recruits : List(Town.Recruit),
		# Gold for 100 of each resource at the markets.
		prices : List(U32),
		crowd : Near.Within,
		spots : List(Work.Spot),
		yields : List(U32),
		done : Work.Done,
	}

	## What a step needs from the outside: the clock, the grid, the soldiers near each point
	## marked with their side, and for each side the number of its soldiers and what they eat
	## and are paid in a minute.
	Around : {
		tick : U32,
		grid : Grid,
		guards : Near.Within,
		soldiers : List(U32),
		eaters : List(U32),
		payers : List(U32),
		# For each side: bit n for each side n that it fights.
		foes : List(U32),
	}

	## Where a side begins.
	Start : { x : F32, z : F32, stock : Ground.Stock, peasants : U32 }

	max_peasants : U64
	max_peasants = 4096

	max_houses : U64
	max_houses = 512

	## The peasants that a mill or a mine can take by an order.
	crew : U64
	crew = 16

	## Metres around a peasant or a building in which a soldier counts for a capture, and the
	## steps that it takes.
	guard_reach : F32
	guard_reach = 8

	capture_ticks : U32
	capture_ticks = 60

	## Each rule of a town runs every 5th step: 240 times in a minute.
	period : U32
	period = 5

	start : List(Stats), List(Town.Start), List(Work.Site) -> Town.State
	start = |stats, starts, sites| {
		sides = starts.map_with_index(
			|at, i| {
				s = stats.get(i) ?? crash "Town.start: a start needs the stats of its side"
				peasant = s.number(Ref.of("peasant")) ?? crash "the rules have no peasant"
				{
					stats: s,
					owed_food: 0,
					owed_gold: 0,
					hungry: False,
					unpaid: False,
					room: 0,
					people: at.peasants,
					peasant,
				}
			},
		)
		var $peasants = Store.with_capacity3(Town.max_peasants)
		var $side = 0.U32
		for at in starts {
			hp = hp_of(sides, $side)
			var $i = 0.U32
			while $i < at.peasants {
				place = { x: at.x + (($i % 6).to_f32() - 2.5) * 1.6, z: at.z + ($i // 6).to_f32() * 1.6 }
				(more, _) = $peasants.spawn3(Work.new($side, hp, place))
				$peasants = more
				$i = $i + 1
			}
			$side = $side + 1
		}
		town = {
			peasants: $peasants,
			houses: Store.with_capacity3(Town.max_houses),
			sides,
			stock: starts.fold([], |all, at| all.concat([at.stock.food, at.stock.wood, at.stock.stone, at.stock.gold, at.stock.iron, at.stock.coal])),
			sites,
			recruits: List.with_capacity(256),
			prices: [40, 30, 40, 100, 120, 100],
			crowd: Near.within({ cell: 2, x: 0, z: 0, width: Land.cells, height: Land.cells, room: Town.max_peasants }),
			spots: List.with_capacity(Town.max_houses),
			yields: List.repeat(0, sides.len() * 6),
			done: { gain: List.repeat(0, sides.len() * 6), raised: List.with_capacity(Town.max_peasants), taken: List.with_capacity(Town.max_peasants) },
		}
		surveyed(town)
	}

	## Put up a building of the row `kind` that stands at once and costs nothing, for a town
	## that begins with it. Nothing happens where it has no room.
	raised : Town.State, Grid, U32, U64, F32, F32 -> (Town.State, Grid)
	raised = |town, grid, side, kind, x, z| {
		row = match town.sides.get(side.to_u64()).map_ok(|s| s.stats.row(kind)) {
			Ok(Ok(r)) if r.what == IsHouse => r
			_ => return (town, grid)
		}
		half = row.side.to_f32() / 2
		if !free(grid, Town.footprint(x, z, half)) {
			return (town, grid)
		}
		house = { ..new_house(kind, side, x, z, row, 0), built: row.ticks * 4 }
		(houses, _) = town.houses.spawn3(house)
		sides = match town.sides.get(side.to_u64()) {
			Ok(mine) => town.sides.set(side.to_u64(), { ..mine, stats: mine.stats.finish(kind) }) ?? []
			Err(_) => town.sides
		}
		(surveyed({ ..town, houses, sides }), grid.stamp(Town.footprint(x, z, half), Wall))
	}

	## Whether the order `Build` would be obeyed for a side, a kind of building and its middle, for
	## a preview. `Locked`: it is no building, or the side may not build it yet. `Short`: the side
	## cannot pay. `Full`: no more buildings fit into the game.
	can_build : Town.State, Grid, U32, U64, F32, F32 -> Try({}, [NoRoom, NoDeposit, Locked, Short, Full])
	can_build = |town, grid, side, kind, x, z| placed(town, grid, side, kind, x, z).map_ok(|_| {})

	## Do what a player told his town. An order that asks for what is not there, not his or not
	## paid for changes nothing.
	obey : Town.State, Grid, U32, Deed -> (Town.State, Grid)
	obey = |town, grid, side, deed|
		if side.to_u64() >= town.sides.len() {
			(town, grid)
		} else {
			match deed {
				Build({ who, kind, x, z }) => build(town, grid, side, who, kind.to_u64(), x, z)
				Use({ who, house }) => (use_house(town, grid, side, who, house), grid)
				Gather({ who, site }) => (gather(town, side, who, site), grid)
				Train({ house, unit, count }) => (train(town, side, house, unit.to_u64(), count), grid)
				Learn({ house, lesson }) => (learn(town, side, house, lesson.to_u64()), grid)
				Trade({ sell, buy, amount }) => (trade(town, side, sell, buy, amount), grid)
				Halt(who) => (each_of(town, side, who, |p, _| Work.halted(p)), grid)
				Go({ who, x, z }) => (go(town, grid, side, who, x, z), grid)
				Raze(house) =>
					match town.houses.get(house) {
						Ok(h) if h.side == side => Town.harm(town, grid, house, h.hp)
						_ => (town, grid)
					}
			}
		}

	## One step: the peasants, and one of the `period` parts of the rules of the towns. `flows` are the fields of
	## paths, which the soldiers use too.
	step : Town.State, Town.Around, Flows -> (Town.State, Grid, Flows)
	step = |town, around, flows| {
		(moved, more) = work(town, around, flows)
		(rule(settle(moved), around), around.grid, more)
	}

	## Forget the recruits, after the caller has put them into its world. The list keeps its
	## room.
	drained : Town.State -> Town.State
	drained = |town| { ..town, recruits: town.recruits.clear() }

	## Harm a building. One that falls takes its place off the grid.
	harm : Town.State, Grid, Store.Id, I32 -> (Town.State, Grid)
	harm = |town, grid, id, damage|
		match town.houses.get(id) {
			Ok(h) if h.hp > 0 => {
				struck = { ..town, houses: town.houses.update(id, |x| { ..x, hp: x.hp - damage }) }
				if h.hp > damage {
					(struck, grid)
				} else {
					fallen = if (h.done()) lost_house(struck, h) else struck
					(surveyed({ ..fallen, houses: fallen.houses.sweep() }), grid.stamp(footprint(h.x, h.z, h.half), Land))
				}
			}
			_ => (town, grid)
		}

	## Harm a peasant.
	hurt : Town.State, Store.Id, I32 -> Town.State
	hurt = |town, id, damage| { ..town, peasants: town.peasants.update(id, |p| { ..p, hp: p.hp - damage }) }

	## Whether a side had too little food for its people, or too little gold for their pay,
	## at the last step of the town.
	hungry : Town.State, U32 -> Bool
	hungry = |town, side| town.sides.get(side.to_u64()).map_ok(|s| s.hungry) ?? False

	unpaid : Town.State, U32 -> Bool
	unpaid = |town, side| town.sides.get(side.to_u64()).map_ok(|s| s.unpaid) ?? False

	## What a side owns of a resource, by its number in `Rule.Resource`.
	owned : Town.State, U32, U32 -> U32
	owned = |town, side, what| town.stock.get((side * 6 + what).to_u64()) ?? 0

	## Pay the iron and the coal of shots. False when the side has not got them, and then it
	## pays nothing.
	spend : Town.State, U32, U32, U32 -> (Town.State, Bool)
	spend = |town, side, iron, coal| {
		price = { food: 0, wood: 0, stone: 0, gold: 0, iron, coal }
		if side.to_u64() < town.sides.len() and affords(town.stock, side, price) {
			({ ..town, stock: paid(town.stock, side, price) }, True)
		} else {
			(town, False)
		}
	}

	## Whether a side has no town hall and no peasant, which ends it.
	beaten : Town.State, U32 -> Bool
	beaten = |town, side|
		!town.peasants.fold(False, |found, _, p| found or p.side == side)
		and !(town.sides.get(side.to_u64()).map_ok(|s| s.stats.number(Ref.of("hall")).map_ok(|n| s.stats.has(n)) ?? False) ?? False)

	## A hash of all that later steps read.
	hash : Town.State -> U64
	hash = |town| {
		men = town.peasants.fold(
			Hash.start,
			|h, id, p| {
				a = Hash.word(Hash.word(h, id.key().to_u32_wrap()), p.x.to_bits())
				b = Hash.word(Hash.word(a, p.z.to_bits()), p.hp.to_u32_wrap())
				Hash.word(Hash.word(b, p.until), p.carry * 8 + p.what + p.side * 4096)
			},
		)
		built = town.houses.fold(
			men,
			|h, id, x| {
				a = Hash.word(Hash.word(h, id.key().to_u32_wrap()), x.built + x.side * 0x100_0000)
				Hash.word(Hash.word(a, x.hp.to_u32_wrap()), x.paid + x.learned * 0x1_0000)
			},
		)
		all = town.stock.fold(town.sides.fold(built, |h, s| Hash.word(h, s.stats.hash().to_u32_wrap())), Hash.word)
		town.sites.fold(town.prices.fold(all, Hash.word), |h, s| Hash.word(h, s.left))
	}

	## The cells that a building with its middle at (x, z) covers.
	footprint : F32, F32, F32 -> Grid.Rect
	footprint = |x, z, half| {
		first = |v| ((v - half) / Land.cell).floor_to_u32_try() ?? 0
		last = |v| ((v + half) / Land.cell - 0.001).floor_to_u32_try() ?? 0
		{ x: first(x), z: first(z), width: last(x) - first(x) + 1, height: last(z) - first(z) + 1 }
	}
}

# ---- Orders

build : Town.State, Grid, U32, Deed.Who, U64, F32, F32 -> (Town.State, Grid)
build = |town, grid, side, who, kind, x, z| {
	{ row, deposit } = placed(town, grid, side, kind, x, z) ?? return (town, grid)
	half = row.side.to_f32() / 2
	stock = paid(town.stock, side, row.cost)
	house = new_house(kind, side, x, z, row, deposit)
	(houses, id) = town.houses.spawn3(house)
	built_on = grid.stamp(Town.footprint(x, z, half), Wall)
	peasants = stepped_out(town.peasants, built_on, x, z, half)
	next = surveyed({ ..town, stock, houses, peasants })
	(use_house(next, built_on, side, who, id), built_on)
}

# What a building of `kind` at (x, z) takes, or why it cannot stand there.
placed : Town.State, Grid, U32, U64, F32, F32 -> Try({ row : Stats.Row, deposit : U32 }, [NoRoom, NoDeposit, Locked, Short, Full])
placed = |town, grid, side, kind, x, z| {
	mine = town.sides.get(side.to_u64()) ?? return Err(Locked)
	row =
		match mine.stats.row(kind) {
			Ok(r) if r.what == IsHouse and mine.stats.can(kind) => r
			_ => return Err(Locked)
		}
	half = row.side.to_f32() / 2
	if !(x - half >= 4 and z - half >= 4 and x + half <= Land.side - 4 and z + half <= Land.side - 4) or !free(grid, Town.footprint(x, z, half)) {
		return Err(NoRoom)
	}
	# A mine stands on a deposit of what it digs.
	digs = row.gathers.bitwise_and(metals) != 0 and row.gathers.bitwise_and(metals.bitwise_xor(63)) == 0
	deposit =
		if (digs) {
			found = town.sites.find_first(
				|s| row.gathers.bitwise_and(1.U32.shl_wrap(s.what.to_u8_wrap())) != 0 and (s.x - x) * (s.x - x) + (s.z - z) * (s.z - z) <= s.r * s.r,
			)
			match found {
				Ok(s) => s.what
				Err(_) => return Err(NoDeposit)
			}
		} else {
			0
		}
	if town.houses.len() >= Town.max_houses {
		Err(Full)
	} else if !affords(town.stock, side, row.cost) {
		Err(Short)
	} else {
		Ok({ row, deposit })
	}
}

new_house : U64, U32, F32, F32, Stats.Row, U32 -> Town.House
new_house = |kind, side, x, z, row, deposit| {
	kind: kind.to_u32_wrap(),
	side,
	x,
	z,
	half: row.side.to_f32() / 2,
	built: 0,
	need: row.ticks * 4,
	hp: row.hp.to_i32_wrap(),
	deposit,
	making: Stats.none,
	left: 0,
	paid: 0,
	lesson: Stats.none,
	learned: 0,
	held: 0,
}

# Peasants who stand where a building begins go to its edge: a field leads nobody out of a
# wall when the goal is near.
stepped_out : Store(Work.Peasant), Grid, F32, F32, F32 -> Store(Work.Peasant)
stepped_out = |peasants, grid, x, z, half| {
	ids = peasants.fold(
		[],
		|all, id, p| if ((p.x - x).abs() < half + 1 and (p.z - z).abs() < half + 1) all.append(id) else all,
	)
	ids.fold(
		peasants,
		|all, id| all.update(
			id,
			|p| {
				out = Work.door(grid, { x, z, half }, { x: p.x, z: p.z }, id.parts().slot)
				{ ..p, x: out.x, z: out.z, y: Land.height(out.x, out.z) }
			},
		),
	)
}

free : Grid, Grid.Rect -> Bool
free = |grid, rect| {
	var $z = rect.z
	while $z < rect.z + rect.height {
		var $x = rect.x
		while $x < rect.x + rect.width {
			if grid.cost({ x: ($x.to_f32() + 0.5) * Land.cell, z: ($z.to_f32() + 0.5) * Land.cell }) == Grid.wall {
				return False
			}
			$x = $x + 1
		}
		$z = $z + 1
	}
	True
}

# Gold, iron and coal, as bits of `gathers`.
metals : U32
metals = 56

# Change the peasants of `side` that `who` names, with the number of each.
each_of : Town.State, U32, Deed.Who, (Work.Peasant, U32 -> Work.Peasant) -> Town.State
each_of = |town, side, who, f| {
	change = |all, id|
		match all.get(id) {
			Ok(p) if p.side == side => all.update(id, |old| f(old, id.parts().slot))
			_ => all
		}
	peasants = match who {
		One(id) => change(town.peasants, id)
		Many(ids) => ids.fold(town.peasants, change)
	}
	{ ..town, peasants }
}

use_house : Town.State, Grid, U32, Deed.Who, Store.Id -> Town.State
use_house = |town, grid, side, who, id|
	match town.houses.get(id) {
		Ok(h) if h.side == side and h.hp > 0 =>
			if !h.done() {
				each_of(town, side, who, |p, n| Work.sent(p, Raise(id), Work.door(grid, h, { x: p.x, z: p.z }, n)))
			} else {
				match town.spots.find_first(|s| s.id == id) {
					Ok(spot) if Work.employs(spot) => employ(town, grid, side, who, spot)
					_ => town
				}
			}
		_ => town
	}

employ : Town.State, Grid, U32, Deed.Who, Work.Spot -> Town.State
employ = |town, grid, side, who, spot| {
	task = if (spot.deposit == 0) Farm(spot.id) else Dig(spot.id)
	at_it = town.peasants.fold(0.U64, |n, _, p| if (p.task == task) n + 1 else n)
	free_places = if (at_it < Town.crew) Town.crew - at_it else 0
	taken = match who {
		One(id) => One(if (free_places > 0) id else Store.Id.none)
		Many(ids) => Many(ids.take_first(free_places))
	}
	# Farmers go to the field around the house, miners to its door.
	each_of(town, side, taken, |p, n| {
		to =
			if spot.deposit == 0 {
				Work.at_wall(spot.x, spot.z, Work.doorstep(spot.half) + 2, p.x, p.z, n)
			} else {
				Work.door(grid, spot, { x: p.x, z: p.z }, n)
			}
		Work.sent(p, task, to)
	})
}

gather : Town.State, U32, Deed.Who, U32 -> Town.State
gather = |town, side, who, n|
	match town.sites.get(n.to_u64()) {
		# Food grows on fields, and metals come out of mines.
		Ok(site) if (site.what == 1 or site.what == 2) and site.left > 0 =>
			each_of(town, side, who, |p, k| Work.sent(p, Chop(n), Work.beside(site.x, site.z, site.r * 0.7, k)))
		_ => town
	}

# Several peasants stand around the point, each at his own place by the number of his slot.
go : Town.State, Grid, U32, Deed.Who, F32, F32 -> Town.State
go = |town, grid, side, who, x, z| {
	inside = x >= 0 and z >= 0 and x < Land.side and z < Land.side
	if !inside or grid.cost({ x, z }) == Grid.wall {
		return town
	}
	alone = match who {
		One(_) => True
		Many(ids) => ids.len() == 1
	}
	each_of(
		town,
		side,
		who,
		|p, n| {
			place = if (alone) { x, z } else Work.beside(x, z, 1 + (n % 3).to_f32() * 1.2, n)
			Work.sent(p, Walk, if (grid.cost(place) == Grid.wall) { x, z } else place)
		},
	)
}

train : Town.State, U32, Store.Id, U64, U32 -> Town.State
train = |town, side, id, unit, count|
	match (town.houses.get(id), town.sides.get(side.to_u64())) {
		(Ok(h), Ok(mine)) if h.side == side and h.done() =>
			if count == 0 {
				{ ..town, houses: town.houses.update(id, |x| { ..x, making: Stats.none, left: 0 }) }
			} else {
				match mine.stats.row(unit) {
					Ok(r) if r.what == IsUnit and r.owner == h.kind.to_u64() and mine.stats.can(unit) =>
						# A paid unit of the same row goes on, any other is given up.
						{ ..town, houses: town.houses.update(id, |x| { ..x, making: unit, left: count, paid: if (x.making == unit) x.paid else 0 }) }
					_ => town
				}
			}
		_ => town
	}

learn : Town.State, U32, Store.Id, U64 -> Town.State
learn = |town, side, id, lesson| {
	(house, mine) =
		match (town.houses.get(id), town.sides.get(side.to_u64())) {
			(Ok(found), Ok(s)) if found.side == side and found.done() and found.lesson == Stats.none => (found, s)
			_ => return town
		}
	row =
		match mine.stats.row(lesson) {
			Ok(r) if r.what == IsLesson and mine.stats.can(lesson) and teacher(mine.stats, r.owner) == house.kind.to_u64() => r
			_ => return town
		}
	taught = town.houses.fold(False, |found, _, x| found or (x.side == side and x.lesson == lesson))
	if taught or !affords(town.stock, side, row.cost) {
		return town
	}
	{ ..town, stock: paid(town.stock, side, row.cost), houses: town.houses.update(id, |x| { ..x, lesson, learned: 0 }) }
}

# The building that teaches a lesson of `owner`: a building, or the home of a unit.
teacher : Stats, U64 -> U64
teacher = |stats, owner|
	match stats.row(owner) {
		Ok(r) if r.what == IsUnit => r.owner
		_ => owner
	}

trade : Town.State, U32, U32, U32, U32 -> Town.State
trade = |town, side, sell, buy, amount| {
	mine =
		match town.sides.get(side.to_u64()) {
			Ok(s) => s
			Err(_) => return town
		}
	trades = town.houses.fold(False, |found, _, h| found or (h.side == side and h.done() and (mine.stats.row(h.kind.to_u64()).map_ok(|r| r.trades) ?? False)))
	have = if (sell < 6) Town.owned(town, side, sell) else 0
	match town.prices.get(sell.to_u64()) {
		Ok(from) =>
			match town.prices.get(buy.to_u64()) {
				Ok(to) if trades and sell != buy and amount <= have => {
					# The market keeps a tenth.
					got = (amount.to_u64() * from.to_u64() * 9 // (to.to_u64() * 10)).to_u32_wrap()
					stock = add(add(town.stock, side, sell, 0.U32.minus_wrap(amount)), side, buy, got)
					moved = (amount / 100).min(50)
					prices = town.prices.set(sell.to_u64(), if (from > moved + 10) from - moved else 10) ?? []
					prices2 = prices.set(buy.to_u64(), (to + got / 100).min(400)) ?? []
					{ ..town, prices: prices2, stock }
				}
				_ => town
			}
		Err(_) => town
	}
}

# Add `n` to what a side owns of a resource; a number past the largest takes away.
add : List(U32), U32, U32, U32 -> List(U32)
add = |stock, side, what, n| {
	at = (side * 6 + what).to_u64()
	stock.set(at, (stock.get(at) ?? 0).plus_wrap(n)) ?? []
}

affords : List(U32), U32, Stats.Price -> Bool
affords = |stock, side, price| {
	has = |n, wanted| (stock.get((side * 6 + n).to_u64()) ?? 0) >= wanted
	has(0, price.food) and has(1, price.wood) and has(2, price.stone) and has(3, price.gold) and has(4, price.iron) and has(5, price.coal)
}

paid : List(U32), U32, Stats.Price -> List(U32)
paid = |stock, side, price| {
	less = |all, n, cost| add(all, side, n, 0.U32.minus_wrap(cost))
	less(less(less(less(less(less(stock, 0, price.food), 1, price.wood), 2, price.stone), 3, price.gold), 4, price.iron), 5, price.coal)
}

# ---- A step

work : Town.State, Town.Around, Flows -> (Town.State, Flows)
work = |town, around, flows| {
	{ peasants, houses, sides, stock, sites, recruits, prices, crowd, spots, yields, done } = town
	filled = crowd.fill3(peasants)
	speed = sides.first().map_ok(|s| s.stats.row(s.peasant).map_ok(|r| r.speed) ?? 1) ?? 1
	seen = { tick: around.tick, grid: around.grid, crowd: filled, sites, spots, yields, speed }
	(walked, out) = peasants.each_out(
		{ flows, done },
		|id, p, acc| {
			(next, more, told) = Work.step(p, id, seen, acc.flows, acc.done)
			(next, { flows: more, done: told })
		},
	)
	({ peasants: walked, houses, sides, stock, sites, recruits, prices, crowd: filled, spots, yields, done: out.done }, out.flows)
}

# What the peasants did goes into the stocks, the buildings and the sites.
settle : Town.State -> Town.State
settle = |town| {
	{ peasants, houses, sides, stock, sites, recruits, prices, crowd, spots, yields, done: { gain, raised, taken } } = town
	var $stock = stock
	var $at = 0.U64
	count = gain.len()
	while $at < count {
		more = gain.get($at) ?? 0
		if more > 0 {
			$stock = $stock.set($at, ($stock.get($at) ?? 0) + more) ?? []
		}
		$at = $at + 1
	}
	var $sides = sides
	var $empty = gain
	var $i = 0.U64
	while $i < $empty.len() {
		$empty = $empty.set($i, 0) ?? []
		$i = $i + 1
	}
	# A fold, as a `for` over `var` lists copied them for the second item.
	worn = taken.fold(
		sites,
		|all, n|
			match all.get(n.to_u64()) {
				Ok(site) => all.set(n.to_u64(), { ..site, left: if (site.left > Work.load) site.left - Work.load else 0 }) ?? []
				Err(_) => all
			},
	)
	built = raised.fold(
		{ houses, sides: $sides, finished: False },
		|acc, id| raise(acc, id),
	)
	next = {
		peasants,
		houses: built.houses,
		sides: built.sides,
		stock: $stock,
		sites: worn,
		recruits,
		prices,
		crowd,
		spots,
		yields,
		done: { gain: $empty, raised: raised.clear(), taken: taken.clear() },
	}
	if (built.finished) surveyed(next) else next
}

# One step of work at a building. The one that completes it makes it count for its side.
raise : { houses : Store(Town.House), sides : List(Town.Side), finished : Bool }, Store.Id -> { houses : Store(Town.House), sides : List(Town.Side), finished : Bool }
raise = |{ houses, sides, finished }, id|
	match houses.get(id) {
		Ok(h) if !h.done() => {
			worked = houses.update(id, |x| { ..x, built: x.built + 1 })
			if h.built + 1 < h.need {
				return { houses: worked, sides, finished }
			}
			side = h.side.to_u64()
			counted =
				match sides.get(side) {
					Ok(mine) => sides.set(side, { ..mine, stats: mine.stats.finish(h.kind.to_u64()) }) ?? []
					Err(_) => sides
				}
			{ houses: worked, sides: counted, finished: True }
		}
		_ => { houses, sides, finished }
	}

# The list of the buildings as peasants see them, and the yields of the sides.
surveyed : Town.State -> Town.State
surveyed = |town| {
	{ peasants, houses, sides, stock, sites, recruits, prices, crowd, spots, yields, done } = town
	found = houses.fold(
		spots.clear(),
		|all, id, h| {
			takes = sides.get(h.side.to_u64()).map_ok(|s| s.stats.row(h.kind.to_u64()).map_ok(|r| r.gathers) ?? 0) ?? 0
			all.append({ id, side: h.side, x: h.x, z: h.z, half: h.half, takes: if (h.deposit == 0) takes else 0, done: h.done(), deposit: h.deposit })
		},
	)
	var $yields = yields
	var $i = 0.U64
	while $i < $yields.len() {
		(side, what) = ($i // 6, $i % 6)
		value = sides.get(side).map_ok(|s| s.stats.yield(resource(what))) ?? 0
		$yields = $yields.set($i, value) ?? []
		$i = $i + 1
	}
	{ peasants, houses, sides, stock, sites, recruits, prices, crowd, spots: found, yields: $yields, done }
}

resource : U64 -> Rule.Resource
resource = |n|
	match n {
		0 => Food
		1 => Wood
		2 => Stone
		3 => Gold
		4 => Iron
		_ => Coal
	}

hp_of : List(Town.Side), U32 -> I32
hp_of = |sides, side| sides.get(side.to_u64()).map_ok(|s| s.stats.row(s.peasant).map_ok(|r| r.hp.to_i32_wrap()) ?? 1) ?? 1

# A standing building no longer counts for its side.
lost_house : Town.State, Town.House -> Town.State
lost_house = |town, h|
	match town.sides.get(h.side.to_u64()) {
		Ok(s) => { ..town, sides: town.sides.set(h.side.to_u64(), { ..s, stats: s.stats.lose(h.kind.to_u64()) }) ?? [] }
		Err(_) => town
	}

# Each rule of the towns runs every `period` steps. One runs in each step, so that no step has
# all of them. Each part takes the state apart, so that what it changes is not copied.
rule : Town.State, Town.Around -> Town.State
rule = |town, around|
	match around.tick % Town.period {
		0 => captured(town, around)
		1 => study(town)
		2 => training(town, around)
		3 => upkeep(town, around)
		_ => swept(town)
	}

swept : Town.State -> Town.State
swept = |town| {
	{ peasants, houses, sides, stock, sites, recruits, prices, crowd, spots, yields, done } = town
	surveyed({ peasants: peasants.sweep(), houses, sides, stock, sites, recruits, prices, crowd, spots, yields, done })
}

# The side that captures what stands at a point: it has a soldier within reach, and the owner
# has none.
taker : Near.Within, List(U32), U32, U64, F32, F32, F32 -> Try(U32, [Kept])
taker = |guards, foes, side, sides, x, z, r| {
	at = |marks| guards.any3({ x, y: Land.height(x, z), z, r, marks })
	others = foes.get(side.to_u64()) ?? 0
	friends = 1.U32.shl_wrap(sides.to_u8_wrap()) - 1 - others
	if !at(others) or at(friends) {
		return Err(Kept)
	}
	var $n = 0.U32
	while $n.to_u64() < sides {
		if others.bitwise_and(1.U32.shl_wrap($n.to_u8_wrap())) != 0 and at(1.U32.shl_wrap($n.to_u8_wrap())) {
			return Ok($n)
		}
		$n = $n + 1
	}
	Err(Kept)
}

captured : Town.State, Town.Around -> Town.State
captured = |town, around| {
	{ peasants, houses, sides, stock, sites, recruits, prices, crowd, spots, yields, done } = town
	count = sides.len()
	walked = peasants.each(
		around.guards,
		|p, guards|
			match taker(guards, around.foes, p.side, count, p.x, p.z, Town.guard_reach) {
				Ok(side) if p.held + Town.period >= Town.capture_ticks => { ..Work.halted(p), side, held: 0, carry: 0 }
				Ok(_) => { ..p, held: p.held + Town.period }
				Err(Kept) => if (p.held == 0) p else { ..p, held: 0 }
			},
	)
	(held, changed) = houses.each_out(
		List.with_capacity(0),
		|_, h, all|
			match taker(around.guards, around.foes, h.side, count, h.x, h.z, Town.guard_reach + h.half) {
				Ok(side) if h.held + Town.period >= Town.capture_ticks => (
					{ ..h, side, held: 0, making: Stats.none, left: 0, paid: 0, lesson: Stats.none },
					if (h.done()) all.append({ old: h.side, new: side, kind: h.kind.to_u64() }) else all,
				)
				Ok(_) => ({ ..h, held: h.held + Town.period }, all)
				Err(Kept) => (if (h.held == 0) h else { ..h, held: 0 }, all)
			},
	)
	var $sides = sides
	for c in changed {
		match ($sides.get(c.old.to_u64()), $sides.get(c.new.to_u64())) {
			(Ok(old), Ok(new)) => {
				$sides = $sides.set(c.old.to_u64(), { ..old, stats: old.stats.lose(c.kind) }) ?? []
				$sides = $sides.set(c.new.to_u64(), { ..new, stats: new.stats.finish(c.kind) }) ?? []
			}
			_ => {}
		}
	}
	{ peasants: walked, houses: held, sides: $sides, stock, sites, recruits, prices, crowd, spots, yields, done }
}

study : Town.State -> Town.State
study = |town| {
	{ peasants, houses, sides, stock, sites, recruits, prices, crowd, spots, yields, done } = town
	(taught, finished) = houses.each_out(
		List.with_capacity(0),
		|_, h, all| {
			if h.lesson == Stats.none {
				return (h, all)
			}
			ticks = sides.get(h.side.to_u64()).map_ok(|s| s.stats.row(h.lesson).map_ok(|r| r.ticks) ?? 0) ?? 0
			if h.learned + Town.period >= ticks {
				({ ..h, lesson: Stats.none, learned: 0 }, all.append({ side: h.side, row: h.lesson }))
			} else {
				({ ..h, learned: h.learned + Town.period }, all)
			}
		},
	)
	var $sides = sides
	for f in finished {
		match $sides.get(f.side.to_u64()) {
			Ok(s) => {
				$sides = $sides.set(f.side.to_u64(), { ..s, stats: s.stats.finish(f.row) }) ?? []
			}
			Err(_) => {}
		}
	}
	{ peasants, houses: taught, sides: $sides, stock, sites, recruits, prices, crowd, spots, yields, done }
}

# Count the people and the places, then let each building train. A unit is paid when its
# training begins, and it begins only when there is a place for it.
training : Town.State, Town.Around -> Town.State
training = |town, around| {
	{ peasants, houses, sides, stock, sites, recruits, prices, crowd, spots, yields, done } = town
	var $counted = sides
	var $i = 0.U64
	count = sides.len()
	while $i < count {
		match $counted.get($i) {
			Ok(s) => {
				side = $i.to_u32_wrap()
				own = peasants.fold(0.U32, |n, _, p| if (p.side == side and p.hp > 0) n + 1 else n)
				(places, coming) = houses.fold(
					(0.U32, 0.U32),
					|(sum, coming_now), _, h|
						if h.side == side and h.done() {
							(sum + (s.stats.row(h.kind.to_u64()).map_ok(|r| r.room) ?? 0), coming_now + (if (h.paid > 0) 1 else 0))
						} else {
							(sum, coming_now)
						},
				)
				waiting = recruits.count_if(|r| r.side == side).to_u32_wrap()
				people = own + coming + waiting + (around.soldiers.get($i) ?? 0)
				$counted = $counted.set($i, { ..s, room: places, people }) ?? []
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	(trained, out) = houses.each_out(
		{ sides: $counted, stock, born: List.with_capacity(0), recruits },
		|id, h, acc| {
			if h.making == Stats.none {
				return (h, acc)
			}
			mine = acc.sides.get(h.side.to_u64()) ?? crash "Town.training: no side"
			row = mine.stats.row(h.making) ?? crash "Town.training: no row"
			if h.paid == 0 {
				if mine.people < mine.room and mine.stats.can(h.making) and affords(acc.stock, h.side, row.cost) {
					{ sides: all, stock: owned, born, recruits: waiting } = acc
					sides2 = all.set(h.side.to_u64(), { ..mine, people: mine.people + 1 }) ?? []
					({ ..h, paid: 1 }, { sides: sides2, stock: paid(owned, h.side, row.cost), born, recruits: waiting })
				} else {
					(h, acc)
				}
			} else if h.paid + Town.period < row.ticks {
				({ ..h, paid: h.paid + Town.period }, acc)
			} else {
				left = if (h.left == Deed.endless) h.left else h.left - 1
				next = { ..h, paid: 0, left, making: if (left == 0) Stats.none else h.making }
				door = Work.door(around.grid, h, { x: h.x, z: h.z + 1 }, id.parts().slot.plus_wrap(h.left))
				if h.making == mine.peasant {
					(next, { ..acc, born: acc.born.append({ side: h.side, hp: row.hp.to_i32_wrap(), at: door }) })
				} else {
					(next, { ..acc, recruits: acc.recruits.append({ side: h.side, row: h.making, x: door.x, z: door.z, house: id }) })
				}
			}
		},
	)
	more = out.born.fold(
		peasants,
		|all, b| if (all.len() < Town.max_peasants) all.spawn3(Work.new(b.side, b.hp, b.at)).0 else all,
	)
	{ peasants: more, houses: trained, sides: out.sides, stock: out.stock, sites, recruits: out.recruits, prices, crowd, spots, yields, done }
}

# What is owed grows by what a minute costs, in the 240 steps of the town that a minute has.
# A side that cannot pay a unit is hungry, or does not pay its mercenaries.
upkeep : Town.State, Town.Around -> Town.State
upkeep = |town, around| {
	{ peasants, houses, sides, stock, sites, recruits, prices, crowd, spots, yields, done } = town
	var $sides = sides
	var $stock = stock
	var $i = 0.U64
	count = sides.len()
	while $i < count {
		match $sides.get($i) {
			Ok(s) => {
				side = $i.to_u32_wrap()
				own = peasants.fold(0.U32, |n, _, p| if (p.side == side) n + 1 else n)
				eats = own * (s.stats.row(s.peasant).map_ok(|r| r.eats) ?? 0) + (around.eaters.get($i) ?? 0)
				pays = around.payers.get($i) ?? 0
				(food, owed_food) = dues($stock.get($i * 6) ?? 0, s.owed_food + eats)
				(gold, owed_gold) = dues($stock.get($i * 6 + 3) ?? 0, s.owed_gold + pays)
				$stock = $stock.set($i * 6, food) ?? []
				$stock = $stock.set($i * 6 + 3, gold) ?? []
				$sides = $sides.set($i, { ..s, owed_food, owed_gold, hungry: food == 0 and eats > 0, unpaid: gold == 0 and pays > 0 }) ?? []
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	# A hungry peasant loses a point of health in 5 seconds.
	fed =
		if around.tick % 100 < Town.period and $sides.any(|s| s.hungry) {
			peasants.each($sides, |p, all| if (all.get(p.side.to_u64()).map_ok(|s| s.hungry) ?? False) { ..p, hp: p.hp - 1 } else p)
		} else {
			peasants
		}
	{ peasants: fed, houses, sides: $sides, stock: $stock, sites, recruits, prices, crowd, spots, yields, done }
}

# The stock after what is due, and what stays owed. Nothing stays owed that cannot be paid.
dues : U32, U32 -> (U32, U32)
dues = |stock, owed| {
	due = owed / 240
	if (stock > due) (stock - due, owed % 240) else (0, 0)
}
