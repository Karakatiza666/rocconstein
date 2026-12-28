app [Model, main] {
	core: "../../../../packages/core/main.roc",
	cpu: "../../../../packages/phys-cpu/main.roc",
	game: "../../../../packages/game/main.roc",
	hunt: "../../../../examples/prophunt/hunt/main.roc",
	pf: platform "../../platform/main.roc",
	phys: "../../../../packages/phys/main.roc",
	roc: "nightly-2026-12-16-0107675",
}

import pf.App
import core.Game
import core.Store
import cpu.Inline
import game.Bodies
import game.Link
import game.Loop
import game.Mirror
import hunt.Hunt
import phys.Phys
import phys.Sim

# The copy check of `game` (cases/game has the overview): a cosmetic world with bursts.
#
# The import of `Bodies` is not used. Without it, nightly-2026-12-16 crashed in this build.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | fxcpu | the effects world of examples/prophunt with no WebGPU (the `nogpu` run of its browser check): a cosmetic `Inline` world of 96 bodies (40 debris, 12 decorations, the room) with mirrors of the props of a gameplay world (the arena of `Hunt`). The hunter walks and shoots; each hit puts 8 debris at the hit and kicks them, so the debris pile up at the props. A turn is 150 frames of 1 step. The warm-up (900 steps) has no shot, as the warm-up of the browser check; in the counted turns (1,200 steps, the turns of the browser check) the debris make piles with more solver points than any step before: up to about 400, more than 4 a slot (perf-010: the `nogpu` run failed in some runs with a turn of 3 allocations, the cache of solver points grew). It does not use the entity count |

Model : FxCpu

main : App(Model)
main = App.{ cases: 1, init, turn }

init : U64, U64 -> Model
init = |_, n| fxcpu_start(n)

turn : Model, U64 -> Model
turn = |m, _| fxcpu_turn(m, fx_frames)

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

Chip := { at : Phys.Body, x : F32, y : F32 }.{
	pose : Chip -> Store.Pose
	pose = |c| { x: c.x, y: c.y, angle: 0 }

	alive : Chip -> Bool
	alive = |_c| True

	body : Chip -> Phys.Body
	body = |c| c.at

	follow : Chip, Phys.Pose -> Chip
	follow = |c, p| { ..c, x: p.x, y: p.y }
}

# ------------------------------------------------------------ fxcpu (examples/prophunt, nogpu)

# Case 12 (fxcpu): the effects world of examples/prophunt on the CPU of the main thread, with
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

FxCpu : { game : Game.State(HuntW, Bool, {}, Cue), events : List(Phys.Event), sheet : Sheet, now : U64 }

bits_lens : Game.Lens(HuntW, Store(Chip), b, c)
bits_lens = |w, b, f| {
	(a, c) = f(w.bits, b)
	({ ..w, bits: a }, c)
}

hunt_sim : Game.Lens(HuntW, Sim(Inline), b, c)
hunt_sim = |w, b, f| {
	(a, c) = f(w.a, b)
	({ ..w, a: a }, c)
}

hunt_fx : Game.Lens(HuntW, Sim(Inline), b, c)
hunt_fx = |w, b, f| {
	(a, c) = f(w.fx, b)
	({ ..w, fx: a }, c)
}

hunt_mirror : Game.Lens(HuntW, Mirror, b, c)
hunt_mirror = |w, b, f| {
	(a, c) = f(w.mirror, b)
	({ ..w, mirror: a }, c)
}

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

hunt_rules : HuntW, Game.Ctx(Bool) -> HuntW
hunt_rules = |w, c| {
	{ a, fx, mirror, roles, score, filled, debris, bits, bursts } = w
	(a1, score1) = Hunt.play(a, roles, score, hunter_pad(c.tick), Hunt.bot(a.now(), a, roles))
	{ a: a1, fx, mirror, roles, score: score1, filled, debris, bits: Link.follow(bits, fx), bursts }
}

# The room once, before the mirrors.
hunt_room : HuntW -> HuntW
hunt_room = |w| {
	{ a, fx, mirror, roles, score, filled, debris, bits, bursts } = w
	{ a, fx: if (filled) fx else hunt_fill(fx), mirror, roles, score, filled: True, debris, bits, bursts }
}

# A burst after a hit.
hunt_hit : HuntW -> HuntW
hunt_hit = |w| {
	{ a, fx, mirror, roles, score, filled, debris, bits, bursts } = w
	hit = score.burst
	{
		a,
		fx: hunt_burst(fx, score, debris, 0),
		mirror,
		roles,
		score,
		filled,
		debris: if (hit) (debris + burst_size) % debris_count else debris,
		bits,
		bursts: if (hit) bursts + 1 else bursts,
	}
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

hunt_spec : Game.Spec(HuntW, Bool, {}, Cue, Lent)
hunt_spec = {
	step_ns: 16666667,
	max_steps: 4,
	events: 1,
	cues: { room: 1, window: 0 },
	stores: [Game.store("bits", bits_lens)],
	phases: [
		Loop.contacts("contacts", hunt_sim, |g, _, _| g),
		Game.run("rules", |g, c| g.edit(|w| hunt_rules(w, c))),
		Game.run("room", |g, _| g.edit(hunt_room)),
		Mirror.phase("mirror", hunt_mirror, hunt_fx, |w| w.a, hunt_mirror_rule),
		Game.run("burst", |g, _| g.edit(hunt_hit)),
		Loop.seal("seal", hunt_sim),
		Loop.effects("effects", hunt_fx, |g, _, _| g),
	],
	huds: [Game.hud("bursts", |w| w.bursts)],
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
	{ game: Game.start(hunt_spec, user), events: List.with_capacity(128), sheet: List.with_capacity(128), now: start_ns }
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
		{ game, events, sheet, now } = $p
		now2 = now + hunt_spec.step_ns
		(g, x) = Game.step(hunt_spec, game, { now_ns: now2, first: False, later: False }, lend(events))
		alpha = Game.alpha(g)
		drawn = draw(sheet.clear(), g.user.bits, alpha)
		$p = { game: Game.sent(g), events: x.events, sheet: drawn, now: now2 }
		$f = $f + 1
	}
	$p
}
