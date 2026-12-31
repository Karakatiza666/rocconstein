# A small example of `navmesh`, and its check of equal bits: 120 men and 40 carts walk over a map of
# 160 m with woods, a swamp, a road and water, in 4 groups. One goal lies in a house. A row of
# houses that touch is built at step 40, snow falls at step 80 and the ways follow at step 100, a
# house goes at step 120. At step 150 the game is saved and loaded, and from there both
# games walk on.
#
# The check: `SCENE=tests/navmesh tests/determinism/run.sh x64 wasm32` builds this program, runs it
# and compares its words with golden.txt. For each seed the words are:
#
# | Word | Meaning |
# | --- | --- |
# | 1 to 4 | a hash of all places at steps 100, 200, 300 and 400 |
# | 5 | a hash of the triangles |
# | 6 | a hash of a path for one cart |
# | 7 | the units of the loaded game that are not where those of the game that went on are, 0 |
# | 8 | the units that never arrived though a way led to their goal, 0 |
# | 9 | a hash of the triangles after 200 random changes (Changes.roc) |
# | 10, 11 | the checks in which the triangles, or a field, were not those of a ground made anew, 0 |
app [main!] {
	areas: "../../packages/areas/main.roc",
	math: "../../packages/math/main.roc",
	navmesh: "../../packages/navmesh/main.roc",
	pf: platform "../determinism/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	scene: "../../packages/scene/main.roc",
}

import pf.Out
import navmesh.Ground
import navmesh.Mesh
import navmesh.Ways
import Changes
import Town

Unit : { at : Ground.Point, spot : Ground.Spot, group : U64, class : U32, there : Bool, aim : Ways.Aim }

Scene : { ground : Ground, ways : Ways, units : List(Unit), stand : List(U32) }

side : F32
side = 160

goals : List(Ground.Point)
goals = [{ x: 150, z: 150 }, { x: 8, z: 152 }, { x: 84, z: 28 }, { x: 10, z: 8 }]

starts : List(Ground.Point)
starts = [{ x: 8, z: 8 }, { x: 150, z: 8 }, { x: 80, z: 150 }, { x: 150, z: 100 }]

start : Mesh(Town.Kind) -> Scene
start = |mesh| {
	# The house around the goal of the third group.
	(ground, target) = Town.ground(mesh).amounts("snow", [[100, 100, 100], [70, 45, 100]], [{ from: 3, until: 2 }]).build({
		corners: [{ x: 80, z: 24 }, { x: 88, z: 26 }, { x: 86, z: 34 }, { x: 78, z: 32 }],
		kind: 0,
	})
	units = List.repeat(0.U64, 160).map_with_index(
		|_, i| {
			group = i % 4
			from = starts.get(group) ?? { x: 0, z: 0 }
			wanted = { x: from.x + (i % 9).to_f32() * 0.8 - 3, z: from.z + (i / 16).to_f32() * 0.7 - 3 }
			spot = ground.spot(Ground.nowhere, wanted)
			{ at: wanted, spot, group, class: if (i % 16 >= 12) 1 else 0, there: False, aim: Ways.no_aim }
		},
	)
	{ ground, ways: Ways.new({ slots: 8 }), units, stand: [target] }
}

step : Scene, U64 -> Scene
step = |{ ground, ways, units, stand }, tick| {
	(ground1, stand1) = if tick == 40 {
		[0.U64, 1, 2, 3].fold(
			(ground, stand),
			|(g, list), i| {
				x = 60 + i.to_f32() * 6
				(g2, n) = g.build({ corners: [{ x, z: 60 }, { x: x + 6, z: 60 }, { x: x + 6, z: 66 }, { x, z: 66 }], kind: 0 })
				(g2, list.append(n))
			},
		)
	} else if tick == 80 {
		(ground.add("snow", { x0: 0, z0: 90, x1: 160, z1: 120 }, 3), stand)
	} else if tick == 100 {
		(ground.renew(), stand)
	} else if tick == 120 {
		(ground.clear(stand.get(2) ?? 0), stand)
	} else {
		(ground, stand)
	}
	var $ways = ways
	var $routes = []
	for class in [0.U32, 1] {
		for goal in goals {
			(next, route) = $ways.want(ground1, { goal, reach: 0, class })
			$ways = next
			$routes = $routes.append(route)
		}
	}
	routes = $routes
	worked = $ways.work(ground1, 300)
	{ ground: ground1, ways: worked, units: units.map(|u| walk(u, ground1, worked, routes)), stand: stand1 }
}

