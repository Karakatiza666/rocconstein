app [Model, main] {
	core: "../../../../packages/core/main.roc",
	navgrid: "../../../../packages/navgrid/main.roc",
	ranks: "../../../../packages/ranks/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import core.Near
import core.Store
import navgrid.Flows
import navgrid.Grid
import ranks.Desk
import ranks.Ranks

# The cases of `ranks` and of `Near.within`, in the order of bounds.txt. `n` units in squads of
# 100 over 128 x 128 cells of 2 m.
#
# | Case | Name | What a frame runs |
# | --- | --- | --- |
# | 0 | march | the grid of neighbours, the squads, each unit toward its place, and new places for a squad |
# | 1 | search | the grid with marks, the nearest of the other side and `any` for each unit |

Unit := { x : F32, z : F32, number : U32, squad : U32, foes : U32 }.{
	pose3 : Unit -> Store.Pose3
	pose3 = |u| { x: u.x, y: 0, z: u.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	alive : Unit -> Bool
	alive = |_| Bool.True
}

Model : { grid : Grid, flows : Flows, near : Near.Within, army : Store(Unit), squads : List(Ranks.Pose), desk : Desk, seats : List(Store.Id), frame : U64 }

main : App(Model)
main = App.{ cases: 3, init, turn }

frames : U64
frames = 5

shape : Ranks.Shape
shape = Block({ files: 10, ranks: 10, file: 1, rank: 1 })

squad_count : U64
squad_count = 100

init : U64, U64 -> Model
init = |_, n| {
	grid = Grid.square({ width: 128, height: 128, cell: 2, x: 0, z: 0 }).stamp({ x: 64, z: 40, width: 1, height: 50 }, Wall)
	var $squads = []
	var $s = 0.U64
	while $s < squad_count {
		$squads = $squads.append({ x: ($s % 10).to_f32() * 22 + 20, z: ($s / 10).to_f32() * 22 + 20, dx: 1, dz: 0 })
		$s = $s + 1
	}
	var $army = Store.with_capacity3(n)
	var $i = 0.U64
	while $i < n {
		squad = ($i / 100 % squad_count).to_u32_wrap()
		number = ($i % 100).to_u32_wrap()
		at = Ranks.slot(shape, number, $squads.get(squad.to_u64()) ?? { x: 0, z: 0, dx: 1, dz: 0 })
		$army = $army.spawn3({ x: at.x, z: at.z, number, squad, foes: 0 }).0
		$i = $i + 1
	}
	{
		grid,
		flows: Flows.new(grid, { slots: 4 }),
		near: Near.within({ cell: 2, x: 0, z: 0, width: 128, height: 128, room: n }),
		army: $army,
		squads: $squads,
		desk: Desk.new(100),
		seats: $army.fold(List.with_capacity(n), |l, id, _| l.append(id)),
		frame: 0,
	}
}

turn : Model, U64 -> Model
turn = |m, case| run(m, case, frames)

run : Model, U64, U64 -> Model
run = |m, case, left| if (left == 0) m else run(if (case == 0) march(m) else if (case == 1) search(m) else fall(m, 0), case, left - 1)

# In each squad one unit falls, those behind it step up, and it comes back at the end of the file.
fall : Model, U64 -> Model
fall = |{ grid, flows, near, army, squads, desk, seats, frame }, first|
	if first + 100 > seats.len() {
		{ grid, flows, near, army, squads, desk, seats, frame: frame + 1 }
	} else {
		gap = ((first / 100 + frame) % 100).to_u32_wrap()
		who = seats.get(first + gap.to_u64()) ?? Store.Id.none
		(stepped, { units, end }) = Ranks.step_up(shape, seats, { first, room: 100, gap, empty: Store.Id.none }, { units: army, end: gap }, moved_up)
		fall({ grid, flows, near, army: units, squads, desk, seats: stepped.set(first + end.to_u64(), who) ?? [], frame }, first + 100)
	}

moved_up : { units : Store(Unit), end : U32 }, Store.Id, U32 -> { units : Store(Unit), end : U32 }
moved_up = |{ units, end: _ }, id, number| { units: units.update(id, |u| { ..u, number }), end: number + 10 }

march : Model -> Model
march = |{ grid, flows, near, army, squads, desk, seats, frame }| {
	goal = { x: 200, z: 128 }
	(wanted, route) = flows.want(grid, { goal, reach: 0 })
	paths = wanted.work(grid, 4096)
	moved = advance(squads, paths, grid, route, goal, 0)
	filled = near.fill3(army)
	walked = army.each_out(
		{},
		|id, u, none| {
			squad = moved.get(u.squad.to_u64()) ?? { x: 0, z: 0, dx: 1, dz: 0 }
			at = { x: u.x, z: u.z }
			to = Ranks.fit(grid, squad, Ranks.slot(shape, u.number, squad))
			push = filled.push3({ x: u.x, z: u.z, r: 0.8, marks: Near.all_marks, self: id })
			next = Ranks.steer(grid, { at, to, push, way: paths.way(grid, route, at), speed: 4.5, dt: 0.05 })
			({ ..u, x: next.x, z: next.z }, none)
		},
	).0
	# The squad 0 takes places in a look to the side.
	stood = walked.fold(desk.clear(), |d, _, u| if (u.squad == 0) d.stand({ x: u.x, z: u.z }) else d)
	seated = stood.assign(shape, { x: 20, z: 20, dx: 0, dz: 1 })
	turned = walked.each_out(0, |_, u, k| if (u.squad == 0) ({ ..u, number: seated.number(k) }, k + 1) else (u, k)).0
	{ grid, flows: paths, near: filled, army: turned, squads: moved, desk: seated, seats, frame: frame + 1 }
}

advance : List(Ranks.Pose), Flows, Grid, Flows.Route, Ranks.Point, U64 -> List(Ranks.Pose)
advance = |squads, flows, grid, route, goal, i|
	match squads.get(i) {
		Err(_) => squads
		Ok(pose) => {
			way = flows.way(grid, route, { x: pose.x, z: pose.z })
			next = Ranks.march(pose, { way, to: goal, speed: 3, turn: 2, dt: 0.05 })
			advance(squads.set(i, next) ?? [], flows, grid, route, goal, i + 1)
		}
	}

search : Model -> Model
search = |{ grid, flows, near, army, squads, desk, seats, frame }| {
	filled = near.fill_marked3(army, |u| u.squad % 2)
	searched = army.each_out(
		{},
		|_, u, none| {
			foes = (if (u.squad % 2 == 0) 2 else 1)
			at = { x: u.x, y: 0, z: u.z, r: 24, marks: foes }
			found = match filled.nearest3(at, |_| Bool.True) {
				Ok(_) => 1
				Err(None) => 0
			}
			close = if (filled.any3({ ..at, r: 8 })) 1 else 0
			shot = if (filled.first3({ x: u.x, z: u.z, dx: 0.6, dz: 0.8, far: 40, r: 0.4, marks: foes }).is_ok()) 1 else 0
			({ ..u, foes: found + close + shot }, none)
		},
	).0
	{ grid, flows, near: filled, army: searched, squads, desk, seats, frame: frame + 1 }
}
