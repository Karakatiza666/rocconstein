app [Model, main] {
	navgrid: "../../../../packages/navgrid/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import navgrid.Flows
import navgrid.Grid
import navgrid.Sight

# The cases of `navgrid`, in the order of bounds.txt. `n` units walk over 256 x 256 cells to 16
# goals with 12 fields, so fields are evicted. A turn is `frames` frames: each asks for the
# routes, does a share of the work and reads a way for each unit.
#
# | Case | Name | What a frame also does |
# | --- | --- | --- |
# | 0 | walk | one goal changes each 4 frames |
# | 1 | build | a building is stamped or cleared |
# | 2 | sight | only `Sight`: a disc for a quarter of the units, `publish` each 4th frame, `fade` |
# | 3 | ground | two layers and snow: mud is laid and dried, snow falls and melts, `renew` each 4th frame, a pace for each unit |

Model : { nav : Grid, flows : Flows, units : List(Grid.Point), routes : List(Flows.Route), frame : U64, sight : Sight, shown : List(U8) }

main : App(Model)
main = App.{ cases: 4, init, turn }

frames : U64
frames = 8

side : U32
side = 256

goals : U64
goals = 16

init : U64, U64 -> Model
init = |case, n| {
	plain = Grid.square({ width: side, height: side, cell: 1, x: 0, z: 0 }).costs(
		|x, z| if (x % 64 == 32 and z % 32 > 3) 255 else 1 + (x + z) % 3,
	)
	grid =
		if case == 3 {
			plain.paint([[100, 100], [125, 140], [40, 25]], |at| ((at.x + at.z) / 16).floor_to_u32_try().map_ok(|v| v % 3) ?? 0)
				.layer("slope", [[100, 100], [75, 55]], |at| if (at.x > 128) 1 else 0)
				.amounts("snow", [[100, 100], [60, 60]], [{ from: 3, until: 2 }])
		} else {
			plain
		}
	var $units = List.with_capacity(n)
	var $i = 0.U64
	while $i < n {
		$units = $units.append({ x: (($i * 37) % 251).to_f32() + 0.5, z: (($i * 91) % 241).to_f32() + 0.5 })
		$i = $i + 1
	}
	{
		nav: grid,
		flows: Flows.new(grid, { slots: 12 }),
		units: $units,
		routes: List.repeat(Flows.no_route, goals),
		frame: 0,
		sight: Sight.new({ width: side, height: side, cell: 1, x: 0, z: 0, sides: 4 }),
		shown: List.repeat(0, side.to_u64() * side.to_u64()),
	}
}

turn : Model, U64 -> Model
turn = |m, case| run(m, case, frames)

run : Model, U64, U64 -> Model
run = |m, case, left| if (left == 0) m else run(if (case == 2) look(m) else step(m, case), case, left - 1)

step : Model, U64 -> Model
step = |{ nav, flows, units, routes, frame, sight, shown }, case| {
	nav1 =
		if case == 1 {
			nav.stamp({ x: 100, z: 100, width: 6, height: 6 }, if (frame % 2 == 0) Wall else Land)
		} else if case == 3 {
			x0 = ((frame * 7) % 200).to_f32()
			mud = nav.lay({ x0, z0: 100, x1: x0 + 6, z1: 106 }, if (frame % 16 < 8) 2 else 0)
			snow = mud.add("snow", { x0, z0: 130, x1: x0 + 20, z1: 150 }, if (frame % 12 < 6) 1 else -1)
			if (frame % 4 == 3) snow.renew() else snow
		} else {
			nav
		}
	# Each frame 8 of the goals are followed; which ones moves on.
	first = frame / 4
	asked = want(flows, nav1, routes, first, 0)
	worked = asked.flows.work(nav1, 4096)
	moved = walk(units, worked, nav1, asked.routes, 0)
	{ nav: nav1, flows: worked, units: moved, routes: asked.routes, frame: frame + 1, sight, shown }
}

look : Model -> Model
look = |{ nav, flows, units, routes, frame, sight, shown }| {
	added = discs(sight, units, frame % 4)
	published = if (frame % 4 == 3) added.publish() else added
	faded = published.fade(shown, 1, 16)
	{ nav, flows, units, routes, frame: frame + 1, sight: published, shown: faded }
}

discs : Sight, List(Grid.Point), U64 -> Sight
discs = |sight, units, i|
	match units.get(i) {
		Ok(u) => discs(sight.disc((i % 3).to_u32_wrap(), { x: u.x, z: u.z, r: 12 }), units, i + 4)
		Err(_) => sight
	}

want : Flows, Grid, List(Flows.Route), U64, U64 -> { flows : Flows, routes : List(Flows.Route) }
want = |flows, nav, routes, first, k|
	if k == 8 {
		{ flows, routes }
	} else {
		g = (first + k) % goals
		at = { x: ((g * 61) % 250).to_f32() + 2.5, z: ((g * 103) % 250).to_f32() + 2.5 }
		(next, route) = flows.want(nav, { goal: at, reach: if (g % 4 == 0) 3 else 0 })
		want(next, nav, routes.set(g, route) ?? [], first, k + 1)
	}

walk : List(Grid.Point), Flows, Grid, List(Flows.Route), U64 -> List(Grid.Point)
walk = |units, flows, nav, routes, i|
	match units.get(i) {
		Err(_) => units
		Ok(at) => {
			route = routes.get(i % goals) ?? Flows.no_route
			next = match flows.way(nav, route, at) {
				Go(dir) => {
					ahead = 0.2 * nav.pace(at, (i % 2).to_u32_wrap())
					{ x: at.x + dir.x * ahead, z: at.z + dir.z * ahead }
				}
				_ => at
			}
			walk(units.set(i, next) ?? [], flows, nav, routes, i + 1)
		}
	}
