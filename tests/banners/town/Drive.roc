import navgrid.Flows
import navgrid.Grid
import rb.Near
import rb.Store
import scene.Ref
import Deed
import Ground
import Going
import Land
import Nations
import Rules
import Stats
import Town
import Work

## A town without a picture: its grid, its paths and its clock, and a plan that leads one side
## from 18 peasants to the second era.
Drive :: [].{

	Game : { town : Town.State, grid : Grid, flows : Flows, guards : Near.Within, tick : U32 }

	sites : List(Work.Site)
	sites = [
		{ what: 1, x: 222, z: 360, r: 12, left: 20000 },
		{ what: 2, x: 292, z: 362, r: 8, left: 20000 },
		{ what: 3, x: 232, z: 412, r: 6, left: 1 },
		{ what: 4, x: 282, z: 412, r: 6, left: 1 },
		{ what: 5, x: 200, z: 392, r: 6, left: 1 },
	]

	stats : Str -> Stats
	stats = |nation| Stats.new(Rules.built, Nations.built, Ref.of(nation)) ?? crash "no such nation"

	start : U32, Ground.Stock -> Drive.Game
	start = |count, stock| {
		grid = Going.grid(1)
		{
			town: Town.start([Drive.stats("veldany"), Drive.stats("karsk")], [{ x: 256, z: 386, stock, peasants: count }, { x: 256, z: 120, stock, peasants: 0 }], Drive.sites),
			grid,
			flows: Flows.new(grid, { slots: 32 }),
			guards: Near.within({ cell: 2, x: 0, z: 0, width: Land.cells, height: Land.cells, room: 64 }),
			tick: 0,
		}
	}

	step : Drive.Game -> Drive.Game
	step = |g| {
		{ town, grid, flows, guards, tick } = g
		around = { tick, grid, guards, soldiers: [0, 0], eaters: [0, 0], payers: [0, 0], foes: [2, 1] }
		(next, changed, asked) = Town.step(town, around, flows)
		{ town: Town.drained(next), grid: changed, flows: asked.work(changed, 8192), guards, tick: tick + 1 }
	}

	steps : Drive.Game, U32 -> Drive.Game
	steps = |g, n| {
		var $g = g
		var $i = 0.U32
		while $i < n {
			$g = Drive.step($g)
			$i = $i + 1
		}
		$g
	}

	obey : Drive.Game, Deed -> Drive.Game
	obey = |g, deed| {
		{ town, grid, flows, guards, tick } = g
		(next, changed) = Town.obey(town, grid, 0, deed)
		{ town: next, grid: changed, flows, guards, tick }
	}

	number : Str -> U32
	number = |name| (Drive.stats("veldany").number(Ref.of(name)) ?? crash "no row ${name}").to_u32_wrap()

	peasants : Drive.Game -> List(Store.Id)
	peasants = |g| g.town.peasants.fold([], |all, id, p| if (p.side == 0) all.append(id) else all)

	idle : Drive.Game -> List(Store.Id)
	idle = |g| g.town.peasants.fold([], |all, id, p| if (p.side == 0 and p.task == Idle) all.append(id) else all)

	house : Drive.Game, Str -> Try(Store.Id, [None])
	house = |g, name| {
		kind = Drive.number(name)
		g.town.houses.find(|h| h.side == 0 and h.kind == kind)
	}

	## The buildings of the plan, in order, each with its place.
	plan : List((Str, F32, F32))
	plan = [
		("hall", 256, 372),
		("home", 246, 396),
		("mill", 268, 396),
		("storehouse", 240, 364),
		("mine", 232, 412),
		("mine", 282, 412),
		("home", 244, 408),
		("barracks", 274, 372),
		("academy", 256, 408),
	]

	## One thought of the plan: put up the next building, keep the hall busy, send the idle to
	## work, and learn the new era when it can.
	think : Drive.Game, U64 -> (Drive.Game, U64)
	think = |g, at| {
		(built, next) =
			match Drive.plan.get(at) {
				Ok((name, x, z)) => {
					count = g.town.houses.len()
					who = Drive.peasants(g).take_first(10)
					tried = Drive.obey(g, Build({ who: Many(who), kind: Drive.number(name), x, z }))
					(tried, if (tried.town.houses.len() > count) at + 1 else at)
				}
				Err(_) => (g, at)
			}
		called =
			match Drive.house(built, "hall") {
				Ok(hall) => Drive.obey(built, Train({ house: hall, unit: Drive.number("peasant"), count: Deed.endless }))
				Err(_) => built
			}
		learned =
			match Drive.house(called, "academy") {
				Ok(academy) => Drive.obey(called, Learn({ house: academy, lesson: Drive.number("new_era") }))
				Err(_) => called
			}
		(Drive.send(learned), next)
	}

	## Idle peasants finish a building that stands unfinished, else share the works: fields, the
	## mines, wood and stone.
	send : Drive.Game -> Drive.Game
	send = |g| {
		unfinished = g.town.houses.find(|h| h.side == 0 and h.built < h.need)
		Drive.idle(g).fold(
			g,
			|all, id| {
				n = id.parts().slot % 8
				match unfinished {
					Ok(half) => Drive.obey(all, Use({ who: One(id), house: half }))
					Err(_) => {
						mill = Drive.house(all, "mill")
						mines = all.town.houses.fold([], |m, h_id, h| if (h.side == 0 and h.deposit != 0) m.append(h_id) else m)
						match (n, mill, mines.first(), mines.get(1)) {
							(0, Ok(m), _, _) | (1, Ok(m), _, _) | (2, Ok(m), _, _) => Drive.obey(all, Use({ who: One(id), house: m }))
							(3, _, Ok(m), _) => Drive.obey(all, Use({ who: One(id), house: m }))
							(4, _, _, Ok(m)) => Drive.obey(all, Use({ who: One(id), house: m }))
							(5, _, _, _) => Drive.obey(all, Gather({ who: One(id), site: 1 }))
							_ => Drive.obey(all, Gather({ who: One(id), site: 0 }))
						}
					}
				}
			},
		)
	}
}