walk : Unit, Ground, Ways, List(Ways.Route) -> Unit
walk = |unit, ground, ways, routes| {
	route = routes.get(unit.class.to_u64() * 4 + unit.group) ?? Ways.no_route
	far = 0.5 * ground.pace(unit.spot, unit.at, unit.class)
	(ahead, aim) = ways.follow(ground, route, unit.aim, unit.spot, unit.at)
	go = |x, z| {
		next = ground.step(unit.spot, unit.at, { x: unit.at.x + x * far, z: unit.at.z + z * far }, unit.class)
		{ ..unit, at: next.at, spot: next.spot, aim }
	}
	if unit.there {
		unit
	} else {
		match ahead {
			Go(d) => go(d.x, d.z)
			Near => {
				goal = goals.get(unit.group) ?? { x: 0, z: 0 }
				(x, z) = (goal.x - unit.at.x, goal.z - unit.at.z)
				length = (x * x + z * z).sqrt()
				next = go(x / length, z / length)
				closer = length - ((goal.x - next.at.x) * (goal.x - next.at.x) + (goal.z - next.at.z) * (goal.z - next.at.z)).sqrt()
				# At the goal, or where a wall lets the unit come no closer.
				if (length < 0.6 or closer < 0.2 * far) { ..unit, there: True } else next
			}
			_ => unit
		}
	}
}

places : List(Unit) -> U64
places = |units| units.fold(1, |h, u| Town.hash(h, [u.at.x, u.at.z]))

run : Scene, U64, U64 -> Scene
run = |scene, from, to| if (from == to) scene else run(step(scene, from), from + 1, to)

main! : U32 => {}
main! = |seed| {
	mesh = Town.mesh(side, seed.to_u64())
	at100 = run(start(mesh), 0, 100)
	Out.emit!(places(at100.units))
	at150 = run(at100, 100, 150)
	# A save in the middle of changes and of work.
	(ground, g) = at150.ground.saved()
	(ways, w) = at150.ways.saved(ground)
	went_on = { ..at150, ground, ways }
	fresh = Town.ground(mesh).amounts("snow", [[100, 100, 100], [70, 45, 100]], [{ from: 3, until: 2 }])
	loaded = match fresh.restored(g) {
		Ok(ground2) => {
			units = at150.units.map(|u| { ..u, spot: ground2.spot(Ground.nowhere, u.at), aim: Ways.no_aim })
			{ ground: ground2, ways: Ways.restored(ground2, w), units, stand: at150.stand }
		}
		Err(BadSave) => {
			crash "the save does not fit"
		}
	}
	at200 = run(went_on, 150, 200)
	Out.emit!(places(at200.units))
	at300 = run(at200, 200, 300)
	Out.emit!(places(at300.units))
	at400 = run(at300, 300, 400)
	Out.emit!(places(at400.units))
	Out.emit!(Town.triangles(at400.ground, 0).plus_wrap(Town.triangles(at400.ground, 1)))
	path = match Ways.path(at400.ground, { from: { x: 150, z: 8 }, goal: { x: 8, z: 152 }, class: 1 }) {
		Ok(p) => Town.hash(p.points.len(), p.points.fold([p.time], |l, v| l.append(v.x).append(v.z)))
		Err(NoWay) => 0
	}
	Out.emit!(path)
	other = run(loaded, 150, 400)
	Out.emit!(other.units.map_with_index(|u, i| { u, v: at400.units.get(i) ?? u }).count_if(|p| p.u.at.x.to_bits() != p.v.at.x.to_bits() or p.u.at.z.to_bits() != p.v.at.z.to_bits()))
	end = run(at400, 400, 1600)
	Out.emit!(end.units.count_if(|u| !u.there and end.ground.reaches(u.spot, end.ground.spot(Ground.nowhere, goals.get(u.group) ?? u.at), u.class)))
	changed = Changes.run(seed.to_u64() + 1, 200)
	Out.emit!(changed.triangles)
	Out.emit!(changed.other_triangles)
	Out.emit!(changed.other_fields)
}
