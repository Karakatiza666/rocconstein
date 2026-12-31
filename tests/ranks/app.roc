# A small example of `ranks` with `navgrid` and `Near`, and its check: a squad of 400 marches
# through a gate of 2 cells and forms again on the other side.
#
# The check: `SCENE=tests/ranks tests/determinism/run.sh x64 wasm32` builds this program, runs
# it and compares its words with golden.txt. After each 5 s the words are a hash of all
# positions and the number of soldiers that are not at their places. Then: the step after which
# every soldier was at his place, and the number of times that a soldier stood in a wall.
app [main!] {
	core: "../../packages/core/main.roc",
	navgrid: "../../packages/navgrid/main.roc",
	ranks: "../../packages/ranks/main.roc",
	pf: platform "../determinism/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.Out
import core.Near
import core.Store
import navgrid.Flows
import navgrid.Grid
import ranks.Ranks

Soldier := { x : F32, z : F32, number : U32 }.{
	pose : Soldier -> Store.Pose
	pose = |s| { x: s.x, y: s.z, angle: 0 }

	alive : Soldier -> Bool
	alive = |_| Bool.True
}

Scene : { grid : Grid, flows : Flows, near : Near.Within, army : Store(Soldier), squad : Ranks.Pose, behind : U32, tick : U64, formed : U64, stuck : U64 }

shape : Ranks.Shape
shape = Block({ files: 25, ranks: 16, file: 1, rank: 1 })

goal : Ranks.Point
goal = { x: 100, z: 47 }

# 64 x 48 cells of 2 m: a wall at x = 64 with a gate of 2 cells.
ground : Grid
ground = Grid.square({ width: 64, height: 48, cell: 2, x: 0, z: 0 })
	.stamp({ x: 32, z: 0, width: 1, height: 23 }, Wall)
	.stamp({ x: 32, z: 25, width: 1, height: 23 }, Wall)

start : U32 -> Scene
start = |seed| {
	squad = { x: 28, z: 47 + seed.to_f32(), dx: 1, dz: 0 }
	var $army = Store.with_capacity(400)
	var $number = 0.U32
	while $number < 400 {
		at = Ranks.slot(shape, $number, squad)
		$army = $army.spawn({ x: at.x, z: at.z, number: $number }).0
		$number = $number + 1
	}
	{
		grid: ground,
		flows: Flows.new(ground, { slots: 2 }),
		near: Near.within({ cell: 2, x: 0, z: 0, width: 64, height: 48, room: 400 }),
		army: $army,
		squad,
		behind: 0,
		tick: 0,
		formed: 0,
		stuck: 0,
	}
}

# 1/20 s.
step : Scene -> Scene
step = |{ grid, flows, near, army, squad, behind, tick, formed, stuck }| {
	dt = 0.05.F32
	(wanted, route) = flows.want(grid, { goal, reach: 0 })
	paths = wanted.work(grid, 1024)
	way = if (grid.open({ x: squad.x, z: squad.z }, goal)) Near else paths.way(grid, route, { x: squad.x, z: squad.z })
	moved = Ranks.march(squad, { way, to: goal, speed: Ranks.pace(3, behind, 400), turn: 2, dt })
	filled = near.fill(army)
	var $late = 0.U32
	var $stuck = stuck
	walked = army.each_out(
		{},
		|id, s, none| {
			at = { x: s.x, z: s.z }
			to = Ranks.fit(grid, moved, Ranks.slot(shape, s.number, moved))
			push = filled.push({ x: s.x, y: s.z, r: 1.0, marks: Near.all_marks, self: id })
			next = Ranks.steer(grid, { at, to, push: { x: push.x, z: push.y }, way: paths.way(grid, route, at), speed: 4.5, dt })
			({ ..s, x: next.x, z: next.z }, none)
		},
	).0
	counted = walked.fold(
		{ late: 0.U32, stuck },
		|c, _, s| {
			place = Ranks.slot(shape, s.number, moved)
			dx = place.x - s.x
			dz = place.z - s.z
			{
				late: if (dx * dx + dz * dz > 1) c.late + 1 else c.late,
				stuck: if (grid.cost({ x: s.x, z: s.z }) == Grid.wall) c.stuck + 1 else c.stuck,
			}
		},
	)
	there = moved.x == goal.x and moved.z == goal.z
	{
		grid,
		flows: paths,
		near: filled,
		army: walked,
		squad: moved,
		behind: counted.late,
		tick: tick + 1,
		formed: if (formed == 0 and there and counted.late == 0) tick + 1 else formed,
		stuck: counted.stuck,
	}
}

hash : Store(Soldier) -> U64
hash = |army|
	army.fold(
		0xcbf2_9ce4_8422_2325,
		|h, _, s| h.bitwise_xor(s.x.to_bits().to_u64()).times_wrap(0x100_0000_01b3).bitwise_xor(s.z.to_bits().to_u64()).times_wrap(0x100_0000_01b3),
	)

main! : U32 => {}
main! = |seed| {
	var $scene = start(seed)
	while $scene.tick < 1800 {
		$scene = step($scene)
		if $scene.tick % 100 == 0 {
			Out.emit!(hash($scene.army))
			Out.emit!($scene.behind.to_u64())
		}
	}
	Out.emit!($scene.formed)
	Out.emit!($scene.stuck)
}
