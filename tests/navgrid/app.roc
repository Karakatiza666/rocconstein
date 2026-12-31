# A small example of `navgrid`, and its check of equal bits: 200 units in 4 groups walk over 96 by
# 96 cells with walls, each group to its goal. The ground is meadow, road and swamp, and each
# unit walks at the pace of its ground. After 100 steps a band of mud is laid, the ways follow
# at step 150, and at step 200 a wall is built across the middle. Each group is a side that
# sees around its units.
#
# The check: `SCENE=tests/navgrid tests/determinism/run.sh x64 wasm32` builds this program, runs it
# and compares its words with golden.txt. The words are a hash of all positions after each 50
# steps, and after them a hash of what the first side sees and has explored.
app [main!] {
	navgrid: "../../packages/navgrid/main.roc",
	pf: platform "../determinism/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.Out
import navgrid.Flows
import navgrid.Grid
import navgrid.Sight

Unit : { x : F32, z : F32, group : U64 }

Scene : { grid : Grid, flows : Flows, units : List(Unit) }

goals : List(Grid.Point)
goals = [{ x: 180, z: 180 }, { x: 12, z: 180 }, { x: 180, z: 12 }, { x: 12, z: 12 }]

start : U32 -> Scene
start = |seed| {
	# Meadow, road, swamp, mud and rock.
	grid = Grid.square({ width: 96, height: 96, cell: 2, x: 0, z: 0 }).paint(
		[[100], [130], [45], [30], [0]],
		|at| {
			x = (at.x / 2).floor_to_u32_try() ?? 0
			z = (at.z / 2).floor_to_u32_try() ?? 0
			if x % 24 == 12 and (z + seed) % 32 > 5 {
				4
			} else {
				(x * 7 + z * 13) % 3
			}
		},
	)
	var $units = []
	var $i = 0.U64
	while $i < 200 {
		# Each group starts at the corner across from its goal.
		group = $i % 4
		far = goals.get(3 - group) ?? { x: 0, z: 0 }
		$units = $units.append({ x: far.x + ($i % 10).to_f32() - 5, z: far.z + ($i / 40).to_f32() - 2, group })
		$i = $i + 1
	}
	{ grid, flows: Flows.new(grid, { slots: 4 }), units: $units }
}

step : Scene, U64 -> Scene
step = |{ grid, flows, units }, tick| {
	grid1 =
		if tick == 100 {
			grid.lay({ x0: 16, z0: 60, x1: 176, z1: 72 }, 3)
		} else if tick == 150 {
			grid.renew()
		} else if tick == 200 {
			grid.stamp({ x: 20, z: 47, width: 56, height: 2 }, Wall)
		} else {
			grid
		}
	var $flows = flows
	var $routes = []
	for goal in goals {
		(next, route) = $flows.want(grid1, { goal, reach: 0 })
		$flows = next
		$routes = $routes.append(route)
	}
	worked = $flows.work(grid1, 1000)
	routes = $routes
	moved = units.map(
		|u| {
			route = routes.get(u.group) ?? Flows.no_route
			to = goals.get(u.group) ?? { x: 0, z: 0 }
			dir = match worked.way(grid1, route, { x: u.x, z: u.z }) {
				Go(d) => if (grid1.open({ x: u.x, z: u.z }, to)) toward(u, to) else d
				Near => toward(u, to)
				_ => { x: 0, z: 0 }
			}
			far = 0.75 * grid1.pace({ x: u.x, z: u.z }, 0)
			{ ..u, x: u.x + dir.x * far, z: u.z + dir.z * far }
		},
	)
	{ grid: grid1, flows: worked, units: moved }
}

toward : Unit, Grid.Point -> Grid.Point
toward = |u, to| {
	dx = to.x - u.x
	dz = to.z - u.z
	length = (dx * dx + dz * dz).sqrt()
	if (length < 1) { x: 0, z: 0 } else { x: dx / length, z: dz / length }
}

# A quarter of the units adds its disc in each step.
look : Sight, List(Unit), U64 -> Sight
look = |sight, units, tick| {
	var $sight = sight
	var $i = tick % 4
	while $i < units.len() {
		u = units.get($i) ?? { x: 0, z: 0, group: 0 }
		$sight = $sight.disc(u.group.to_u32_wrap(), { x: u.x, z: u.z, r: 10.5 })
		$i = $i + 4
	}
	if (tick % 4 == 3) $sight.publish() else $sight
}

seen_hash : Sight -> U64
seen_hash = |sight|
	sight.bytes(0).fold(0xcbf2_9ce4_8422_2325, |h, b| h.bitwise_xor(b.to_u64()).times_wrap(0x100_0000_01b3))

hash : List(Unit) -> U64
hash = |units|
	units.fold(
		0xcbf2_9ce4_8422_2325,
		|h, u| h.bitwise_xor(u.x.to_bits().to_u64()).times_wrap(0x100_0000_01b3).bitwise_xor(u.z.to_bits().to_u64()).times_wrap(0x100_0000_01b3),
	)

main! : U32 => {}
main! = |seed| {
	var $scene = start(seed)
	var $sight = Sight.new({ width: 96, height: 96, cell: 2, x: 0, z: 0, sides: 4 })
	var $tick = 0.U64
	while $tick < 500 {
		$scene = step($scene, $tick)
		$sight = look($sight, $scene.units, $tick)
		$tick = $tick + 1
		if $tick % 50 == 0 {
			Out.emit!(hash($scene.units))
			Out.emit!(seen_hash($sight))
		}
	}
	arrived = $scene.units.fold(
		0.U64,
		|n, u| {
			to = goals.get(u.group) ?? { x: 0, z: 0 }
			dx = to.x - u.x
			dz = to.z - u.z
			if (dx * dx + dz * dz < 100) n + 1 else n
		},
	)
	Out.emit!(arrived)
}
