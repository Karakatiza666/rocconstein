import navgrid.Grid
import rb.Store
import scene.Ref
import Deed
import Drive
import Stats
import Town
import Work

## A large town at work, for the time and the lists of a step: `n` peasants and 100 buildings.
Busy :: [].{

	## Halls, mills, storehouses, mines, barracks that train and houses, in rows.
	kinds : List(Str)
	kinds = ["hall", "mill", "storehouse", "mine", "barracks", "home", "home", "mill", "storehouse", "home"]

	game : U64 -> Drive.Game
	game = |n| {
		g = Drive.start(n.min(4000).to_u32_wrap(), { food: 1000000, wood: 1000000, stone: 1000000, gold: 1000000, iron: 1000000, coal: 1000000 })
		var $town = g.town
		var $grid = g.grid
		var $i = 0.U32
		while $i < 100 {
			name = Busy.kinds.get(($i % 10).to_u64()) ?? "home"
			x = 176 + ($i % 10).to_f32() * 18
			z = 150 + ($i // 10).to_f32() * 18
			(town, grid) = put($town, $grid, name, x, z)
			$town = town
			$grid = grid
			$i = $i + 1
		}
		# In a block south of the buildings, for any number of them.
		peasants = $town.peasants.each_out(
			{},
			|id, p, _| {
				slot = id.parts().slot
				x = 150 + (slot % 64).to_f32() * 3
				z = 340 + (slot // 64).to_f32() * 2
				({ ..p, x, z, to: { x, z } }, {})
			},
		).0
		with_houses = { town: { ..$town, peasants }, grid: $grid, flows: g.flows, guards: g.guards, tick: 0 }
		sent(sent(sent(sent(trained(with_houses), 0, "mill"), 1, "mine"), 2, ""), 3, "")
	}
}

# A building that stands, with no price and no builders.
put : Town.State, Grid, Str, F32, F32 -> (Town.State, Grid)
put = |town, grid, name, x, z| {
	side = town.sides.first() ?? crash "Busy: no side"
	kind = side.stats.number(Ref.of(name)) ?? crash "Busy: no such building"
	row = side.stats.row(kind) ?? crash "Busy: no row"
	half = row.side.to_f32() / 2
	(houses, _) = town.houses.spawn3(
		{
			kind: kind.to_u32_wrap(),
			side: 0,
			x,
			z,
			half,
			built: 1,
			need: 1,
			hp: row.hp.to_i32_wrap(),
			deposit: if (name == "mine") 3 else 0,
			making: Stats.none,
			left: 0,
			paid: 0,
			lesson: Stats.none,
			learned: 0,
			held: 0,
		},
	)
	sides = town.sides.set(0, { ..side, stats: side.stats.finish(kind) }) ?? []
	({ ..town, houses, sides }, grid.stamp(Town.footprint(x, z, half), Wall))
}

# The barracks train without end.
trained : Drive.Game -> Drive.Game
trained = |g| {
	barracks = Drive.number("barracks")
	g.town.houses.fold(g, |all, id, h| if (h.kind == barracks) Drive.obey(all, Train({ house: id, unit: Drive.number("pikeman"), count: Deed.endless })) else all)
}

# One quarter of the peasants goes to work: to the buildings of `name`, or to the wood and the
# stone.
sent : Drive.Game, U32, Str -> Drive.Game
sent = |g, quarter, name| {
	group = Drive.peasants(g).keep_if(|id| id.parts().slot % 4 == quarter)
	if name == "" {
		Drive.obey(g, Gather({ who: Many(group), site: quarter % 2 }))
	} else {
		kind = Drive.number(name)
		places = g.town.houses.fold([], |all, id, h| if (h.kind == kind) all.append(id) else all)
		places.fold_with_index(
			g,
			|all, house, at| Drive.obey(all, Use({ who: Many(group.drop_first(at * 16).take_first(16)), house })),
		)
	}
}
