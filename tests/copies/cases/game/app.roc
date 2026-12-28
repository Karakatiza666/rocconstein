app [Model, main] {
	core: "../../../../packages/core/main.roc",
	math: "../../../../packages/math/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
}

import pf.App
import core.Game
import core.Store
import math.Math

# The cases of the copy check (tests/copies/run.sh) for `game`. The host makes the model of a case
# with 1,000 and with 10,000 entities and counts the allocations of each turn after a warm-up. A
# turn that copies a store or a world allocates more with more entities; bookkeeping does not.
#
# The games with physics are in game-physics, game-pile, game-effects and game-bodies. Each has a
# program of its own, as a real game does: with two games in one program, nightly-2026-12-16
# copied the physics worlds in each turn.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | rocks1 | the game form of examples/rocks: `Game.step` with 1 step, then a read of both stores as a frame draws them |
# | 1 | rocks4 | the same with 4 steps a turn |
# | 2 | rocks5 | the same with 5 steps a turn (a catch-up frame) |
# | 3 | rocks8 | the same with 8 steps a turn (a catch-up frame) |
#
# The rocks of a wave live 6 to 18 steps, so each turn kills and spawns entities: `sweep`,
# `spawn` into free slots and the `free` list run in the counted turns.

Model : Rocks

main : App(Model)
main = App.{ cases: 4, init, turn }

# The fixed steps of each case in one turn.
steps_of : U64 -> U64
steps_of = |case| [1, 4, 5, 8].get(case) ?? 1

init : U64, U64 -> Model
init = |_, n| rocks_start(n)

turn : Model, U64 -> Model
turn = |m, case| rocks_turn(m, steps_of(case))

# What a frame reads of a store, in place of a draw: the place of each entity between two steps.
Sheet : List(F32)

draw : Sheet, Store(e), F32 -> Sheet where [e.pose : e -> Store.Pose]
draw = |sheet, store, alpha| store.fold_drawn(alpha, sheet, |l, _, _, at| l.append(at.x).append(at.y))

Cue := [Knock].{
	index : Cue -> U64
	index = |_| 0
}

start_ns : U64
start_ns = 1000000000

# ------------------------------------------------------------ rocks (examples/rocks)

field_w : F32
field_w = 800

field_h : F32
field_h = 600

shot_limit : U64
shot_limit = 2048

Rock := { x : F32, y : F32, vx : F32, vy : F32, angle : F32, spin : F32, life : F32 }.{
	pose : Rock -> Store.Pose
	pose = |r| { x: r.x, y: r.y, angle: r.angle }

	alive : Rock -> Bool
	alive = |r| r.life > 0

	step : Rock, Game.Ctx(Bool) -> Rock
	step = |r, c| { ..r, x: wrap(r.x + r.vx * c.dt, field_w), y: wrap(r.y + r.vy * c.dt, field_h), angle: r.angle + r.spin * c.dt, life: r.life - c.dt }
}

Shot := { x : F32, y : F32, vx : F32, vy : F32, ttl : F32 }.{
	pose : Shot -> Store.Pose
	pose = |s| { x: s.x, y: s.y, angle: 0 }

	alive : Shot -> Bool
	alive = |s| s.ttl > 0

	step : Shot, Game.Ctx(Bool) -> Shot
	step = |s, c| { ..s, x: s.x + s.vx * c.dt, y: s.y + s.vy * c.dt, ttl: s.ttl - c.dt }
}

RW : { rocks : Store(Rock), shots : Store(Shot), wave : U64, wave_size : U64, turret : F32 }

Rocks : { game : Game.State(RW, Bool, {}, Cue), sheet : Sheet, now : U64 }

wrap : F32, F32 -> F32
wrap = |v, s| if (v < 0) v + s else if (v > s) v - s else v

rocks_lens : Game.Lens(RW, Store(Rock), b, c)
rocks_lens = |w, b, f| {
	(a, c) = f(w.rocks, b)
	({ ..w, rocks: a }, c)
}

shots_lens : Game.Lens(RW, Store(Shot), b, c)
shots_lens = |w, b, f| {
	(a, c) = f(w.shots, b)
	({ ..w, shots: a }, c)
}

noise : U64, U64, U32 -> F32
noise = |wave, i, salt| {
	a = i.to_u32_wrap().times_wrap(2654435761).bitwise_xor(wave.to_u32_wrap().times_wrap(40503)).bitwise_xor(salt.times_wrap(0x9E3779B9))
	b = a.bitwise_xor(a.shr_zf_wrap(15)).times_wrap(2246822519)
	c = b.bitwise_xor(b.shr_zf_wrap(13)).times_wrap(3266489917)
	c.bitwise_xor(c.shr_zf_wrap(16)).shr_zf_wrap(8).to_f32() / 16777216
}

# A rock lives 6 to 18 steps of 120 a second.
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

RG : Game.World(RW, {}, Cue)

# A shot in each step, a new wave when the field is empty.
rocks_rules : RG, Game.Ctx(Bool) -> RG
rocks_rules = |g0, c| {
	g = g0.edit(|w| { ..w, turret: w.turret + 0.01 })
	turret = g.read(|w| w.turret)
	g1 = g.spawn(shots_lens, shot_of(turret + 0.05 * c.tick.to_f32(), 1000 * c.dt))
	if g1.read(|w| w.rocks.len()) > 0 {
		g1
	} else {
		g1.spawn_n(rocks_lens, g1.read(|w| w.wave_size), g1.read(|w| w.wave), rock_of).edit(|w| { ..w, wave: w.wave + 1 })
	}
}

rocks_spec : Game.Spec(RW, Bool, {}, Cue, {})
rocks_spec = {
	step_ns: 8333333,
	max_steps: 8,
	events: 1,
	cues: { room: 1, window: 0 },
	stores: [Game.store("rocks", rocks_lens), Game.store("shots", shots_lens)],
	phases: [Game.each("rocks", rocks_lens, Rock.step), Game.each("shots", shots_lens, Shot.step), Game.run("rules", rocks_rules)],
	huds: [Game.hud("wave", |w| w.wave)],
	merge: |a, b| a or b,
}

rocks_start : U64 -> Rocks
rocks_start = |n| {
	game: Game.start(rocks_spec, { rocks: Store.with_capacity(n), shots: Store.with_capacity(shot_limit), wave: 0, wave_size: n, turret: 0 }),
	sheet: List.with_capacity(2 * (n + shot_limit)),
	now: start_ns,
}

rocks_turn : Rocks, U64 -> Rocks
rocks_turn = |r, k| {
	{ game, sheet, now } = r
	now2 = now + k * rocks_spec.step_ns
	(g, _) = Game.step(rocks_spec, game, { now_ns: now2, first: False, later: False }, {})
	# A turn after the first runs all its steps, else the check measures less than it says.
	if now != start_ns and Game.steps(g) != k {
		crash "rocks: a turn ran fewer steps than it owes"
	}
	alpha = Game.alpha(g)
	drawn = draw(draw(sheet.clear(), g.user.rocks, alpha), g.user.shots, alpha)
	{ game: Game.sent(g), sheet: drawn, now: now2 }
}
