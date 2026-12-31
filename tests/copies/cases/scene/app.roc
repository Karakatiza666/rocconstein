app [Model, main] {
	assets: "../../../../packages/assets/main.roc",
	core: "../../../../packages/core/main.roc",
	cpu: "../../../../packages/phys-cpu/main.roc",
	game: "../../../../packages/game/main.roc",
	pf: platform "../../platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	save: "../../../../packages/save/main.roc",
	scene: "../../../../packages/scene/main.roc",
}

import pf.App
import core.Game
import core.Out
import core.Store
import cpu.Inline
import game.Bodies
import game.Body
import game.Loop
import phys.Phys
import phys.Sim
import save.Save
import scene.Do
import scene.Level
import scene.Ref
import scene.Table
import scene.Thing
import Depot
import Kind

# The copy check of `scene`, and a small game that starts from the level in Depot.roc.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | depot | a step of the depot: `n` guards run one plan and send events and cues, and eight crates have bodies from the rows of the level |
# | 1 | enter | the whole level of `n` things into a list, with a moved origin |
# | 2 | poses | the pose of a resolved reference, `n` times |
# | 3 | table | each row of a table of `n` rows by its number |

Model : { depot : Game.State(W, {}, Event, Cue), events : List(Phys.Event), now : U64, city : Level.Built(Kind), sheet : List(F32), post : Ref, rules : Table.Built(U64), n : U64 }

main : App(Model)
main = App.{ cases: 4, init, turn }

init : U64, U64 -> Model
init = |case, n| {
	posts = Thing.spawn(Kind.Post).named(Depot.names.post).copies(if (case == 0) 1 else n - 1, (1, 0, 0))
	city = Level.new({}).things([posts]).build()
	last = Depot.post(if (case == 0) 0 else n - 2)
	{ depot: Game.start(depot_spec, begin(if (case == 0) n else 2)), events: List.with_capacity(1024), now: 1000000000, city, sheet: List.with_capacity(n), post: last.found(city.slot(last)), rules: Table.new({}).add(List.repeat(Table.row(3), n)).build(), n }
}

turn : Model, U64 -> Model
turn = |{ depot, events, now, city, sheet, post, rules, n }, case| match case {
	0 => {
		now2 = now + depot_spec.step_ns
		(g, x) = Game.step(depot_spec, depot, { now_ns: now2, first: {}, later: {} }, Loop.lend({}, {}, Vsync, {}, events))
		{ depot: Game.sent(g), events: x.events, now: now2, city, sheet, post, rules, n }
	}
	1 => {
		sheet2 = city.placed({ ..Phys.identity, x: 5 }).enter_all(sheet.clear(), |l, row, _| l.append(row.at.x))
		if sheet2.len() != n {
			crash "enter: not every row came"
		}
		{ depot, events, now, city, sheet: sheet2, post, rules, n }
	}
	2 => {
		var $l = sheet.clear()
		var $i = 0.U64
		while $i < n {
			$l = $l.append(city.pose(post).x)
			$i = $i + 1
		}
		{ depot, events, now, city, sheet: $l, post, rules, n }
	}
	_ => { depot, events, now, city, sheet: read_table(sheet.clear(), rules), post, rules, n }
}

read_table : List(F32), Table.Built(U64) -> List(F32)
read_table = |sheet, rules| {
	var $l = sheet
	var $i = 0.U64
	while $i < rules.len() {
		$l = $l.append(rules.get($i).map_ok(|x| x.value.to_f32()) ?? 0)
		$i = $i + 1
	}
	$l
}

# ------------------------------------------------------------ the depot

Cue := [Spotted].{
	index : Cue -> U64
	index = |_| 0
}

Event := [Alarm(Store.Id)]

W : { sim : Sim(Inline), guards : Store(Guard), crates : Store(Crate), start : Phys.Pose, player : Phys.Pose, alarms : U64 }

sim : Game.Lens(W, Sim(Inline), b, c)
sim = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

guards : Game.Lens(W, Store(Guard), b, c)
guards = |w, b, f| {
	(a, c) = f(w.guards, b)
	({ ..w, guards: a }, c)
}

crates : Game.Lens(W, Store(Crate), b, c)
crates = |w, b, f| {
	(a, c) = f(w.crates, b)
	({ ..w, crates: a }, c)
}

