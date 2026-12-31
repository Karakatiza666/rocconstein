app [Model, main] {
	navmesh: "../../../../packages/navmesh/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import navmesh.Ground
import navmesh.Mesh
import navmesh.Ways

# The cases of `navmesh`, in the order of bounds.txt. `n` units walk over a map of 256 m with 16
# ponds and 4 swamps to 8 goals with 8 fields. A turn is `frames` frames: each asks for the
# routes, does a share of the work, and moves each unit.
#
# | Case | Name | What a frame also does |
# | --- | --- | --- |
# | 0 | walk | nothing |
# | 1 | build | a house comes in even frames and goes in odd ones |
# | 2 | snow | snow falls or melts, `renew` each 4th frame |
# | 3 | goals | one of the goals moves each 4 frames, so fields start anew |
#
# A unit under a new house stands still here: its way out makes a list (README of `navmesh`, Limits).

Unit : { at : Ground.Point, spot : Ground.Spot, aim : Ways.Aim }

Model : { ground : Ground, ways : Ways, units : List(Unit), routes : List(Ways.Route), house : U32, frame : U64 }

main : App(Model)
main = App.{ cases: 4, init, turn }

frames : U64
frames = 8

goals : U64
goals = 8

# Squares of 12 m in rows of 5.
outlines : Mesh.Outlines(U32)
outlines = {
	squares = List.repeat(0.I32, 20).map_with_index(
		|_, i| {
			n = i.to_i32_wrap()
			(x, z) = (400 + n % 5 * 700, 500 + n // 5 * 800)
			[{ x, z }, { x: x + 192, z: z + 20 }, { x: x + 180, z: z + 200 }, { x: x - 10, z: z + 190 }]
		},
	)
	{
		side: 4096,
		points: squares.join(),
		rings: squares.map_with_index(|_, i| { first: i.to_u32_wrap() * 4, count: 4 }),
		shapes: squares.map_with_index(|_, i| { ring: i.to_u32_wrap(), rings: 1, owner: 0xFFFF_FFFF }),
		kinds: squares.map_with_index(|_, i| if (i % 5 == 4) 2 else 1),
		below: 0,
	}
}

init : U64, U64 -> Model
init = |case, n| {
	plain = Ground.new(
		Mesh.new(outlines, { side: 20, least: 2.5 }),
		{
			radii: [0.4],
			paces: |kind| if (kind == 0) [100] else if (kind == 1) [0] else [45],
			houses: [[0]],
		},
	)
	ground = if (case == 2) plain.amounts("snow", [[100], [60]], [{ from: 3, until: 2 }]) else plain
	{
		ground,
		ways: Ways.new({ slots: 8 }),
		units: List.repeat({}, n).map_with_index(
			|_, i| {
				at = { x: ((i * 37) % 251).to_f32() + 2, z: ((i * 91) % 241).to_f32() + 2 }
				{ at, spot: ground.spot(Ground.nowhere, at), aim: Ways.no_aim }
			},
		),
		routes: List.repeat(Ways.no_route, goals),
		house: 0,
		frame: 0,
	}
}

turn : Model, U64 -> Model
turn = |m, case| run(m, case, frames)

run : Model, U64, U64 -> Model
run = |m, case, left| if (left == 0) m else run(step(m, case), case, left - 1)

step : Model, U64 -> Model
step = |{ ground, ways, units, routes, house, frame }, case| {
	(ground1, house1) = if case == 1 and frame % 2 == 0 {
		x = ((frame * 13) % 200).to_f32() + 10
		ground.build({ corners: [{ x, z: 100 }, { x: x + 7, z: 101 }, { x: x + 6, z: 108 }, { x: x - 1, z: 107 }], kind: 0 })
	} else if case == 1 {
		(ground.clear(house), house)
	} else if case == 2 {
		x = ((frame * 7) % 200).to_f32()
		snow = ground.add("snow", { x0: x, z0: 100, x1: x + 20, z1: 120 }, if (frame % 12 < 6) 1 else -1)
		(if (frame % 4 == 3) snow.renew() else snow, house)
	} else {
		(ground, house)
	}
	turned = if (case == 3) frame / 4 else 0
	asked = want(ways, ground1, routes, turned, 0)
	worked = asked.ways.work(ground1, Ways.step_limit)
	moved = walk(units, worked, ground1, asked.routes, 0)
	{ ground: ground1, ways: worked, units: moved, routes: asked.routes, house: house1, frame: frame + 1 }
}

want : Ways, Ground, List(Ways.Route), U64, U64 -> { ways : Ways, routes : List(Ways.Route) }
want = |ways, ground, routes, turned, k|
	if k == goals {
		{ ways, routes }
	} else {
		g = if (k == 0) k + turned * goals else k
		goal = { x: ((g * 61) % 250).to_f32() + 2.5, z: ((g * 103) % 250).to_f32() + 2.5 }
		(next, route) = ways.want(ground, { goal, reach: 0, class: 0 })
		want(next, ground, routes.set(k, route) ?? [], turned, k + 1)
	}

walk : List(Unit), Ways, Ground, List(Ways.Route), U64 -> List(Unit)
walk = |units, ways, ground, routes, i|
	match units.get(i) {
		Err(_) => units
		Ok({ at, spot, aim }) => {
			(ahead, aim2) = if (ground.percent(spot, 0) == 0) (Wait, aim) else ways.follow(ground, routes.get(i % goals) ?? Ways.no_route, aim, spot, at)
			next = match ahead {
				Go(dir) => {
					far = 0.2 * ground.pace(spot, at, 0)
					ground.step(spot, at, { x: at.x + dir.x * far, z: at.z + dir.z * far }, 0)
				}
				_ => { at, spot }
			}
			walk(units.set(i, { at: next.at, spot: next.spot, aim: aim2 }) ?? [], ways, ground, routes, i + 1)
		}
	}
