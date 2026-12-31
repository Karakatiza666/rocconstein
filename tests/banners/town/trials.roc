# The rules of the town of examples/banners in small cases. `tests/banners/town.sh` runs
# `roc test` on it.
app [main!] {
	areas: "../../packages/areas/main.roc",
	assets: "../../packages/assets/main.roc",
	math: "../../packages/math/main.roc",
	navgrid: "../../packages/navgrid/main.roc",
	pf: platform "../../tests/determinism/platform/main.roc",
	phys: "../../packages/phys/main.roc",
	ranks: "../../packages/ranks/main.roc",
	rb: "../../packages/core/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../packages/scene/main.roc",
}

import navgrid.Grid
import rb.Near
import rb.Store
import Deed
import Drive
import Ground
import Town
import Work

main! : U32 => {}
main! = |_| {}

rich : Ground.Stock
rich = { food: 9000, wood: 9000, stone: 9000, gold: 9000, iron: 9000, coal: 9000 }

poor : Ground.Stock
poor = { food: 0, wood: 100, stone: 100, gold: 0, iron: 0, coal: 0 }

stock : Drive.Game, U64 -> U32
stock = |g, n| g.town.stock.get(n) ?? 0

house : Drive.Game, Str, F32, F32 -> Drive.Game
house = |g, name, x, z| Drive.obey(g, Build({ who: Many(Drive.peasants(g)), kind: Drive.number(name), x, z }))

# A game with a hall that stands, built by all its peasants.
with_hall : Drive.Game
with_hall = Drive.steps(house(Drive.start(12, rich), "hall", 256, 372), 700)

hall : Drive.Game -> Store.Id
hall = |g| Drive.house(g, "hall") ?? Store.Id.none

# A building costs its price, stands after its builders and stamps the grid.
expect {
	ordered = house(Drive.start(12, rich), "hall", 256, 372)
	done = with_hall.town.houses.fold(False, |_, _, h| h.done())
	stock(ordered, 1) == 8800 and stock(ordered, 2) == 8600 and ordered.grid.cost({ x: 256, z: 372 }) == Grid.wall and done
}

# Without the price, on a wall, or without what it needs, a building changes nothing.
expect {
	broke = house(Drive.start(3, poor), "hall", 256, 372)
	water = house(Drive.start(3, rich), "hall", 158, 246)
	early = house(Drive.start(3, rich), "home", 256, 372)
	twice = house(house(Drive.start(3, rich), "hall", 256, 372), "hall", 257, 373)
	broke.town.houses.len() == 0 and stock(broke, 1) == 100 and water.town.houses.len() == 0 and early.town.houses.len() == 0 and twice.town.houses.len() == 1
}

# A mine stands on a deposit only, and it digs what the deposit holds.
expect {
	ready = Drive.steps(house(with_hall, "storehouse", 240, 364), 900)
	g = house(ready, "mine", 256, 420)
	stood = g.town.houses.len()
	mined = Drive.steps(house(g, "mine", 232, 412), 1400)
	stood == 2 and mined.town.houses.fold(False, |found, _, h| found or h.deposit == 3) and stock(mined, 3) > stock(g, 3)
}

# Peasants carry wood to the hall, and the wood of the site gets less.
expect {
	g = Drive.obey(with_hall, Gather({ who: Many(Drive.peasants(with_hall)), site: 0 }))
	later = Drive.steps(g, 1200)
	left = later.town.sites.first().map_ok(|s| s.left) ?? 0
	stock(later, 1) > stock(g, 1) and left < 20000 and left >= 20000 - (stock(later, 1) - stock(g, 1)) - 200
}

# The steps that the first peasant is busy, from his arrival on.
busy_steps : Drive.Game, Store.Id -> U32
busy_steps = |g, id| {
	busy = |game| game.town.peasants.get(id).map_ok(|p| p.phase == Busy) ?? False
	var $g = g
	var $i = 0.U32
	while $i < 1000 and !busy($g) {
		$g = Drive.step($g)
		$i = $i + 1
	}
	var $n = 0.U32
	while $n < 1000 and busy($g) {
		$g = Drive.step($g)
		$n = $n + 1
	}
	$n
}

# A load of wood takes 60 steps of work.
expect {
	id = Drive.peasants(with_hall).first() ?? Store.Id.none
	g = Drive.obey(with_hall, Gather({ who: One(id), site: 0 }))
	busy_steps(g, id) == 60
}

# A miner brings one unit in 40 steps, not one in each step.
expect {
	ready = Drive.steps(house(with_hall, "storehouse", 240, 364), 900)
	mined = Drive.steps(house(ready, "mine", 232, 412), 1400)
	later = Drive.steps(mined, 400)
	gold = stock(later, 3) - stock(mined, 3)
	gold > 0 and gold <= 10 * Drive.peasants(mined).len().to_u32_wrap()
}

