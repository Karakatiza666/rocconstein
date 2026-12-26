app [Model, main] {
	core: "../../packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "platform/main.roc",
	phys: "../../packages/phys/main.roc",
	roc: "nightly-2026-12-16-0107675",
}

import pf.App
import core.Game
import core.Store
import cpu.Inline
import draw.Draw
import draw.Pen
import game.Link
import game.Loop
import game.Mirror
import math.Math
import phys.Phys
import phys.Sim

# The cases of the copy check (tests/copies/run.sh). The host makes the model of a case with
# 1,000 and with 10,000 entities and counts the allocations of each turn after a warm-up. A
# turn that copies a store or a world allocates more with more entities; bookkeeping does not.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | rocks1 | the B0 game form (examples/rocks): `Game.step` with 1 step, then `Draw.batch` of both stores |
# | 1 | rocks4 | the same with 4 steps a turn |
# | 2 | rocks5 | the same with 5 steps a turn (a catch-up frame, P21) |
# | 3 | rocks8 | the same with 8 steps a turn (a catch-up frame, P21) |
# | 4 | phys1 | (400 and 4,000 balls) `Loop.advance` with an `Inline` world, a cosmetic world fed by `Mirror.update`, a store that follows the bodies, then `Draw.batch`: 1 step |
# | 5 | phys5 | the same with 5 steps a turn |
# | 6 | physh | phys1 with a history of 4 steps in the gameplay world (`history: 4`, `keep: 4`: the rows for `correct` and `Past` asks) |
# | 7 | fxh | phys1 with a history of 4 steps in the cosmetic world (a known copy: bounds.txt) |
# | 8 | phys8 | phys1 with 8 steps a turn (a catch-up frame, P21: steps 5 to 8 run in the recursion of `Game.step_with`) |
# | 9 | physi | phys1 with columns of 4 boxes in place of the balls: resting stacks, so the CPU world has islands, contact pairs that go on from step to step and a warm start |
#
# The rocks of a wave live 6 to 18 steps, so each turn kills and spawns entities: `sweep`,
# `spawn` into free slots and the `free` list run in the counted turns.

Model : { rocks : Rocks, phys : Physics }

main : App(Model)
main = App.{ cases: 10, init, turn }

# The fixed steps of each case in one turn.
steps_of : U64 -> U64
steps_of = |case| [1, 4, 5, 8, 1, 5, 1, 1, 8, 1].get(case) ?? 1

