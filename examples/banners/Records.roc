import navgrid.Flows
import navgrid.Grid
import navgrid.Sight
import save.Save
import Battle
import War

## The save of a war: the sections of a file of the package `save`. `Save.write_game` with
## `Save.write_game` with `Records.sections` writes a game. To load it, `match_of` gives the seats
## and the map, and `Save.read_game` puts the file into a new game of `War.begin` of that match.
##
## The fields of `Near` and what the phases make again in each step are not in the file.
Records :: [].{

	sections : {} -> List(Save.Section(War.W(v)))
	sections = |{}| [
		Save.part("match", |w| w.rest.war.setup, |w, _| Ok(w)),
		Save.store3("men", 16384, Battle.at_men),
		Save.store3("squads", 512, Battle.at_squads),
		Save.store3("peasants", 4096, at_peasants),
		Save.store3("houses", 512, at_houses),
		Save.store3("guns", 64, at_guns),
		Save.part("soldiers", soldiers_of, with_soldiers),
		Save.part("towns", towns_of, with_towns),
		Save.part("minds", minds_of, with_minds),
		Save.part("paths", paths_of, with_paths),
		Save.part("sight", |w| w.rest.war.sight.saved(), |w, kept| Sight.restored(kept).map_ok(|sight| with_sight(w, sight)).map_err(|_| Bad("sight"))),
	]

	## The match of a file. A file comes from outside, so a match that `War.begin` cannot begin
	## is refused.
	match_of : List(U8) -> Try(War.Match, Save.Error)
	match_of = |bytes| {
		found = Save.read([Save.part("match", |m| m, |_, kept| Ok(kept))], War.duel({ seed: 0, levels: [], swap: False }), bytes)?
		if War.can_begin(found) Ok(found) else Err(Damaged("match"))
	}
}

soldiers_of = |w| {
	{ base, army, talk: { briefs, tallies, orders, dress, .. }, .. } = w.battle
	{ base, fallen: army.fallen, seats: army.seats, briefs, tallies, orders, dress }
}

with_soldiers = |w, k| {
	{ base: _, army, field, talk } = w.battle
	Ok(
		{
			..w,
			battle: {
				base: k.base,
				army: { ..army, fallen: k.fallen, seats: k.seats },
				field,
				talk: { ..talk, briefs: k.briefs, tallies: k.tallies, orders: k.orders, dress: k.dress },
			},
		},
	)
}

towns_of = |w| {
	{ sides, stock, sites, recruits, prices, spots, yields, .. } = w.rest.war.town
	{ soldiers, eaters, payers, guns, .. } = w.rest.war
	{ sides, stock, sites, recruits, prices, spots, yields, soldiers, eaters, payers, shots: guns.shots, fired: guns.fired }
}

with_towns = |w, k| {
	war = w.rest.war
	town = { ..war.town, sides: k.sides, stock: k.stock, sites: k.sites, recruits: k.recruits, prices: k.prices, spots: k.spots, yields: k.yields }
	guns = { ..war.guns, shots: k.shots, fired: k.fired }
	Ok({ ..w, rest: { ..w.rest, war: { ..war, town, guns, soldiers: k.soldiers, eaters: k.eaters, payers: k.payers } } })
}

minds_of = |w| w.rest.war.minds

with_minds = |w, minds| Ok({ ..w, rest: { ..w.rest, war: { ..w.rest.war, minds } } })

# The grid and the fields of paths belong together: the fields are computed again from it.
paths_of = |w| {
	{ grid, flows, .. } = w.battle.field
	{ grid: grid.saved(), flows: flows.saved(grid) }
}

with_paths = |w, k| {
	field = w.battle.field
	grid = match Grid.restored(field.grid, k.grid) {
		Ok(g) => g
		Err(BadSave) => return Err(Bad("grid"))
	}
	match Flows.restored(grid, k.flows) {
		Ok(flows) => Ok({ ..w, battle: { ..w.battle, field: { ..field, grid, flows } } })
		Err(BadSave) => Err(Bad("paths"))
	}
}

with_sight = |w, sight| { ..w, rest: { ..w.rest, war: { ..w.rest.war, sight } } }

at_peasants = |w, b, f| {
	war = w.rest.war
	(peasants, c) = f(war.town.peasants, b)
	({ ..w, rest: { ..w.rest, war: { ..war, town: { ..war.town, peasants } } } }, c)
}

at_houses = |w, b, f| {
	war = w.rest.war
	(houses, c) = f(war.town.houses, b)
	({ ..w, rest: { ..w.rest, war: { ..war, town: { ..war.town, houses } } } }, c)
}

at_guns = |w, b, f| {
	war = w.rest.war
	(list, c) = f(war.guns.guns, b)
	({ ..w, rest: { ..w.rest, war: { ..war, guns: { ..war.guns, guns: list } } } }, c)
}
