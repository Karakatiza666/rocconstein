app [Model, main] {
	core: "../../../../packages/core/main.roc",
	cpu: "../../../../packages/phys-cpu/main.roc",
	game: "../../../../packages/game/main.roc",
	pf: platform "../../platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import core.Game
import core.Store
import cpu.Inline
import game.Bodies
import game.Body
import game.Loop
import game.Mirror
import phys.Phys
import phys.Sim

# The copy check of `game` (cases/game has the overview): a gameplay world, a cosmetic world and a
# mirror between them.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | phys1 | (400 and 4,000 balls) an `Inline` world, a cosmetic world fed by `Mirror.phase`, a store whose bodies `Bodies` keeps, then the read of a frame: 1 step |
# | 1 | phys5 | the same with 5 steps a turn |
# | 2 | physh | phys1 with a history of 4 steps in the gameplay world (`history: 4`, `keep: 4`: the rows for `correct` and `Past` asks) |
# | 3 | fxh | phys1 with a history of 4 steps in the cosmetic world |
# | 4 | phys8 | phys1 with 8 steps a turn (a catch-up frame) |
# | 5 | physi | phys1 with columns of 4 boxes in place of the balls: resting stacks, so the CPU world has islands, contact pairs that go on from step to step and a warm start |

Model : Physics

main : App(Model)
main = App.{ cases: 6, init, turn }

# The fixed steps of each case in one turn.
steps_of : U64 -> U64
steps_of = |case| [1, 5, 1, 1, 8, 1].get(case) ?? 1

# The CPU world holds at most 4,096 bodies: 400 and 4,000 balls.
init : U64, U64 -> Model
init = |case, n| phys_start(n * 2 // 5, if (case == 2) 4 else 0, if (case == 3) 4 else 0, case == 5)

turn : Model, U64 -> Model
turn = |m, case| phys_turn(m, steps_of(case))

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

# ------------------------------------------------------------ physics (examples/pile form)

Ball := { body : Body, spec : Phys.Spec }.{
	pose : Ball -> Store.Pose
	pose = |b| { x: b.body.at.x, y: b.body.at.y, angle: 0 }

	alive : Ball -> Bool
	alive = |_b| True

	body : Ball -> Body
	body = |b| b.body

	with_body : Ball, Body -> Ball
	with_body = |b, changed| { ..b, body: changed }

	spec : Ball -> Phys.Spec
	spec = |b| b.spec
}

PW : { sim : Sim(Inline), fx : Sim(Inline), mirror : Mirror, balls : Store(Ball), contacts : U64, sparks : U64 }

PG : Game.World(PW, {}, Cue)

Physics : { game : Game.State(PW, Bool, {}, Cue), events : List(Phys.Event), sheet : Sheet, now : U64 }

balls_lens : Game.Lens(PW, Store(Ball), b, c)
balls_lens = |w, b, f| {
	(a, c) = f(w.balls, b)
	({ ..w, balls: a }, c)
}

sim_lens : Game.Lens(PW, Sim(Inline), b, c)
sim_lens = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

fx_lens : Game.Lens(PW, Sim(Inline), b, c)
fx_lens = |w, b, f| {
	(a, c) = f(w.fx, b)
	({ ..w, fx: a }, c)
}

mirror_lens : Game.Lens(PW, Mirror, b, c)
mirror_lens = |w, b, f| {
	(a, c) = f(w.mirror, b)
	({ ..w, mirror: a }, c)
}

phys_config : U32, U32 -> Phys.Config
phys_config = |n, history| { ..Phys.config(n + 1), max_steps: 8, events_cap: 128, history, keep: history }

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

# Box i of the stacks: columns of 4 boxes of 1 m, each box on the one below it.
box_spec : U64, U64 -> Phys.Spec
box_spec = |i, s| {
	col = i // 4
	{
		..ball_spec(col, s),
		shape: Box({ hx: 0.5, hy: 0.5, hz: 0.5 }),
		at: { ..Phys.identity, x: 1.2 * (col % s).to_f32(), y: 0.5 + (i % 4).to_f32(), z: 1.2 * (col // s).to_f32() },
	}
}

slab_spec : U64 -> Phys.Spec
slab_spec = |s| {
	half = 0.6 * s.to_f32() + 1
	{ kind: Static, shape: Box({ hx: half, hy: 1, hz: half }), material: 0, layer: 1, mask: 1, report: False, bullet: False, at: { ..Phys.identity, x: half - 1, y: -1, z: half - 1 } }
}

phys_start : U64, U32, U32, Bool -> Physics
phys_start = |n, history, fx_history, stacks| {
	s = side_of(if (stacks) (n + 3) // 4 else n)
	cap = n.to_u32_wrap()
	(sim, _) = start_of(phys_config(cap, history), Inline.new([])).add(slab_spec(s))
	var $balls = Store.with_capacity(n)
	var $i = 0.U64
	while $i < n {
		spec = if (stacks) box_spec($i, s) else ball_spec($i, s)
		$balls = $balls.spawn({ body: Body.new(spec.at), spec }).0
		$i = $i + 1
	}
	fx = start_of({ ..phys_config(cap, fx_history), class: Cosmetic }, Inline.new([]))
	{
		game: Game.start(phys_spec, { sim, fx, mirror: Mirror.new(cap + 1), balls: $balls, contacts: 0, sparks: 0 }),
		events: List.with_capacity(128),
		sheet: List.with_capacity(2 * n),
		now: start_ns,
	}
}

ball_only : Phys.Body, Phys.Shape -> Bool
ball_only = |_, shape|
	match shape {
		Sphere(_) => True
		_ => False
	}

mirror_balls : Mirror.Rule
mirror_balls = { layer: 1, mask: 1, report: True, take: ball_only }

phys_spec : Game.Spec(PW, Bool, {}, Cue, Lent)
phys_spec = {
	step_ns: 16666667,
	max_steps: 8,
	events: 1,
	cues: { room: 1, window: 0 },
	stores: [Game.store("balls", balls_lens)],
	phases: [
		Loop.contacts("contacts", sim_lens, |g, _, _| g.edit(|w| { ..w, contacts: w.contacts + 1 })),
		Bodies.follow("follow", balls_lens, sim_lens),
		Bodies.drive("drive", balls_lens, sim_lens),
		Mirror.phase("mirror", mirror_lens, fx_lens, |w| w.sim, mirror_balls),
		Loop.seal("seal", sim_lens),
		Loop.effects("effects", fx_lens, |g, _, _| g.edit(|w| { ..w, sparks: w.sparks + 1 })),
	],
	huds: [Game.hud("contacts", |w| w.contacts)],
	merge: |a, b| a or b,
}

phys_turn : Physics, U64 -> Physics
phys_turn = |p, k| {
	{ game, events, sheet, now } = p
	now2 = now + k * phys_spec.step_ns
	(g, x) = Game.step(phys_spec, game, { now_ns: now2, first: False, later: False }, lend(events))
	if now != start_ns and Game.steps(g) != k {
		crash "phys: a turn ran fewer steps than it owes"
	}
	drawn = draw(sheet.clear(), g.user.balls, Game.alpha(g))
	{ game: Game.sent(g), events: x.events, sheet: drawn, now: now2 }
}