init : U64, U64 -> Model
init = |case, n| {
	rocks: rocks_start(if (case < 4) n else 0),
	# The CPU world holds at most 4,096 bodies: 400 and 4,000 balls.
	phys: phys_start(if (case >= 4) n * 2 // 5 else 1, if (case == 6) 4 else 0, if (case == 7) 4 else 0, case == 9),
}

# One call of the case's turn, with the other part passed on as it is.
turn : Model, U64 -> Model
turn = |m, case| {
	{ rocks, phys } = m
	k = steps_of(case)
	if case < 4 {
		{ rocks: rocks_turn(rocks, k), phys }
	} else {
		{ rocks, phys: phys_turn(phys, k) }
	}
}

size : { width : U32, height : U32 }
size = { width: 800, height: 600 }

scene : Draw.Scene
scene = { target: 1, pipeline: 2, group: 3, view: 4, instances: 5, cells: 2, clear: { r: 0, g: 0, b: 0, a: 1 } }

start_ns : U64
start_ns = 1000000000

# ------------------------------------------------------------ rocks (examples/rocks)

field_w : F32
field_w = 800

field_h : F32
field_h = 600

shot_limit : U32
shot_limit = 2048

Rock := { x : F32, y : F32, vx : F32, vy : F32, angle : F32, spin : F32, life : F32 }.{
	pose : Rock -> Store.Pose
	pose = |r| { x: r.x, y: r.y, angle: r.angle }

	alive : Rock -> Bool
	alive = |r| r.life > 0

	step : Rock, Game.Ctx(Bool) -> Rock
	step = |r, c| { ..r, x: wrap(r.x + r.vx * c.dt, field_w), y: wrap(r.y + r.vy * c.dt, field_h), angle: r.angle + r.spin * c.dt, life: r.life - c.dt }

	draw : Rock, Pen, Store.Pose -> Pen
	draw = |_r, pen, at| pen.sprite(rock_sprite, at)
}

Shot := { x : F32, y : F32, vx : F32, vy : F32, ttl : F32 }.{
	pose : Shot -> Store.Pose
	pose = |s| { x: s.x, y: s.y, angle: 0 }

	alive : Shot -> Bool
	alive = |s| s.ttl > 0

	step : Shot, Game.Ctx(Bool) -> Shot
	step = |s, c| { ..s, x: s.x + s.vx * c.dt, y: s.y + s.vy * c.dt, ttl: s.ttl - c.dt }

	draw : Shot, Pen, Store.Pose -> Pen
	draw = |_s, pen, at| pen.sprite(shot_sprite, at)
}

RW : { rocks : Store(Rock), shots : Store(Shot), wave : U64, wave_size : U64, turret : F32 }

Rocks : { game : Game.State(RW, Bool), draw : Draw, now : U64, limit : U32 }

rock_sprite : Pen.Sprite
rock_sprite = Pen.sprite_of({ cell: 0, size: 10 })

shot_sprite : Pen.Sprite
shot_sprite = Pen.sprite_of({ cell: 1, size: 5 })

wrap : F32, F32 -> F32
wrap = |v, s| if (v < 0) v + s else if (v > s) v - s else v

rocks_lens : Game.Lens(RW, Store(Rock))
rocks_lens = { get: |w| w.rocks, over: |w, f| { ..w, rocks: f(w.rocks) } }

shots_lens : Game.Lens(RW, Store(Shot))
shots_lens = { get: |w| w.shots, over: |w, f| { ..w, shots: f(w.shots) } }

noise : U64, U64, U32 -> F32
noise = |wave, i, salt| {
	a = i.to_u32_wrap().times_wrap(2654435761).bitwise_xor(wave.to_u32_wrap().times_wrap(40503)).bitwise_xor(salt.times_wrap(0x9E3779B9))
	b = a.bitwise_xor(a.shr_zf_wrap(15)).times_wrap(2246822519)
	c = b.bitwise_xor(b.shr_zf_wrap(13)).times_wrap(3266489917)
	c.bitwise_xor(c.shr_zf_wrap(16)).shr_zf_wrap(8).to_f32() / 16777216
}

# A rock lives 6 to 18 steps of 120 a second (the B0 game: 6 to 8 seconds).
rock_of : U64, U64 -> Rock
rock_of = |wave, i| {
	heading = 6.2831853 * noise(wave, i, 1)
	speed = 20 + 60 * noise(wave, i, 2)
	{
		x: field_w * noise(wave, i, 3),
		y: field_h * noise(wave, i, 4),
		vx: speed * Math.cos(heading),
		vy: speed * Math.sin(heading),
		angle: 0,
		spin: 4 * noise(wave, i, 5) - 2,
		life: 0.05 + 0.1 * noise(wave, i, 6),
	}
}

shot_of : F32, F32 -> Shot
shot_of = |heading, ttl| {
	x: field_w / 2,
	y: field_h / 2,
	vx: 120 * Math.cos(heading),
	vy: 120 * Math.sin(heading),
	ttl,
}

# The `react` of the B0 game: a shot each step, a new wave when the field is empty.
rocks_react : RW, Game.Ctx(Bool) -> RW
rocks_react = |w0, c| {
	turret = w0.turret + 0.01
	w1 = Game.spawn({ ..w0, turret }, shots_lens, shot_of(turret + 0.05 * c.tick.to_f32(), 1000 * c.dt))
	if w1.rocks.len() > 0 {
		w1
	} else {
		next_wave(spawn_rocks(w1, 0))
	}
}

next_wave : RW -> RW
next_wave = |w| { ..w, wave: w.wave + 1 }

spawn_rocks : RW, U64 -> RW
spawn_rocks = |w, i|
	if i < w.wave_size {
		wave = w.wave
		spawn_rocks(Game.spawn(w, rocks_lens, rock_of(wave, i)), i + 1)
	} else {
		w
	}

rocks_spec : Game.Spec(RW, Bool)
rocks_spec = {
	step_ns: 8333333,
	max_steps: 8,
	stores: [Game.store("rocks", rocks_lens), Game.store("shots", shots_lens)],
	systems: [Game.system(rocks_lens, Rock.step), Game.system(shots_lens, Shot.step)],
	huds: [Game.hud("wave", |w| w.wave)],
	react: rocks_react,
	merge: |a, b| a or b,
}

rocks_start : U64 -> Rocks
rocks_start = |n| {
	limit = n.to_u32_wrap()
	{
		game: Game.start(rocks_spec, { rocks: Store.with_capacity(n), shots: Store.with_capacity(shot_limit.to_u64()), wave: 0, wave_size: n, turret: 0 }),
		draw: Draw.new(65536 + Draw.instance_bytes([limit, shot_limit])).ready(scene),
		now: start_ns,
		limit,
	}
}

rocks_turn : Rocks, U64 -> Rocks
rocks_turn = |r, k| {
	{ game, draw, now, limit } = r
	now2 = now + k * rocks_spec.step_ns
	g = Game.step(rocks_spec, game, { now_ns: now2, first: False, later: False })
	# A turn after the first runs all its steps, else the check measures less than it says.
	if now != start_ns and Game.steps(g) != k {
		crash "rocks: a turn ran fewer steps than it owes"
	}
	alpha = Game.alpha(g)
	d = draw.begin(size).batch(g.user.rocks, alpha, limit).batch(g.user.shots, alpha, shot_limit).finish()
	{ game: g, draw: d, now: now2, limit }
}

# ------------------------------------------------------------ physics (examples/pile form)

Ball := { at : Phys.Body, x : F32, y : F32 }.{
	pose : Ball -> Store.Pose
	pose = |b| { x: b.x, y: b.y, angle: 0 }

	alive : Ball -> Bool
	alive = |_b| True

	body : Ball -> Phys.Body
	body = |b| b.at

	follow : Ball, Phys.Pose -> Ball
	follow = |b, p| { ..b, x: p.x, y: p.y }

	draw : Ball, Pen, Store.Pose -> Pen
	draw = |_b, pen, at| pen.sprite(rock_sprite, at)
}

PW : { sim : Sim(Inline), fx : Sim(Inline), mirror : Mirror, balls : Store(Ball), contacts : U64, sparks : U64, limit : U32 }

Physics : { loop : Loop.State(PW, Bool), now : U64 }

balls_lens : Game.Lens(PW, Store(Ball))
balls_lens = { get: |w| w.balls, over: |w, f| { ..w, balls: f(w.balls) } }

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
	(sim0, _) = start_of(phys_config(cap, history), Inline.new([])).add(slab_spec(s))
	(sim, balls) = add_balls(sim0, Store.with_capacity(n), 0, n, s, stacks)
	fx = start_of({ ..phys_config(cap, fx_history), class: Cosmetic }, Inline.new([]))
	user = { sim, fx, mirror: Mirror.new(cap + 1), balls, contacts: 0, sparks: 0, limit: cap }
	{ loop: Loop.start(phys_spec, user, Draw.new(65536 + Draw.instance_bytes([cap])).ready(scene)), now: start_ns }
}

