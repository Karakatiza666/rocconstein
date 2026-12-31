app [Model, main] {
	core: "../../../../packages/core/main.roc",
	net: "../../../../packages/net/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
	snapshots: "../../../../packages/snapshots/main.roc",
}

import core.Game
import core.Store
import net.Relay
import pf.App
import snapshots.Cells
import snapshots.Draft
import snapshots.Row
import snapshots.Seen
import snapshots.Snapshots

# The cases of `snapshots`, in the order of bounds.txt: the owner of a match with one other player, who
# sees 8 of the `n` units. A copy of the world, or a list of all units, would grow with `n`.
#
# | Case | Name | What a turn does |
# | --- | --- | --- |
# | 0 | owner | 30 steps with 10 states of the units that the player sees |

Unit := { x : F32 }.{
	pose : Unit -> Store.Pose
	pose = |u| { x: u.x, y: 0, angle: 0 }

	alive : Unit -> Bool
	alive = |_| True
}

World : { units : Store(Unit), pads : U64, line : Snapshots }

Model : { game : Game.State(World, {}, {}, {}), now : U64 }

main : App(Model)
main = App.{ cases: 1, init, turn }

step_ns : U64
step_ns = 16666667

at_line : Game.Lens(World, Snapshots, b, c)
at_line = |w, b, f| {
	(a, c) = f(w.line, b)
	({ ..w, line: a }, c)
}

at_units : Game.Lens(World, Store(Unit), b, c)
at_units = |w, b, f| {
	(a, c) = f(w.units, b)
	({ ..w, units: a }, c)
}

act : Game.World(World, {}, {}), U64, Snapshots.Said(U32) -> Game.World(World, {}, {})
act = |g, _, said|
	match said {
		Pad(_) => g.edit(|w| { ..w, pads: w.pads + 1 })
		_ => g
	}

shows : World, U64, Draft -> Draft
shows = |w, _, d| d.value(|row| row.num(w.pads.to_u32_wrap())).store(w.units, |_, u| u.x < 8, |row, u| row.real(u.x, 256))

spec : {} -> Game.Spec(World, {}, {}, {}, {})
spec = |{}| {
	step_ns,
	max_steps: 4,
	events: 0,
	cues: { room: 4, window: 4 },
	stores: [Game.store("units", at_units)],
	phases: [
		Snapshots.phase(
			"line",
			at_line,
			{
				pad: |_, _| 0,
				write: |row, n| row.num(n),
				read: |cells| cells.num().0,
				act,
				shows,
				apply: |w, _| w,
				mine: |w, _| w,
				own: |w, _| w,
			},
		),
		Game.run("walk", |g, _| g.over(at_units, |s| s.each({}, |u, _| { x: if (u.x < 8) u.x + 0.0001 else u.x }))),
	],
	huds: [],
	merge: |_, later| later,
}

# The owner in a room with one more player, whose bytes the case makes itself.
init : U64, U64 -> Model
init = |_, n| {
	units = List.repeat({}, n).fold_with_index(Store.with_capacity(n), |s, _, i| s.spawn({ x: i.to_f32() }).0)
	entered = Snapshots.new({ rules: 1, step_ns, every: 3, behind_ms: 100, back_ms: 250, most: 1200 }).over_room(|r| r.enter({ room: "tea", how: Make(16) }, { name: "", ready: False, pick: 0 }))
	rules = entered.room().rules()
	said = [
		Relay.welcome_hosted({ seat: 0, seats: 16, taken: 3, key: List.repeat(9, 16), next: 0 }),
		Relay.message(0, 0, Relay.card({ rules, name: "", ready: False, pick: 0 })),
		Relay.message(1, 1, Relay.card({ rules, name: "", ready: False, pick: 0 })),
		Relay.message(2, 0, Relay.start([])),
	]
	line = entered.over_room(|r| said.fold(r, |acc, b| acc.arrive(b))).frame(1).begin()
	{ game: Game.start(spec({}), { units, pads: 0, line }), now: 1 }
}

turn : Model, U64 -> Model
turn = |{ game, now }, _| frames(game, now, 30)

frames : Game.State(World, {}, {}, {}), U64, U64 -> Model
frames = |game, now, left|
	if left == 0 {
		{ game, now }
	} else {
		heard = Game.between(game, |g| g.over(at_line, |l| l.frame(now)))
		(stepped, _) = Game.step(spec({}), heard, { now_ns: now, first: {}, later: {} }, {})
		sent = Game.between(Game.sent(stepped), |g| g.over(at_line, |l| l.over_room(|r| r.outgoing().0)))
		frames(sent, now + step_ns, left - 1)
	}
