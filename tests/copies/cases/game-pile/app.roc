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
import game.Link
import game.Loop
import game.Mirror
import phys.Phys
import phys.Sim

# The copy check of `game` (cases/game has the overview): a 2D game whose entities hold a `Phys.Body`.
#
# The import of `Bodies` is not used. Without it, nightly-2026-12-16 crashed in this build.
#
# | Case | Name | What a turn runs |
# | --- | --- | --- |
# | 0 | pile | the examples/pile form (2D): a gameplay world where a ball drops every 15 steps (at most 40, then the oldest drops again), with a kick each 90 steps, and a cosmetic world of 12 chips that mirrors of the balls push. A turn is 100 frames of 1 step: the warm-up (600 steps) drops the 40 balls, and in the counted turns (800 steps) the oldest ball drops again each 15 steps onto a pile that the kicks stir, as in the late turns of the browser check. It does not use the entity count |
# | 1 | pilerm | pile, but the oldest ball is removed and a new one added in place of the drop again: each drop after the first 40 is a `Sim.remove` in the gameplay world and in the cosmetic world (its mirror) |

Model : Pile

main : App(Model)
main = App.{ cases: 2, init, turn }

init : U64, U64 -> Model
init = |case, n| pile_start(case == 1, n)

turn : Model, U64 -> Model
turn = |m, _| pile_turn(m, pile_frames)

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

ball_only : Phys.Body, Phys.Shape -> Bool
ball_only = |_, shape|
	match shape {
		Sphere(_) => True
		_ => False
	}

mirror_balls : Mirror.Rule
mirror_balls = { layer: 1, mask: 1, report: True, take: ball_only }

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
}

PileW : { sim : Sim(Inline), fx : Sim(Inline), mirror : Mirror, handles : List(Phys.Body), spawned : U64, drops : Store(Drop), chips : Store(Chip), contacts : U64, removes : Bool }

Pile : { game : Game.State(PileW, Bool, {}, Cue), events : List(Phys.Event), sheet : Sheet, now : U64 }

drops_lens : Game.Lens(PileW, Store(Drop), b, c)
drops_lens = |w, b, f| {
	(a, c) = f(w.drops, b)
	({ ..w, drops: a }, c)
}

chips_lens : Game.Lens(PileW, Store(Chip), b, c)
chips_lens = |w, b, f| {
	(a, c) = f(w.chips, b)
	({ ..w, chips: a }, c)
}

pile_sim : Game.Lens(PileW, Sim(Inline), b, c)
pile_sim = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

pile_fx : Game.Lens(PileW, Sim(Inline), b, c)
pile_fx = |w, b, f| {
	(a, c) = f(w.fx, b)
	({ ..w, fx: a }, c)
}

pile_mirror : Game.Lens(PileW, Mirror, b, c)
pile_mirror = |w, b, f| {
	(a, c) = f(w.mirror, b)
	({ ..w, mirror: a }, c)
}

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

pile_rules : PileW, Game.Ctx(Bool) -> PileW
pile_rules = |w, c| {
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

pile_spec : Game.Spec(PileW, Bool, {}, Cue, Lent)
pile_spec = {
	step_ns: 16666667,
	max_steps: 4,
	events: 1,
	cues: { room: 1, window: 0 },
	stores: [Game.store("drops", drops_lens), Game.store("chips", chips_lens)],
	phases: [
		Loop.contacts("contacts", pile_sim, |g, _, _| g.edit(|w| { ..w, contacts: w.contacts + 1 })),
		Game.run("rules", |g, c| g.edit(|w| pile_rules(w, c))),
		Mirror.phase("mirror", pile_mirror, pile_fx, |w| w.sim, mirror_balls),
		Loop.seal("seal", pile_sim),
		Loop.effects("effects", pile_fx, |g, _, _| g),
	],
	huds: [Game.hud("contacts", |w| w.contacts)],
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
	{ game: Game.start(pile_spec, user), events: List.with_capacity(128), sheet: List.with_capacity(160), now: start_ns }
}

pile_turn : Pile, U64 -> Pile
pile_turn = |p, frames| {
	var $p = p
	var $f = 0.U64
	while $f < frames {
		{ game, events, sheet, now } = $p
		now2 = now + pile_spec.step_ns
		(g, x) = Game.step(pile_spec, game, { now_ns: now2, first: False, later: False }, lend(events))
		alpha = Game.alpha(g)
		drawn = draw(draw(sheet.clear(), g.user.drops, alpha), g.user.chips, alpha)
		$p = { game: Game.sent(g), events: x.events, sheet: drawn, now: now2 }
		$f = $f + 1
	}
	$p
}