add_balls : Sim(Inline), Store(Ball), U64, U64, U64, Bool -> (Sim(Inline), Store(Ball))
add_balls = |w, store, i, n, s, stacks|
	if i < n {
		(w2, got) = w.add(if (stacks) box_spec(i, s) else ball_spec(i, s))
		body = got ?? Phys.Body.make(0, 0)
		(store2, _) = store.spawn({ at: body, x: 0, y: 0 })
		add_balls(w2, store2, i + 1, n, s, stacks)
	} else {
		(w, store)
	}

ball_only : Phys.Body, Phys.Shape -> Bool
ball_only = |_, shape|
	match shape {
		Sphere(_) => True
		_ => False
	}

physics : Loop.Physics(PW, Bool, {})
physics = {
	turn: |w, kind, mail| {
		{ sim, fx, mirror, balls, contacts, sparks, limit } = w
		{ sim: Link.turn(sim, kind, mail), fx: Link.turn(fx, kind, mail), mirror, balls, contacts, sparks, limit }
	},
	ready: |w| {
		{ sim, fx, mirror, balls, contacts, sparks, limit } = w
		(sim1, go) = Link.ready(sim)
		({ sim: sim1, fx, mirror, balls, contacts, sparks, limit }, go)
	},
	gate: |w, events| {
		{ sim, fx, mirror, balls, contacts, sparks, limit } = w
		(sim1, found, _) = Link.gate(sim, events)
		({ sim: sim1, fx, mirror, balls, contacts, sparks, limit }, found)
	},
	seal: |w, pen, mail, events| {
		{ sim, fx, mirror, balls, contacts, sparks, limit } = w
		(mirror1, fx1) = mirror.update(sim, fx, { layer: 1, mask: 1, report: True, take: ball_only })
		(sim1, pen1) = Link.seal(sim, pen, mail)
		(fx2, pen2, found) = Link.fx(fx1, pen1, mail, events)
		({ sim: sim1, fx: fx2, mirror: mirror1, balls, contacts, sparks, limit }, pen2, found)
	},
	react_contacts: |w, _, _| { ..w, contacts: w.contacts + 1 },
	react_fx: |w, _, _| { ..w, sparks: w.sparks + 1 },
	held: |w| w.sim.held(),
}

phys_react : PW, Game.Ctx(Bool) -> PW
phys_react = |w, _c| {
	{ sim, fx, mirror, balls, contacts, sparks, limit } = w
	{ sim, fx, mirror, balls: Link.follow(balls, sim), contacts, sparks, limit }
}

phys_spec : Game.Spec(PW, Bool)
phys_spec = {
	step_ns: 16666667,
	max_steps: 8,
	stores: [Game.store("balls", balls_lens)],
	systems: [],
	huds: [Game.hud("contacts", |w| w.contacts)],
	react: phys_react,
	merge: |a, b| a or b,
}

phys_turn : Physics, U64 -> Physics
phys_turn = |p, k| {
	{ loop, now } = p
	now2 = now + k * phys_spec.step_ns
	s = Loop.advance(phys_spec, physics, loop, { now_ns: now2, turn: Vsync, mail: {}, first: False, later: False, size })
	{ game, draw, contacts, effects, held } = s
	if now != start_ns and Game.steps(game) != k {
		crash "phys: a turn ran fewer steps than it owes"
	}
	d = draw.batch(game.user.balls, Game.alpha(game), game.user.limit).finish()
	{ loop: { game, draw: d, contacts, effects, held }, now: now2 }
}