# A goal near behind a building is reached around it.
expect {
	id = Drive.peasants(with_hall).first() ?? Store.Id.none
	town = with_hall.town
	moved = town.peasants.update(id, |p| { ..Work.sent(p, Chop(0), { x: 256, z: 377.5 }), x: 256, z: 366 })
	var $g = { town: { ..town, peasants: moved }, grid: with_hall.grid, flows: with_hall.flows, guards: with_hall.guards, tick: with_hall.tick }
	var $arrived = False
	var $i = 0.U32
	while $i < 400 {
		$g = Drive.step($g)
		$arrived = $arrived or ($g.town.peasants.get(id).map_ok(|p| p.phase == Busy) ?? False)
		$i = $i + 1
	}
	$arrived
}

# Gather works on wood and stone only.
expect {
	g = Drive.obey(with_hall, Gather({ who: Many(Drive.peasants(with_hall)), site: 2 }))
	Drive.idle(g).len() == 12
}

# A unit is paid when its training begins, comes out when its time is over, and stops at 0.
expect {
	g = Drive.obey(with_hall, Train({ house: hall(with_hall), unit: Drive.number("peasant"), count: 2 }))
	begun = Drive.steps(g, 10)
	done = Drive.steps(g, 260)
	# The peasants eat as well: 3 food in these 13 seconds.
	stock(begun, 0) == stock(g, 0) - 50 and Drive.peasants(begun).len() == 12 and Drive.peasants(done).len() == 14 and stock(done, 0) <= stock(g, 0) - 100 and stock(done, 0) >= stock(g, 0) - 106
}

# Endless training goes on until the hall has no room.
expect {
	g = Drive.obey(Drive.steps(house(Drive.start(38, rich), "hall", 256, 372), 400), Train({ house: Store.Id.none, unit: Drive.number("peasant"), count: Deed.endless }))
	on = Drive.obey(g, Train({ house: hall(g), unit: Drive.number("peasant"), count: Deed.endless }))
	later = Drive.steps(on, 600)
	Drive.peasants(later).len() == 40
}

# A barracks that trains without end hands each soldier to the caller.
expect {
	g = Drive.steps(house(with_hall, "barracks", 274, 372), 900)
	barracks = Drive.house(g, "barracks") ?? Store.Id.none
	on = Drive.obey(g, Train({ house: barracks, unit: Drive.number("pikeman"), count: Deed.endless }))
	# The driver drains the list after each step, so count the steps that hand one over.
	var $next = on
	var $seen = []
	var $i = 0.U32
	while $i < 200 {
		(town, _, _) = Town.step($next.town, { tick: $next.tick, grid: $next.grid, guards: $next.guards, soldiers: [0, 0], eaters: [0, 0], payers: [0, 0], foes: [2, 1] }, $next.flows)
		$seen = $seen.concat(town.recruits)
		$next = { ..$next, town: Town.drained(town), tick: $next.tick + 1 }
		$i = $i + 1
	}
	$seen.len() >= 3 and $seen.all(|r| r.side == 0 and r.row == Drive.number("pikeman").to_u64())
}

# A lesson of a building is paid once and learned once.
expect {
	g = Drive.steps(house(with_hall, "mill", 268, 396), 600)
	mill = Drive.house(g, "mill") ?? Store.Id.none
	asked = Drive.obey(g, Learn({ house: mill, lesson: Drive.number("plough") }))
	again = Drive.obey(asked, Learn({ house: mill, lesson: Drive.number("plough") }))
	later = Drive.steps(again, 700)
	yields = later.town.sides.first().map_ok(|s| s.stats.yield(Food)) ?? 0
	repeated = Drive.obey(later, Learn({ house: mill, lesson: Drive.number("plough") }))
	stock(again, 0) == stock(g, 0) - 200 and yields == 20 and stock(repeated, 0) == stock(later, 0)
}

# Two buildings do not teach one lesson at the same time.
expect {
	one = Drive.steps(house(with_hall, "mill", 268, 396), 600)
	g = Drive.steps(house(one, "mill", 244, 396), 900)
	mills = g.town.houses.fold([], |all, id, h| if (h.kind == Drive.number("mill")) all.append(id) else all)
	first = mills.first() ?? Store.Id.none
	second = mills.get(1) ?? Store.Id.none
	asked = Drive.obey(g, Learn({ house: first, lesson: Drive.number("plough") }))
	again = Drive.obey(asked, Learn({ house: second, lesson: Drive.number("plough") }))
	mills.len() == 2 and stock(again, 0) == stock(asked, 0) and stock(asked, 0) == stock(g, 0) - 200
}

# The market takes a tenth, moves the prices and needs a market.
expect {
	without = Drive.obey(with_hall, Trade({ sell: 1, buy: 3, amount: 1000 }))
	storehouse = Drive.steps(house(with_hall, "storehouse", 240, 364), 900)
	market = Drive.steps(house(storehouse, "market", 274, 372), 900)
	traded = Drive.obey(market, Trade({ sell: 1, buy: 3, amount: 1000 }))
	too_much = Drive.obey(market, Trade({ sell: 1, buy: 3, amount: 100000 }))
	stock(without, 1) == stock(with_hall, 1)
	and stock(traded, 1) == stock(market, 1) - 1000
	and stock(traded, 3) == stock(market, 3) + 270
	and traded.town.prices == [40, 20, 40, 102, 120, 100]
	and stock(too_much, 1) == stock(market, 1)
}