Crate := { body : Body, row : U64, hp : U32 }.{
	body : Crate -> Body
	body = |c| c.body

	with_body : Crate, Body -> Crate
	with_body = |c, changed| { ..c, body: changed }

	spec : Crate -> Phys.Spec
	spec = |c| Depot.depot.spec(c.row)

	pose3 : Crate -> Store.Pose3
	pose3 = |c| c.body.at

	alive : Crate -> Bool
	alive = |c| c.hp > 0
}

Job := [Walk([From, To]), See]

patrol : Do.Plan(Job)
patrol = Do.loop({}).steps([
	Do.act(Job.Walk(To)),
	Do.first({}).steps([
		Do.act(Job.See),
		Do.wait(0.5),
	]),
	Do.act(Job.Walk(From)),
	Do.wait(0.25),
]).build()

Guard := { at : Phys.Pose, from : Phys.Pose, to : Phys.Pose, brain : Do.Cursor, turns : U32 }.{
	pose3 : Guard -> Store.Pose3
	pose3 = |g| g.at

	alive : Guard -> Bool
	alive = |_| True

	step : Guard, Game.Ctx({}), Phys.Pose, Out(Event, Cue) -> (Guard, Out(Event, Cue))
	step = |g, ctx, player, out| {
		(g2, out2, brain) = patrol.run(g.brain, { dt: ctx.dt, facts: { player, dt: ctx.dt } }, g, out, Guard.act)
		({ ..g2, brain }, out2)
	}

	act : Guard, Out(Event, Cue), Job, { facts : { player : Phys.Pose, dt : F32 }, ran : U32 } -> (Guard, Out(Event, Cue), Do.Answer)
	act = |g, out, job, { facts, ran: _ }| match job {
		See => if (g.at.x - facts.player.x).abs() < 7 {
			({ ..g, turns: g.turns + 1 }, out.emit(Event.Alarm(out.me())).cue(Cue.Spotted), Done)
		} else {
			(g, out, Failed)
		}
		Walk(end) => {
			goal = match end {
				From => g.from
				To => g.to
			}
			left = goal.x - g.at.x
			stride = 6 * facts.dt
			if left.abs() <= stride {
				({ ..g, at: { ..g.at, x: goal.x } }, out, Done)
			} else {
				({ ..g, at: { ..g.at, x: g.at.x + (if (left > 0) stride else -stride) } }, out, Busy)
			}
		}
	}
}

# The state of the game at the start of the level, with `n` guards.
begin : U64 -> W
begin = |n| {
	(floors, added) = Depot.depot.add_plain(Sim.start(Phys.config(64), Inline.new([])) ?? crash "the world does not take this config")
	if added != Ok({}) {
		crash "the depot does not fit into the world"
	}
	no_guards : Store(Guard)
	no_guards = Store.with_capacity3(n + 2)
	no_crates : Store(Crate)
	no_crates = Store.with_capacity3(16)
	empty = { sim: floors, guards: no_guards, crates: no_crates, start: Phys.identity, player: Phys.identity, alarms: 0 }
	w = Depot.depot.enter_all(empty, place)
	more(w, n)
}

# Copies of the first guard, up to `n`.
more : W, U64 -> W
more = |w, n| {
	first = w.guards.fold(Err(Nothing), |found, _, g| if (found.is_ok()) found else Ok(g)) ?? crash "the depot has no guard"
	var $all = w.guards
	while $all.len() < n {
		$all = $all.spawn3(first).0
	}
	{ ..w, guards: $all }
}

place : W, Level.Row(Kind), Level.Built(Kind) -> W
place = |w, row, level| match row.kind {
	Kind(Start) => { ..w, start: row.at, player: row.at }
	Kind(Guard({ from, to })) => { ..w, guards: w.guards.spawn3({ at: row.at, from: level.pose(from), to: level.pose(to), brain: patrol.start(), turns: 0 }).0 }
	Kind(Crate({ hp })) => { ..w, crates: w.crates.spawn3({ body: Body.new(row.at), row: row.number, hp }).0 }
	_ => w
}

