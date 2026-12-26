app [Model, main] {
	core: "../../packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	hunt: "../../examples/prophunt/hunt/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "platform/main.roc",
	phys: "../../packages/phys/main.roc",
	worker: "../../packages/phys-worker/main.roc",
	roc: "nightly-2026-12-16-0107675",
}

import pf.App
import core.Game
import core.Store
import cpu.CpuWorld
import cpu.Inline
import draw.Draw
import draw.Pen
import game.Link
import game.Loop
import game.Mirror
import hunt.Hunt
import math.Math
import phys.Phys
import phys.Sim
import phys.Wire
import worker.Service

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
# | 7 | fxh | phys1 with a history of 4 steps in the cosmetic world |
# | 8 | phys8 | phys1 with 8 steps a turn (a catch-up frame, P21: steps 5 to 8 run in the recursion of `Game.step_with`) |
# | 9 | physi | phys1 with columns of 4 boxes in place of the balls: resting stacks, so the CPU world has islands, contact pairs that go on from step to step and a warm start |
# | 10 | pile | the examples/pile form (2D): a gameplay world where a ball drops every 15 steps (at most 40, then the oldest drops again), with a kick each 90 steps, and a cosmetic world of 12 chips that mirrors of the balls push. A turn is 100 frames of 1 step: the warm-up (600 steps) drops the 40 balls, and in the counted turns (800 steps) the oldest ball drops again each 15 steps onto a pile that the kicks stir, as in the late turns of the browser check. It does not use the entity count |
# | 11 | pilerm | pile, but the oldest ball is removed and a new one added in place of the drop again: each drop after the first 40 is a `Sim.remove` in the gameplay world and in the cosmetic world (its mirror) |
# | 13 | fxcpu | the effects world of examples/prophunt with no WebGPU (the `nogpu` run of its browser check): a cosmetic `Inline` world of 96 bodies (40 debris, 12 decorations, the room) with mirrors of the props of a gameplay world (the arena of `Hunt`). The hunter walks and shoots; each hit puts 8 debris at the hit and kicks them, so the debris pile up at the props. A turn is 150 frames of 1 step. The warm-up (900 steps) has no shot, as the warm-up of the browser check; in the counted turns (1,200 steps, the turns of the browser check) the debris make piles with more solver points than any step before: up to about 400, more than 4 a slot (perf-010: the `nogpu` run failed in some runs with a turn of 3 allocations, the cache of solver points grew). It does not use the entity count |
# | 12 | physf | physi with no game around it, on a backend that runs `phys-worker`'s `Service` with each step in parts on one lane (`Service.here`: `begin`, the parts, `resume`, as a host with a pool runs them), with bounds that fork both phases: the parts are written into the answers of the step before |
#
# The rocks of a wave live 6 to 18 steps, so each turn kills and spawns entities: `sweep`,
# `spawn` into free slots and the `free` list run in the counted turns.

Model : { rocks : Rocks, phys : Physics, pile : Pile, forked : List(Forked), fxcpu : FxCpu }

main : App(Model)
main = App.{ cases: 14, init, turn }

# The fixed steps of each case in one turn.
steps_of : U64 -> U64
steps_of = |case| [1, 4, 5, 8, 1, 5, 1, 1, 8, 1, 1, 1, 1, 1].get(case) ?? 1

