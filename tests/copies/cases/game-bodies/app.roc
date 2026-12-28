app [Model, main] {
	core: "../../../../packages/core/main.roc",
	cpu: "../../../../packages/phys-cpu/main.roc",
	game: "../../../../packages/game/main.roc",
	pf: platform "../../platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	roc: "nightly-2026-12-16-0107675",
}

import pf.App
import core.Game
import core.Store
import cpu.Inline
import game.Bodies
import game.Body
import game.Loop
import game.Owners
import game.Replay
import phys.Phys
import phys.Sim

# The copy check of `game` (cases/game has the overview): entities with a `Body`, their owners and their contacts.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | bodies1 | (400 and 4,000 crates) `Bodies`, `Owners` and events: each contact finds its crate and emits, each crate asks its body to move, and in each step one crate dies and a new one comes with its body |
# | 1 | bodies5 | the same with 5 steps a turn |
# | 2 | noted | bodies1 in a `WhenReady` world with `Loop.contacts_noted` |
# | 3 | replay | bodies1, each turn run by `Replay.play` |

Model : Yard

main : App(Model)
main = App.{ cases: 4, init, turn }

# The CPU world holds at most 4,096 bodies: 400 and 4,000 crates.
init : U64, U64 -> Model
init = |case, n| yard_start(n * 2 // 5, case == 2)

turn : Model, U64 -> Model
turn = |m, case|
	match case {
		1 => yard_turn(yard_spec, m, 5)
		2 => yard_turn(noted_spec, m, 1)
		3 => yard_replay(m)
		_ => yard_turn(yard_spec, m, 1)
	}

# What a frame reads of a store, in place of a draw: the place of each entity between two steps.
Sheet : List(F32)

draw : Sheet, Store(e), F32 -> Sheet where [e.pose : e -> Store.Pose]
draw = |sheet, store, alpha| store.fold_drawn(alpha, sheet, |l, _, _, at| l.append(at.x).append(at.y))

# What the frame lends to a game with physics.
Lent : Loop.Lent({}, {}, {})

lend : List(Phys.Event) -> Lent
lend = |events| Loop.lend({}, {}, Vsync, {}, events)

Cue := [Knock].{
	index : Cue -> U64
	index = |_| 0
}

start_ns : U64
start_ns = 1000000000

start_of : Phys.Config, b -> Sim(b) where [b.caps : b -> Phys.Caps]
start_of = |c, backend| Sim.start(c, backend) ?? crash "the world does not take this config"

# The side of the square grid of `n` balls.
side_of : U64 -> U64
side_of = |n| {
	var $s = 1.U64
	while $s * $s < n {
		$s = $s + 1
	}
	$s
}

ball_spec : U64, U64 -> Phys.Spec
ball_spec = |i, s| {
	kind: Dynamic,
	shape: Sphere({ r: 0.5 }),
	material: 0,
	layer: 1,
	mask: 1,
	report: True,
	bullet: False,
	at: { ..Phys.identity, x: 1.2 * (i % s).to_f32(), y: 0.5, z: 1.2 * (i // s).to_f32() },
}

slab_spec : U64 -> Phys.Spec
slab_spec = |s| {
	half = 0.6 * s.to_f32() + 1
	{ kind: Static, shape: Box({ hx: half, hy: 1, hz: half }), material: 0, layer: 1, mask: 1, report: False, bullet: False, at: { ..Phys.identity, x: half - 1, y: -1, z: half - 1 } }
}

# ------------------------------------------------------------ bodies

# A yard of crates in rows. A contact finds its crate by `Owners` and emits, a crate asks its body
# to move, and in each step the oldest crate dies and a new one falls.
Crate := { body : Body, born : U64, knocks : U64 }.{
	pose3 : Crate -> Store.Pose3
	pose3 = |c| c.body.at

	pose : Crate -> Store.Pose
	pose = |c| { x: c.body.at.x, y: c.body.at.y, angle: 0 }

	alive : Crate -> Bool
	alive = |c| c.born != dead

	body : Crate -> Body
	body = |c| c.body

	with_body : Crate, Body -> Crate
	with_body = |c, changed| { ..c, body: changed }

	spec : Crate -> Phys.Spec
	spec = |c| { ..Phys.solid(Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), c.body.at), report: True }

	# A push in each step, and the end of the crate that was born in step `oldest`.
	step : Crate, Game.Ctx(Bool), U64 -> Crate
	step = |c, _, oldest|
		if c.born == oldest {
			{ ..c, born: dead }
		} else {
			{ ..c, body: c.body.do(Push({ fx: 0.1, fy: 0, fz: 0 })) }
		}
}

dead : U64
dead = 0xFFFF_FFFF_FFFF_FFFF

YardEvent := [Knocked(Store.Id)]

YW : { sim : Sim(Inline), crates : Store(Crate), owners : Owners(Store.Id), note : Replay, oldest : U64, side : U64, knocks : U64 }

YG : Game.World(YW, YardEvent, Cue)

Yard : { game : Game.State(YW, Bool, YardEvent, Cue), events : List(Phys.Event), sheet : Sheet, now : U64, inputs : List(Bool) }

yard_sim : Game.Lens(YW, Sim(Inline), b, c)
yard_sim = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

crates_lens : Game.Lens(YW, Store(Crate), b, c)
crates_lens = |w, b, f| {
	(a, c) = f(w.crates, b)
	({ ..w, crates: a }, c)
}

owners_lens : Game.Lens(YW, Owners(Store.Id), b, c)
owners_lens = |w, b, f| {
	(a, c) = f(w.owners, b)
	({ ..w, owners: a }, c)
}

note_lens : Game.Lens(YW, Replay, b, c)
note_lens = |w, b, f| {
	(a, c) = f(w.note, b)
	({ ..w, note: a }, c)
}

yard_touch : YG, Game.Ctx(Bool), Phys.Event -> YG
yard_touch = |g, _, e|
	match e {
		Begin(p) => match g.read(|w| w.owners.of(p.b)) {
			Ok(id) => g.emit(Knocked(id)).cue(id.key(), Knock)
			Err(Nobody) => g
		}
		_ => g
	}

yard_event : YG, Game.Ctx(Bool), YardEvent -> YG
yard_event = |g, _, Knocked(id)| g.update(crates_lens, id, |c| { ..c, knocks: c.knocks + 1 }).edit(|w| { ..w, knocks: w.knocks + 1 })

# The crate that comes in a step takes the place of the one that dies. All crates start on the
# ground, so each counted turn has contacts.
yard_rules : YG, Game.Ctx(Bool) -> YG
yard_rules = |g, _| {
	(oldest, count, side) = g.read(|w| (w.oldest, w.crates.len(), w.side))
	g.spawn3(crates_lens, crate_of(oldest + count, count, side)).edit(|w| { ..w, oldest: oldest + 1 })
}

crate_of : U64, U64, U64 -> Crate
crate_of = |born, count, side| {
	at = ball_spec(born % count, side).at
	{ body: Body.new({ ..at, x: 1.2 * at.x, y: 0.5, z: 1.2 * at.z }), born, knocks: 0 }
}

yard_with : Game.Phase(YW, Bool, YardEvent, Cue, Lent) -> Game.Spec(YW, Bool, YardEvent, Cue, Lent)
yard_with = |contacts| {
	step_ns: 16666667,
	max_steps: 8,
	events: 4096,
	cues: { room: 8192, window: 0 },
	stores: [Bodies.store("crates", crates_lens, yard_sim)],
	phases: [
		contacts,
		Bodies.follow("follow", crates_lens, yard_sim),
		Game.on("events", yard_event),
		Game.run("ages", |g, c| g.over_with(crates_lens, |w| w.oldest, |s, oldest| s.each((c, oldest), |crate, (ctx, o)| crate.step(ctx, o)))),
		Game.run("rules", yard_rules),
		Bodies.drive("drive", crates_lens, yard_sim),
		Owners.fill("owners", owners_lens, |w| w.crates, |id, _| id),
		Loop.seal("seal", yard_sim),
	],
	huds: [Game.hud("knocks", |w| w.knocks)],
	merge: |a, b| a or b,
}

yard_spec : Game.Spec(YW, Bool, YardEvent, Cue, Lent)
yard_spec = yard_with(Loop.contacts("contacts", yard_sim, yard_touch))

noted_spec : Game.Spec(YW, Bool, YardEvent, Cue, Lent)
noted_spec = yard_with(Loop.contacts_noted("contacts", yard_sim, note_lens, |w| w.note, yard_touch))

yard_start : U64, Bool -> Yard
yard_start = |n, when_ready| {
	side = side_of(n)
	capacity = n.to_u32_wrap() + 16
	config = { ..Phys.config(capacity), max_steps: 8, events_cap: 2 * capacity }
	(sim, _) = start_of(if (when_ready) { ..config, latency: WhenReady({ max: 2 }) } else config, Inline.new([])).add({ ..slab_spec(side), shape: Box({ hx: 1000, hy: 1, hz: 1000 }) })
	var $crates = Store.with_capacity3(n + 4)
	var $i = 0.U64
	while $i < n {
		$crates = $crates.spawn3(crate_of($i, n, side)).0
		$i = $i + 1
	}
	{
		game: Game.start(yard_spec, { sim, crates: $crates, owners: Owners.new(capacity), note: Replay.new(4096), oldest: 0, side, knocks: 0 }),
		events: List.with_capacity(16384),
		sheet: List.with_capacity(2 * n + 8),
		now: start_ns,
		inputs: List.repeat(False, 4096),
	}
}

yard_turn : Game.Spec(YW, Bool, YardEvent, Cue, Lent), Yard, U64 -> Yard
yard_turn = |spec, y, k| {
	{ game, events, sheet, now, inputs } = y
	now2 = now + k * spec.step_ns
	(g, x) = Game.step(spec, game, { now_ns: now2, first: False, later: False }, lend(events))
	if now != start_ns and Game.steps(g) != k {
		crash "yard: a turn ran fewer steps than it owes"
	}
	drawn = draw(sheet.clear(), g.user.crates, Game.alpha(g))
	{ game: Game.sent(g), events: x.events, sheet: drawn, now: now2, inputs }
}

# One step by `Replay.play`: the list of inputs ends after it.
yard_replay : Yard -> Yard
yard_replay = |y| {
	{ game, events, sheet, now, inputs } = y
	before = Game.tick(game)
	(g, x) = Replay.play(yard_spec, game, inputs.sublist({ start: 0, len: before + 1 }), lend(events))
	if Game.tick(g) != before + 1 {
		crash "replay: a turn did not run its step"
	}
	drawn = draw(sheet.clear(), g.user.crates, 1)
	{ game: Game.sent(g), events: x.events, sheet: drawn, now, inputs }
}