depot_spec : Game.Spec(W, {}, Event, Cue, Loop.Lent({}, {}, {}))
depot_spec = {
	step_ns: 16666667,
	max_steps: 4,
	events: 16384,
	cues: { room: 16384, window: 0 },
	stores: [Game.store3("guards", guards), Game.store3("crates", crates)],
	phases: [
		Loop.contacts("contacts", sim, |g, _, _| g),
		Bodies.follow("follow", crates, sim),
		Game.each_out("guards", guards, |w| w.player, Guard.step),
		Game.on("events", |g, _, Alarm(_)| g.edit(|w| { ..w, alarms: w.alarms + 1 })),
		Bodies.drive("drive", crates, sim),
		Loop.seal("seal", sim),
	],
	huds: [Game.hud("alarms", |w| w.alarms)],
	merge: |_, _| {},
}

after : U64 -> W
after = |n| List.repeat({}, n).fold(Game.start(depot_spec, begin(2)), |state, _| Game.one(depot_spec, state, {}, Loop.lend({}, {}, Vsync, {}, [])).0).user

expect {
	w = begin(2)
	poses = w.guards.fold([], |l, _, g| l.append((g.at.x, g.from.x, g.to.x)))
	poses == [(-6, -6, 6), (6, 6, -6)] and w.crates.len() == 8 and w.start.z == -16
}

# Both guards walk 12 m at 6 m/s, see the player at x = 0, and are on the way back after 2.5 s.
expect {
	w = after(150)
	xs = w.guards.fold([], |l, _, g| l.append(g.at.x))
	w.alarms == 2 and w.guards.fold(True, |ok, _, g| ok and g.turns == 1) and xs.all(|x| x.abs() < 6)
}

# The crates have bodies from the rows of the level, and lie on the floor of the level.
expect after(60).crates.fold(True, |ok, _, c| ok and c.body.id().is_ok() and (c.body.at.y - 0.5).abs() < 0.05)

# The whole level as bytes and back, with a body of loaded geometry.
expect {
	hill = Thing.body({ ..Phys.solid(Loaded(Phys.Geometry.make(2, 1)), Phys.identity), kind: Static }).at(0, 0, 90)
	old = Level.new({}).things([hill, Depot.hut(3).at(1, 2, 3)]).build().rows()
	round_trip(old) and round_trip(Depot.depot.rows())
}

# The rows of a level as one value of a save.
Atlas : { rows : List(Level.Row(Kind)) }

atlas_rows : Game.Lens(Atlas, List(Level.Row(Kind)), b, c)
atlas_rows = |w, b, f| {
	(rows, c) = f(w.rows, b)
	({ rows: rows }, c)
}

read_rows : List(U8) -> Try(Level.Built(Kind), [Bad(Str)])
read_rows = |bytes| match Save.read([Save.value("level", atlas_rows)], { rows: [] }, bytes) {
	Ok(atlas) => Level.of_rows(atlas.rows)
	Err(_) => Err(Bad("no save"))
}

write_rows : List(Level.Row(Kind)) -> List(U8)
write_rows = |rows| Save.write([Save.value("level", atlas_rows)], { rows: rows })

round_trip : List(Level.Row(Kind)) -> Bool
round_trip = |rows| {
	bytes = write_rows(rows)
	match read_rows(bytes) {
		Ok(level) => level.len() > 0 and Str.inspect(level.rows()) == Str.inspect(rows) and write_rows(level.rows()) == bytes
		Err(_) => False
	}
}

# Cut bytes and rows with a cycle of owners are errors.
expect {
	bytes = write_rows(Depot.depot.rows())
	cycle = Depot.depot.rows().map(|row| { ..row, owner: Row(row.number) })
	read_rows(bytes.take_first(bytes.len() - 1)).is_err() and read_rows(write_rows(cycle)).is_err()
}

# A handle of geometry that the world does not have is refused, and so is the largest one.
expect {
	config = { ..Phys.config(4), geometry_cap: 1 }
	world = Sim.start(config, Inline.new([])) ?? crash "the world does not take this config"
	[Phys.Geometry.make(0, 0), Phys.Geometry.make(0xFFFF_FFFF, 0xFFFF_FFFF)].all(
		|g| {
			hill : Phys.Spec
			hill = { ..Phys.solid(Loaded(g), Phys.identity), kind: Static }
			world.add(hill).1.is_err()
		},
	)
}