# Without food the side is hungry and its peasants lose health.
expect {
	g = Drive.steps(Drive.start(6, poor), 1300)
	sick = g.town.peasants.fold(False, |_, _, p| p.hp < 40)
	(g.town.sides.first().map_ok(|s| s.hungry) ?? False) and sick
}

# Each peasant eats 1 food in a minute.
expect {
	g = Drive.steps(Drive.start(6, rich), 1200)
	stock(g, 0) == 9000 - 6
}

# Gathered food raises the stock, and a peasant at a mill farms it.
expect {
	g = Drive.steps(house(with_hall, "mill", 268, 396), 600)
	mill = Drive.house(g, "mill") ?? Store.Id.none
	at_it = Drive.obey(g, Use({ who: Many(Drive.peasants(g)), house: mill }))
	later = Drive.steps(at_it, 1200)
	stock(later, 0) > stock(at_it, 0) + 100
}

# A soldier of the other side takes a peasant and a building that no friend guards.
guarded : Drive.Game, List(U32), F32, F32 -> Drive.Game
guarded = |g, sides, x, z| {
	var $soldiers = Store.with_capacity3(4)
	for side in sides {
		($soldiers, _) = $soldiers.spawn3(Work.new(side, 1, { x, z }))
	}
	{ town, grid, flows, guards, tick } = g
	{ town, grid, flows, guards: guards.fill_marked3($soldiers, |p| p.side), tick }
}

expect {
	alone = Drive.steps(guarded(with_hall, [1], 250, 372), 100)
	friends = Drive.steps(guarded(with_hall, [0, 1], 250, 372), 100)
	early = Drive.steps(guarded(with_hall, [1], 250, 372), 40)
	sides = |g| g.town.houses.fold(9.U32, |_, _, h| h.side)
	sides(alone) == 1 and sides(friends) == 0 and sides(early) == 0 and Drive.peasants(early).len() == 12 and Drive.peasants(alone).len() < 12
}

# A building that falls leaves the grid and its side.
expect {
	id = hall(with_hall)
	(town, grid) = Town.harm(with_hall.town, with_hall.grid, id, 100000)
	town.houses.len() == 0 and grid.cost({ x: 256, z: 372 }) != Grid.wall and Town.beaten(town, 1) and !Town.beaten(town, 0)
}

# The orders of another side change nothing of this one, and an order of no side changes nothing.
expect {
	g = Drive.obey(Drive.start(3, rich), Gather({ who: Many(Drive.peasants(Drive.start(3, rich))), site: 0 }))
	(town, _) = Town.obey(g.town, g.grid, 1, Halt(Many(Drive.peasants(g))))
	(far, _) = Town.obey(g.town, g.grid, 7, Halt(Many(Drive.peasants(g))))
	busy = |state| state.peasants.fold(0.U32, |n, _, p| if (p.task == Idle) n else n + 1)
	busy(town) == 3 and busy(far) == 3 and Town.hash(town) == Town.hash(g.town) and Town.hash(far) == Town.hash(g.town)
}

# A preview says what stops a building, and an order obeys what the preview allows.
expect {
	ask = |g, name, x, z| Town.can_build(g.town, g.grid, 0, Drive.number(name).to_u64(), x, z)
	broke = { ..with_hall, town: { ..with_hall.town, stock: with_hall.town.stock.map(|_| 0) } }
	ask(with_hall, "mill", 268, 396) == Ok({})
		and ask(with_hall, "pikeman", 268, 396) == Err(Locked)
			and ask(with_hall, "mill", 256, 372) == Err(NoRoom)
				and ask(Drive.steps(house(with_hall, "storehouse", 240, 364), 900), "mine", 300, 420) == Err(NoDeposit)
					and ask(broke, "mill", 268, 396) == Err(Short)
						and Town.can_build(with_hall.town, with_hall.grid, 7, Drive.number("mill").to_u64(), 268, 396) == Err(Locked)
}

# Peasants walk to a point and stand there apart, and a point outside the land or in a wall moves nobody.
expect {
	all = Many(Drive.peasants(with_hall))
	sent = Drive.obey(with_hall, Go({ who: all, x: 290, z: 400 }))
	later = Drive.steps(sent, 1200)
	there = later.town.peasants.fold(True, |ok, _, p| ok and p.task == Idle and (p.x - 290) * (p.x - 290) + (p.z - 400) * (p.z - 400) < 25)
	same = |x, z| Town.hash(Drive.obey(with_hall, Go({ who: all, x, z })).town) == Town.hash(with_hall.town)
	there and same(-1, 400) and same(290, 100000) and same(256, 372) and same(0.0.F32 / 0, 400)
}

# A side tears down its own building only.
expect {
	id = hall(with_hall)
	(gone, grid) = Town.obey(with_hall.town, with_hall.grid, 0, Raze(id))
	(kept, _) = Town.obey(with_hall.town, with_hall.grid, 1, Raze(id))
	gone.houses.len() == 0 and grid.cost({ x: 256, z: 372 }) != Grid.wall and Town.hash(kept) == Town.hash(with_hall.town)
}