init : U64, U64 -> Model
init = |case, n| {
	rocks: rocks_start(if (case < 4) n else 0),
	# The CPU world holds at most 4,096 bodies: 400 and 4,000 balls.
	phys: phys_start(if (case >= 4 and case < 10) n * 2 // 5 else 1, if (case == 6) 4 else 0, if (case == 7) 4 else 0, case == 9),
	pile: pile_start(case == 11, n),
	forked: [forked_start(if (case == 12) n * 2 // 5 else 4)],
	fxcpu: fxcpu_start(n),
}

# One call of the case's turn, with the other part passed on as it is.
turn : Model, U64 -> Model
turn = |m, case| {
	{ rocks, phys, pile, forked, fxcpu } = m
	k = steps_of(case)
	if case < 4 {
		{ rocks: rocks_turn(rocks, k), phys, pile, forked, fxcpu }
	} else if case < 10 {
		{ rocks, phys: phys_turn(phys, k), pile, forked, fxcpu }
	} else if case == 10 or case == 11 {
		{ rocks, phys, pile: pile_turn(pile, pile_frames), forked, fxcpu }
	} else if case == 12 {
		{ rocks, phys, pile, forked: forked_turn(forked), fxcpu }
	} else {
		{ rocks, phys, pile, forked, fxcpu: fxcpu_turn(fxcpu, fx_frames) }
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

# ------------------------------------------------------------ pile (examples/pile)

# The frames of one turn of the pile case.
pile_frames : U64
pile_frames = 100

ball_cap : U64
ball_cap = 40

ball_every : U64
ball_every = 15

chip_count : U64
chip_count = 12

Chip := { at : Phys.Body, x : F32, y : F32 }.{
	pose : Chip -> Store.Pose
	pose = |c| { x: c.x, y: c.y, angle: 0 }

	alive : Chip -> Bool
	alive = |_c| True

	body : Chip -> Phys.Body
	body = |c| c.at

	follow : Chip, Phys.Pose -> Chip
	follow = |c, p| { ..c, x: p.x, y: p.y }

	draw : Chip, Pen, Store.Pose -> Pen
	draw = |_c, pen, at| pen.sprite(shot_sprite, at)
}

Drop := { at : Phys.Body, serial : U64, x : F32, y : F32, gone : Bool }.{
	pose : Drop -> Store.Pose
	pose = |b| { x: b.x, y: b.y, angle: 0 }

	alive : Drop -> Bool
	alive = |b| !b.gone

	body : Drop -> Phys.Body
	body = |b| b.at

	follow : Drop, Phys.Pose -> Drop
	follow = |b, p| { ..b, x: p.x, y: p.y }

	draw : Drop, Pen, Store.Pose -> Pen
	draw = |_b, pen, at| pen.sprite(rock_sprite, at)
}

PileW : { sim : Sim(Inline), fx : Sim(Inline), mirror : Mirror, handles : List(Phys.Body), spawned : U64, drops : Store(Drop), chips : Store(Chip), contacts : U64, removes : Bool }

Pile : { loop : Loop.State(PileW, Bool), now : U64 }

drops_lens : Game.Lens(PileW, Store(Drop))
drops_lens = { get: |w| w.drops, over: |w, f| { ..w, drops: f(w.drops) } }

chips_lens : Game.Lens(PileW, Store(Chip))
chips_lens = { get: |w| w.chips, over: |w, f| { ..w, chips: f(w.chips) } }

pile_config : Phys.Config
pile_config = { ..Phys.config(64), dims: D2, hash_every: 1, events_cap: 128 }

pile_fx_config : Phys.Config
pile_fx_config = { ..Phys.config(80), dims: D2, class: Cosmetic, events_cap: 128 }

solid : Phys.Kind, Phys.Shape, F32, F32 -> Phys.Spec
solid = |kind, shape, x, y| { kind, shape, material: 0, layer: 1, mask: 1, report: True, bullet: False, at: { ..Phys.identity, x, y } }

# The floor and the two walls.
room : Sim(b) -> Sim(b)
room = |s| {
	(s1, _) = s.add(solid(Static, Box({ hx: 10.0, hy: 1.0, hz: 2.0 }), 0.0, -1.0))
	(s2, _) = s1.add(solid(Static, Box({ hx: 1.0, hy: 8.0, hz: 2.0 }), -6.0, 6.0))
	(s3, _) = s2.add(solid(Static, Box({ hx: 1.0, hy: 8.0, hz: 2.0 }), 6.0, 6.0))
	s3
}

no_body : Phys.Body
no_body = Phys.Body.make(0, 0xFFFFFFFF)

drop_x : U64 -> F32
drop_x = |n| (n * 7 % 17).to_f32() / 2 - 4

# The script of examples/pile: a new ball every `ball_every` steps, and a kick now and then.
# When there are `ball_cap` balls, the oldest one drops again from the top, or with `removes`
# it is removed and a new ball takes its place.
pile_script : Sim(Inline), U64, U64, List(Phys.Body), Bool -> (Sim(Inline), Phys.Body)
pile_script = |s, tick, spawned, handles, removes| {
	kicked = if (tick % 90 == 45) handles.get((spawned + 3) % ball_cap) ?? no_body else no_body
	s2 = s.drive(kicked, Kick({ ix: 1.0, iy: 6.0, iz: 0.0 }))
	if tick % ball_every != 1 {
		(s2, Phys.Body.make(0, 0))
	} else if spawned >= ball_cap and !removes {
		oldest = handles.get(spawned % ball_cap) ?? no_body
		(s2.drive(oldest, Place({ ..Phys.identity, x: drop_x(spawned), y: 8.0 })), oldest)
	} else {
		left = if (spawned >= ball_cap) s2.remove(handles.get(spawned % ball_cap) ?? no_body) else s2
		(s3, got) = left.add(solid(Dynamic, Sphere({ r: 0.4 }), drop_x(spawned), 8.0))
		(s3, got ?? Phys.Body.make(0, 0))
	}
}

pile_poke : List(a), U64, a -> List(a)
pile_poke = |list, i, v|
	if i < list.len() {
		list.set(i, v) ?? []
	} else {
		list
	}

pile_react : PileW, Game.Ctx(Bool) -> PileW
pile_react = |w, c| {
	{ sim, fx, mirror, handles, spawned, drops, chips, contacts, removes } = w
	(sim1, body) = pile_script(sim, c.tick, spawned, handles, removes)
	add = c.tick % ball_every == 1
	newest = if (add) body else handles.get(spawned % ball_cap) ?? body
	handles1 = pile_poke(handles, spawned % ball_cap, newest)
	spawned1 = if (add) spawned + 1 else spawned
	oldest = if (spawned1 > ball_cap) spawned1 - ball_cap else 0
	retired = drops.each(oldest, |d, before| { ..d, gone: d.serial < before })
	drop : Drop
	drop = { at: body, serial: spawned, x: -100, y: -100, gone: !add }
	(grown, _) = retired.spawn(drop)
	{ sim: sim1, fx, mirror, handles: handles1, spawned: spawned1, drops: Link.follow(grown, sim1), chips: Link.follow(chips, fx), contacts, removes }
}

pile_physics : Loop.Physics(PileW, Bool, {})
pile_physics = {
	turn: |w, kind, mail| {
		{ sim, fx, mirror, handles, spawned, drops, chips, contacts, removes } = w
		{ sim: Link.turn(sim, kind, mail), fx: Link.turn(fx, kind, mail), mirror, handles, spawned, drops, chips, contacts, removes }
	},
	ready: |w| {
		{ sim, fx, mirror, handles, spawned, drops, chips, contacts, removes } = w
		(sim1, go) = Link.ready(sim)
		({ sim: sim1, fx, mirror, handles, spawned, drops, chips, contacts, removes }, go)
	},
	gate: |w, events| {
		{ sim, fx, mirror, handles, spawned, drops, chips, contacts, removes } = w
		(sim1, found, _) = Link.gate(sim, events)
		({ sim: sim1, fx, mirror, handles, spawned, drops, chips, contacts, removes }, found)
	},
	seal: |w, pen, mail, events| {
		{ sim, fx, mirror, handles, spawned, drops, chips, contacts, removes } = w
		(mirror1, fx1) = mirror.update(sim, fx, { layer: 1, mask: 1, report: True, take: ball_only })
		(sim1, pen1) = Link.seal(sim, pen, mail)
		(fx2, pen2, found) = Link.fx(fx1, pen1, mail, events)
		({ sim: sim1, fx: fx2, mirror: mirror1, handles, spawned, drops, chips, contacts, removes }, pen2, found)
	},
	react_contacts: |w, _, _| { ..w, contacts: w.contacts + 1 },
	react_fx: |w, _, _| w,
	held: |w| w.sim.held(),
}

pile_spec : Game.Spec(PileW, Bool)
pile_spec = {
	step_ns: 16666667,
	max_steps: 4,
	stores: [Game.store("drops", drops_lens), Game.store("chips", chips_lens)],
	systems: [],
	huds: [Game.hud("contacts", |w| w.contacts)],
	react: pile_react,
	merge: |a, b| a or b,
}

add_chips : Sim(Inline), Store(Chip), U64 -> (Sim(Inline), Store(Chip))
add_chips = |fx, chips, i|
	if i < chip_count {
		x = i.to_f32() * 0.8 - 4.4
		(fx1, got) = fx.add(solid(Dynamic, Box({ hx: 0.17, hy: 0.17, hz: 0.17 }), x, 0.2))
		(chips1, _) = chips.spawn({ at: got ?? Phys.Body.make(0, 0), x, y: 0.2 })
		add_chips(fx1, chips1, i + 1)
	} else {
		(fx, chips)
	}

first_removal : Sim(b), F32 -> Sim(b)
first_removal = |s, y| {
	(s1, got) = s.add(solid(Dynamic, Sphere({ r: 0.4 }), 0.0, y))
	s1.remove(got ?? no_body)
}

pile_start : Bool, U64 -> Pile
pile_start = |removes, n| {
	made = room(start_of(pile_config, Inline.new([])))
	# The first removal of a world copies its removal ring once (a constant list of
	# `Bodies.new`). `pilerm` does it here, so the counted turns show the cost of each removal.
	# The height is a run-time value: else the compiler makes the whole world a constant.
	sim = if (removes) first_removal(made, n.to_f32()) else made
	(fx, chips) = add_chips(room(start_of(pile_fx_config, Inline.new([]))), Store.with_capacity(chip_count), 0)
	user = { sim, fx, mirror: Mirror.new(pile_config.capacity), handles: List.repeat(Phys.Body.make(0, 0), ball_cap), spawned: 0, drops: Store.with_capacity(ball_cap + 1), chips, contacts: 0, removes }
	{ loop: Loop.start(pile_spec, user, Draw.new(65536 + Draw.instance_bytes([64, 16])).ready(scene)), now: start_ns }
}

pile_turn : Pile, U64 -> Pile
pile_turn = |p, frames| {
	var $p = p
	var $f = 0.U64
	while $f < frames {
		{ loop, now } = $p
		now2 = now + pile_spec.step_ns
		s = Loop.advance(pile_spec, pile_physics, loop, { now_ns: now2, turn: Vsync, mail: {}, first: False, later: False, size })
		{ game, draw, contacts, effects, held } = s
		d = draw.batch(game.user.drops, Game.alpha(game), 64).batch(game.user.chips, Game.alpha(game), 16).finish()
		$p = { loop: { game, draw: d, contacts, effects, held }, now: now2 }
		$f = $f + 1
	}
	$p
}

# Case 12 (physf): the stacks of physi on `Here`, a backend that runs the service of
# phys-worker with each step in parts (`Service.here`). The world is in a list of one, so that
# the model record stays small.

Forked : { sim : Sim(Here) }

## Bounds that fork the narrow phase and the solve of the stacks at 400 and 4,000 boxes.
forked_bounds : CpuWorld.Forks
forked_bounds = { ..CpuWorld.pooled, pairs: 64, points: 64 }

forked_start : U64 -> Forked
forked_start = |n| {
	s = side_of((n + 3) // 4)
	(sim0, _) = start_of(phys_config(n.to_u32_wrap(), 0), Here.new(forked_bounds)).add(slab_spec(s))
	var $sim = sim0
	var $i = 0.U64
	while $i < n {
		(sim1, _) = $sim.add(box_spec($i, s))
		$sim = sim1
		$i = $i + 1
	}
	{ sim: $sim }
}

forked_turn : List(Forked) -> List(Forked)
forked_turn = |list| {
	none = { sim: start_of(Phys.config(1), Here.new(forked_bounds)) }
	match list.replace(0, none) {
		Ok({ list: rest, prev }) => {
			{ sim } = prev
			(s1, _) = sim.turn(Vsync).take({}).gate()
			(s2, _) = s1.seal({})
			rest.set(0, { sim: s2.take({}) }) ?? []
		}
		Err(_) => list
	}
}

## A backend that runs the service of a Worker with its steps in parts, here: the answers of
## `Service.here` are copied into `got`, as a host copies them into the mail of the frame.
## `got` starts with one byte that is not read: `concat` onto an empty list would give the
## answer list itself, which the service keeps, and its next step would then copy it.
Here :: { service : Service, lane : CpuWorld.Lane, got : List(U8), arrivals : List(Wire.Arrival) }.{
	new : CpuWorld.Forks -> Here
	new = |forks| {
		service = (Service.start([]) ?? crash "no start").with_forks(forks)
		{ service, lane: Service.lane([]), got: List.with_capacity(65536).append(0), arrivals: List.with_capacity(8) }
	}

	caps : Here -> Phys.Caps
	caps = |_| CpuWorld.caps

	send : Here, p, U64, List(U8) -> (Here, p)
	send = |b, pen, step, batch| {
		{ service, lane, got, arrivals } = b
		start = got.len()
		(service2, lane2, answer) = Service.here(service, lane, batch)
		got2 = got.concat(answer)
		({ service: service2, lane: lane2, got: got2, arrivals: arrivals.append({ stamp: step, status: 200, at: start, len: answer.len().to_u32_wrap() }) }, pen)
	}

	take : Here, m, a, (a, Wire.Arrival, Wire.Bytes -> a) -> (Here, a)
	take = |b, _mail, acc, f| {
		{ service, lane, got, arrivals } = b
		if arrivals.is_empty() {
			return ({ service, lane, got, arrivals }, acc)
		}
		src = Wire.Bytes.new(got)
		acc2 = arrivals.fold(acc, |a, arrival| f(a, arrival, src))
		({ service, lane, got: got.take_first(1), arrivals: arrivals.clear() }, acc2)
	}
}

# ------------------------------------------------------------ fxcpu (examples/prophunt, nogpu)

# Case 13 (fxcpu): the effects world of examples/prophunt on the CPU of the main thread, with
# the configs, bodies, mirror rule and bursts of examples/prophunt/app.roc. The gameplay world
# is the arena of `Hunt` in an `Inline` world, as world a of the local mode (there in a Worker).

hunt_base : Phys.Config
hunt_base = { ..Phys.config(32), dims: D2, keep: 32, hash_every: 1, events_cap: 64, asks_cap: 8, latency: Fixed(2), out: { poses: All, velocities: True } }

hunt_fx_config : Phys.Config
hunt_fx_config = { ..Phys.config(96), dims: D2, class: Cosmetic, latency: Fixed(2), events_cap: 64, asks_cap: 4 }

debris_count : U64
debris_count = 40

decor_count : U64
decor_count = 12

burst_size : U64
burst_size = 8

debris_spec : Phys.Spec
debris_spec = { kind: Dynamic, shape: Box({ hx: 0.1, hy: 0.1, hz: 0.1 }), material: 0, layer: 2, mask: 3, report: True, bullet: False, at: { ..Phys.identity, x: 0.0, y: -30.0 } }

decor_spec : Phys.Spec
decor_spec = { ..debris_spec, shape: Box({ hx: 0.15, hy: 0.15, hz: 0.15 }), report: False }

hunt_wall : F32, F32, F32, F32 -> Phys.Spec
hunt_wall = |hx, hy, x, y| { kind: Static, shape: Box({ hx, hy, hz: 1.0 }), material: 0, layer: 1, mask: 3, report: False, bullet: False, at: { ..Phys.identity, x, y } }

hunt_mirror_rule : Mirror.Rule
hunt_mirror_rule = {
	layer: 1,
	mask: 3,
	report: False,
	take: |body, shape|
		body.slot() >= 3 and match shape {
			Capsule(_) => False
			_ => True
		},
}

hunt_none : Phys.Body
hunt_none = Phys.Body.make(0, 0xFFFFFFFF)

HuntW : { a : Sim(Inline), fx : Sim(Inline), mirror : Mirror, roles : Hunt.Roles, score : Hunt.Score, filled : Bool, debris : U64, bits : Store(Chip), bursts : U64 }

FxCpu : { loop : Loop.State(HuntW, Bool), now : U64 }

bits_lens : Game.Lens(HuntW, Store(Chip))
bits_lens = { get: |w| w.bits, over: |w, f| { ..w, bits: f(w.bits) } }

# The pad of the hunter in step `tick`: none in the warm-up (900 steps), then the key script
# of the browser check at 60 steps a second, in a loop: walk right and fire (54 steps), aim up
# and fire (30), jump, walk left (42), fire (36), walk left and aim down and fire (30), jump,
# walk right (24). `face` keeps the side of the last walk, as `key_pad` does.
hunter_pad : U64 -> Hunt.Pad
hunter_pad = |tick| {
	if tick <= 900 {
		return Hunt.idle
	}
	k = (tick - 901) % 218
	if k < 54 {
		{ ..Hunt.idle, move: 1, face: 1, fire: True }
	} else if k < 84 {
		{ ..Hunt.idle, aim: 1, face: 1, fire: True }
	} else if k == 84 {
		{ ..Hunt.idle, face: 1, jump: True }
	} else if k < 127 {
		{ ..Hunt.idle, move: -1, face: -1 }
	} else if k < 163 {
		{ ..Hunt.idle, face: -1, fire: True }
	} else if k < 193 {
		{ ..Hunt.idle, move: -1, aim: -1, face: -1, fire: True }
	} else if k == 193 {
		{ ..Hunt.idle, face: -1, jump: True }
	} else {
		{ ..Hunt.idle, move: 1, face: 1 }
	}
}

hunt_react : HuntW, Game.Ctx(Bool) -> HuntW
hunt_react = |w, c| {
	{ a, fx, mirror, roles, score, filled, debris, bits, bursts } = w
	(a1, score1) = Hunt.play(a, roles, score, hunter_pad(c.tick), Hunt.bot(a.now(), a, roles))
	{ a: a1, fx, mirror, roles, score: score1, filled, debris, bits: Link.follow(bits, fx), bursts }
}

hunt_physics : Loop.Physics(HuntW, Bool, {})
hunt_physics = {
	turn: |w, kind, mail| {
		{ a, fx, mirror, roles, score, filled, debris, bits, bursts } = w
		{ a: Link.turn(a, kind, mail), fx: Link.turn(fx, kind, mail), mirror, roles, score, filled, debris, bits, bursts }
	},
	ready: |w| {
		{ a, fx, mirror, roles, score, filled, debris, bits, bursts } = w
		(a1, go) = Link.ready(a)
		({ a: a1, fx, mirror, roles, score, filled, debris, bits, bursts }, go)
	},
	gate: |w, events| {
		{ a, fx, mirror, roles, score, filled, debris, bits, bursts } = w
		(a1, found, _) = Link.gate(a, events)
		({ a: a1, fx, mirror, roles, score, filled, debris, bits, bursts }, found)
	},
	# As the `seal` of examples/prophunt: the room once, the mirrors, a burst after a hit, the
	# seal of the gameplay world, then the step of the effects world.
	seal: |w, pen, mail, events| {
		{ a, fx, mirror, roles, score, filled, debris, bits, bursts } = w
		fx1 = if (filled) fx else hunt_fill(fx)
		(mirror1, fx2) = mirror.update(a, fx1, hunt_mirror_rule)
		hit = score.burst
		fx3 = hunt_burst(fx2, score, debris, 0)
		(a1, pen1) = Link.seal(a, pen, mail)
		(fx4, pen2, found) = Link.fx(fx3, pen1, mail, events)
		debris1 = if (hit) (debris + burst_size) % debris_count else debris
		({ a: a1, fx: fx4, mirror: mirror1, roles, score, filled: True, debris: debris1, bits, bursts: if (hit) bursts + 1 else bursts }, pen2, found)
	},
	react_contacts: |w, _, _| w,
	react_fx: |w, _, _| w,
	held: |w| w.a.held(),
}

hunt_fill : Sim(Inline) -> Sim(Inline)
hunt_fill = |s| {
	var $s = s
	var $i = 0.U64
	while $i < debris_count {
		(s1, _) = $s.add({ ..debris_spec, at: { ..Phys.identity, x: $i.to_f32() * 0.3 - 6.0, y: -30.0 } })
		$s = s1
		$i = $i + 1
	}
	$i = 0
	while $i < decor_count {
		(s1, _) = $s.add({ ..decor_spec, at: { ..Phys.identity, x: $i.to_f32() * 1.9 - 10.5, y: 0.15 + ($i % 3).to_f32() * 0.3 } })
		$s = s1
		$i = $i + 1
	}
	(s3, _) = $s.add(hunt_wall(13.0, 1.0, 0.0, -1.0))
	(s4, _) = s3.add(hunt_wall(1.0, 9.0, -13.0, 8.0))
	(s5, _) = s4.add(hunt_wall(1.0, 9.0, 13.0, 8.0))
	s5
}

hunt_burst : Sim(Inline), Hunt.Score, U64, U64 -> Sim(Inline)
hunt_burst = |s, score, next, k|
	if k < burst_size {
		body = if (score.burst) Phys.Body.make(((next + k) % debris_count).to_u32_wrap(), 0) else hunt_none
		x = score.hit_x + 0.1 * k.to_f32() - 0.35
		y = score.hit_y + 0.15
		s1 = s.drive(body, Place({ ..Phys.identity, x, y })).drive(body, Kick({ ix: (k.to_f32() - 3.5) * 0.03, iy: 0.25, iz: 0.0 }))
		hunt_burst(s1, score, next, k + 1)
	} else {
		s
	}

hunt_spec : Game.Spec(HuntW, Bool)
hunt_spec = {
	step_ns: 16666667,
	max_steps: 4,
	stores: [Game.store("bits", bits_lens)],
	systems: [],
	huds: [Game.hud("bursts", |w| w.bursts)],
	react: hunt_react,
	merge: |a, b| a or b,
}

fxcpu_start : U64 -> FxCpu
fxcpu_start = |_n| {
	(a, roles) = Hunt.arena(start_of(hunt_base, Inline.new([])))
	fx = start_of(hunt_fx_config, Inline.new([]))
	var $bits = Store.with_capacity(debris_count + decor_count)
	var $i = 0.U64
	while $i < debris_count + decor_count {
		(b1, _) = $bits.spawn({ at: Phys.Body.make($i.to_u32_wrap(), 0), x: -100, y: -100 })
		$bits = b1
		$i = $i + 1
	}
	user = { a, fx, mirror: Mirror.new(64), roles, score: Hunt.start_score, filled: False, debris: 0, bits: $bits, bursts: 0 }
	{ loop: Loop.start(hunt_spec, user, Draw.new(65536 + Draw.instance_bytes([64])).ready(scene)), now: start_ns }
}

# The frames of one turn of the fxcpu case: 900 steps of warm-up, 1,200 counted steps (the
# turns of the browser check).
fx_frames : U64
fx_frames = 150

fxcpu_turn : FxCpu, U64 -> FxCpu
fxcpu_turn = |p, frames| {
	var $p = p
	var $f = 0.U64
	while $f < frames {
		{ loop, now } = $p
		now2 = now + hunt_spec.step_ns
		s = Loop.advance(hunt_spec, hunt_physics, loop, { now_ns: now2, turn: Vsync, mail: {}, first: False, later: False, size })
		{ game, draw, contacts, effects, held } = s
		d = draw.batch(game.user.bits, Game.alpha(game), 64).finish()
		$p = { loop: { game, draw: d, contacts, effects, held }, now: now2 }
		$f = $f + 1
	}
	$p
}
