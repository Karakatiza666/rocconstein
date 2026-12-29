app [Model, main] {
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
	worker: "../../packages/phys-worker/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Io
import core.Lens
import core.View
import cpu.Inline
import draw.Pen
import game.Bodies
import game.Body
import game.Link
import game.Loop
import game.Mirror
import input.Actions
import input.Bindings
import phys.Phys
import phys.Sim
import rb.Game
import rb.Store
import html.Html exposing [attr, el, text_of]
import stage.Stage
import text.Book
import worker.Port
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import rocco.RoccoWorker

# Balls that drop into a box and pile up (README.md of this folder). The gameplay world runs in
# a Web Worker (`Port`). The hash under the picture is of all that the game read from that world, so
# a run with the world on the main thread shows the same one (tests/pile). A cosmetic world holds chips
# that mirrors of the balls push.

field_w : F32
field_w = 800

field_h : F32
field_h = 600

# The most balls alive, and the steps between two new ones.
ball_cap : U64
ball_cap = 40

ball_every : U64
ball_every = 15

chip_count : U64
chip_count = 12

# Screen pixels of a world unit, and the screen height of the floor.
scale : F32
scale = 40

floor_px : F32
floor_px = 520

to_screen : Phys.Pose -> Store.Pose
to_screen = |p| { x: field_w / 2 + p.x * scale, y: floor_px - p.y * scale, angle: 0 }

Ball := { at : Phys.Body, serial : U64, x : F32, y : F32, gone : Bool }.{
	pose : Ball -> Store.Pose
	pose = |b| { x: b.x, y: b.y, angle: 0 }

	alive : Ball -> Bool
	alive = |b| !b.gone

	body : Ball -> Phys.Body
	body = |b| b.at

	follow : Ball, Phys.Pose -> Ball
	follow = |b, p| {
		s = to_screen(p)
		{ ..b, x: s.x, y: s.y }
	}

	draw : Ball, Pen, Store.Pose -> Pen
	draw = |_b, pen, at| pen.disc({ image: Book.white, w: 32, h: 32, tint: 0xFFFF_B060 }, at)
}

# A chip of the cosmetic world. `Bodies` puts its body into the world and keeps its pose.
Chip := { body : Body }.{
	pose : Chip -> Store.Pose
	pose = |c| to_screen(c.body.at)

	alive : Chip -> Bool
	alive = |_c| True

	body : Chip -> Body
	body = |c| c.body

	with_body : Chip, Body -> Chip
	with_body = |_, b| { body: b }

	spec : Chip -> Phys.Spec
	spec = |c| solid(Dynamic, Box({ hx: 0.17, hy: 0.17, hz: 0.17 }), c.body.at.x, c.body.at.y)

	draw : Chip, Pen, Store.Pose -> Pen
	draw = |_c, pen, at| pen.disc({ image: Book.white, w: 14, h: 14, tint: 0xFF30_90F0 }, at)
}

# No key does anything.
Act := [Nothing].{
	index : Act -> U64
	index = |_| 0
}

keys : Bindings(Act)
keys = Bindings.new([("nothing", Nothing)], [{ name: "play", modal: False, bindings: [] }])

Ev : [NoEvent]

Cue := [NoCue].{
	index : Cue -> U64
	index = |_| 0
}

# Where the gameplay world runs.
Backend : Port

# The worlds, the mirrors and the ball handles by serial number (modulo `ball_cap`), then the
# entities and the numbers of the line under the picture. `trace` is the hash of all steps so far,
# and `mark` the one of the last full second, which stays long enough for a reader.
W : {
	sim : Sim(Backend),
	fx : Sim(Inline),
	mirror : Mirror,
	handles : List(Phys.Body),
	spawned : U64,
	balls : Store(Ball),
	chips : Store(Chip),
	contacts : U64,
	sparks : U64,
	lost : U64,
	trace : U64,
	mark : { step : U64, hash : U64 },
}

G : Game.World(W, Ev, Cue)

balls : Game.Lens(W, Store(Ball), b, c)
balls = |w, b, f| {
	(a, c) = f(w.balls, b)
	({ ..w, balls: a }, c)
}

chips : Game.Lens(W, Store(Chip), b, c)
chips = |w, b, f| {
	(a, c) = f(w.chips, b)
	({ ..w, chips: a }, c)
}

sim_of : Game.Lens(W, Sim(Backend), b, c)
sim_of = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

fx_of : Game.Lens(W, Sim(Inline), b, c)
fx_of = |w, b, f| {
	(a, c) = f(w.fx, b)
	({ ..w, fx: a }, c)
}

mirror_of : Game.Lens(W, Mirror, b, c)
mirror_of = |w, b, f| {
	(a, c) = f(w.mirror, b)
	({ ..w, mirror: a }, c)
}

config : Phys.Config
config = { ..Phys.config(64), dims: D2, hash_every: 1, events_cap: 128 }

fx_config : Phys.Config
fx_config = { ..Phys.config(80), dims: D2, class: Cosmetic, events_cap: 128 }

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

# A handle that no body has.
none : Phys.Body
none = Phys.Body.make(0, 0xFFFFFFFF)

# Where ball `n` drops.
drop_x : U64 -> F32
drop_x = |n| (n * 7 % 17).to_f32() / 2 - 4

new_ball : Sim(b), U64 -> (Sim(b), Phys.Body)
new_ball = |s, n| {
	(s1, got) = s.add(solid(Dynamic, Sphere({ r: 0.4 }), drop_x(n), 8.0))
	(s1, got ?? Phys.Body.make(0, 0))
}

# The script of the gameplay world in step `tick`: the room, a new ball every `ball_every`
# steps in place of the oldest, and a kick now and then.
# A step with no kick or no oldest ball drives and removes `none`, which does nothing: an
# `if` that gives `s` or `s.remove(..)` copied the body table of the world.
script : Sim(b), U64, U64, List(Phys.Body) -> (Sim(b), Phys.Body)
script = |s, tick, spawned, handles| {
	s1 = if (tick == 1) room(s) else s
	kicked = if (tick % 90 == 45) handles.get((spawned + 3) % ball_cap) ?? none else none
	s2 = s1.drive(kicked, Kick({ ix: 1.0, iy: 6.0, iz: 0.0 }))
	if tick % ball_every == 1 {
		oldest = if (spawned >= ball_cap) handles.get(spawned % ball_cap) ?? none else none
		new_ball(s2.remove(oldest), spawned)
	} else {
		(s2, Phys.Body.make(0, 0))
	}
}

retire : Ball, U64 -> Ball
retire = |b, before| { ..b, gone: b.serial < before }

# `list` with `v` at `i`; past the end it is left out. `list.set(i, v) ?? list` would keep a
# second reference to the list, so that every write copied the whole list.
poke : List(a), U64, a -> List(a)
poke = |list, i, v|
	if i < list.len() {
		list.set(i, v) ?? []
	} else {
		list
	}

# The chips of step 1, at their places above the floor.
chips_from : G, U64 -> G
chips_from = |g, i|
	if i < chip_count {
		chips_from(g.spawn(chips, { body: Body.new({ ..Phys.identity, x: i.to_f32() * 0.8 - 4.4, y: 0.2 }) }), i + 1)
	} else {
		g
	}

# Step 1 also fills the cosmetic world. A new ball every `ball_every` steps, the oldest goes;
# then every ball takes the pose of the view.
script_step : W, U64 -> W
script_step = |w, tick| {
	{ sim, fx, mirror, handles, spawned, balls: b, chips: c, contacts, sparks, lost, trace, mark } = w
	(sim1, body) = script(sim, tick, spawned, handles)
	fx1 = if (tick == 1) room(fx) else fx
	add = tick % ball_every == 1
	newest = if (add) body else handles.get(spawned % ball_cap) ?? body
	handles1 = poke(handles, spawned % ball_cap, newest)
	spawned1 = if (add) spawned + 1 else spawned
	oldest = if (spawned1 > ball_cap) spawned1 - ball_cap else 0
	retired = b.each(oldest, retire)
	ball : Ball
	ball = { at: body, serial: spawned, x: -100, y: -100, gone: !add }
	(grown, _) = retired.spawn(ball)
	b1 = Link.follow(grown, sim1)
	{ sim: sim1, fx: fx1, mirror, handles: handles1, spawned: spawned1, balls: b1, chips: c, contacts, sparks, lost, trace, mark }
}

play : G, Game.Ctx(Actions(Act)) -> G
play = |g, c| {
	next = g.edit(|w| script_step(w, c.tick))
	if (c.tick == 1) chips_from(next, 0) else next
}

# `hash` with one more number in it. The order counts.
mixed : U64, U64 -> U64
mixed = |hash, n| {
	x = hash.bitwise_xor(n).times_wrap(0x9E37_79B9_7F4A_7C15)
	x.bitwise_xor(x.shr_zf_wrap(29))
}

mixed_event : U64, Phys.Event -> U64
mixed_event = |hash, event|
	match event {
		Begin(p) => mixed(mixed(mixed(hash, 1), p.a.slot().to_u64()), p.b.slot().to_u64())
		End(p) => mixed(mixed(mixed(hash, 2), p.a.slot().to_u64()), p.b.slot().to_u64())
		Hit(p) => mixed(mixed(mixed(mixed(hash, 3), p.a.slot().to_u64()), p.b.slot().to_u64()), p.impulse.to_bits().to_u64())
		# The pile has no joints.
		Broke(_) => hash
	}

mixed_poses : U64, Sim(b), List(Phys.Body), U64 -> U64
mixed_poses = |hash, s, handles, i|
	match handles.get(i) {
		Ok(body) => {
			p = s.pose(body) ?? Phys.identity
			mixed_poses(mixed(mixed(mixed(hash, p.x.to_bits().to_u64()), p.y.to_bits().to_u64()), p.qz.to_bits().to_u64()), s, handles, i + 1)
		}
		Err(_) => hash
	}

# `hash` with what the game reads from the world in this step: the step and the hash of its view, the
# events, and the pose of each ball.
traced : U64, Sim(b), List(Phys.Body) -> U64
traced = |hash, s, handles| {
	step = s.view_step()
	seen = mixed(mixed(hash, step), s.hash(step) ?? 0)
	mixed_poses(s.fold_events(seen, mixed_event), s, handles, 0)
}

count_hits : G, Game.Ctx(Actions(Act)), Phys.Event -> G
count_hits = |g, _, event|
	match event {
		Hit(_) => g.edit(|w| { ..w, contacts: w.contacts + 1 })
		_ => g
	}

count_sparks : G, Game.Ctx(Actions(Act)), Phys.Event -> G
count_sparks = |g, _, event|
	match event {
		Hit(_) => g.edit(|w| { ..w, sparks: w.sparks + 1 })
		_ => g
	}

# Puts what the game reads from the gameplay world into `trace`, and counts the lost results.
trace_phase : Game.Phase(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
trace_phase = Game.run_with("trace", |g, x, c| (g.edit(|w| traced_step(w, x.lost, c.tick)), x))

traced_step : W, Bool, U64 -> W
traced_step = |w, dropped, tick| {
	hash = traced(w.trace, w.sim, w.handles)
	{ ..w, lost: if (dropped) w.lost + 1 else w.lost, trace: hash, mark: if (tick % 60 == 0) { step: tick, hash } else w.mark }
}

game : Game.Spec(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 16,
	cues: { room: 16, window: 0 },
	stores: [Game.store("balls", balls), Game.store("chips", chips)],
	phases: [
		Loop.contacts("contacts", sim_of, count_hits),
		trace_phase,
		Bodies.follow("follow chips", chips, fx_of),
		Game.run("play", play),
		Bodies.drive("drive chips", chips, fx_of),
		Mirror.phase("mirrors", mirror_of, fx_of, |w| w.sim, { layer: 1, mask: 1, report: True, take: dynamic_ball }),
		Loop.seal("seal", sim_of),
		Loop.effects("chips", fx_of, count_sparks),
	],
	huds: [
		Game.hud("contacts", |w| w.contacts),
		Game.hud("sparks", |w| w.sparks),
		Game.hud("lost", |w| w.lost),
		Game.hud("mark", |w| w.mark.step),
	],
	merge: Actions.merge,
}

dynamic_ball : Phys.Body, Phys.Shape -> Bool
dynamic_ball = |_, shape|
	match shape {
		Sphere(_) => True
		_ => False
	}

start_of : Phys.Config, b -> Sim(b) where [b.caps : b -> Phys.Caps]
start_of = |c, backend| Sim.start(c, backend) ?? crash "the world does not take this config"

# The worlds at the start, with the port of the gameplay world.
world : Backend -> W
world = |backend| {
	sim: start_of(config, backend),
	fx: start_of(fx_config, Inline.new([])),
	mirror: Mirror.new(config.capacity),
	handles: List.repeat(Phys.Body.make(0, 0), ball_cap),
	spawned: 0,
	balls: Store.with_capacity(ball_cap + 1),
	chips: Store.with_capacity(chip_count),
	contacts: 0,
	sparks: 0,
	lost: 0,
	trace: 0,
	mark: { step: 0, hash: 0 },
}

# Open the service of the physics worker, then start the world on its port.
open! : Io({}) => Try(W, Str)
open! = |io| {
	port = RoccoWorker.open_phys!(io)?
	Ok(world(port))
}

show : W, Show -> Show
show = |w, s| s.eye(Field({ width: field_w, height: field_h })).sprites(1, w.balls).sprites(0, w.chips)

app_spec : Kit.Spec(W, Act, Ev, Cue)
app_spec = { canvas: "board", picture: { ..Stage.flat, clear: { r: 0.02, g: 0.02, b: 0.08, a: 1 } }, keys, game, start: |_| world(Port.new(0)), open!, show }

Model : { kit : Kit(W, Act, Ev, Cue) }

kit : Lens(Model, Kit(W, Act, Ev, Cue))
kit = Lens.new(|m| m.kit, |m, f| { ..m, kit: f(m.kit) })

loop : Frame.Loop(Model)
loop = Kit.loop(app_spec, "kit", kit)

main = App.{ init!, view, game: loop, services: [RoccoWorker.phys] }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| { kit: Kit.start!(ctx, app_spec, kit) }

number : Str, (Model -> Str) -> View(Model)
number = |label, f| Html.scope(label, text_of(f))

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("style", "width: 800px; height: 600px; display: block")], []),
			el(
				"p",
				[attr("id", "hud")],
				[
					number("kit.game.user.mark", |m| "step ${m.kit.game.user.mark.step.to_str()} hash ${m.kit.game.user.mark.hash.to_str()} "),
					number("kit.game.user.lost", |m| "lost ${m.kit.game.user.lost.to_str()} "),
					number("kit.game.user.contacts", |m| "contacts ${m.kit.game.user.contacts.to_str()} "),
					number("kit.game.user.sparks", |m| "sparks ${m.kit.game.user.sparks.to_str()} "),
					number("kit.game.user.balls", |m| "balls ${m.kit.game.user.balls.len().to_str()} "),
					number("kit.game.user.mark", |m| "holds ${m.kit.game.user.sim.hold_count().to_str()} late ${m.kit.game.user.sim.late_count().to_str()} "),
					number("kit.game.user.mark", |m| "mirrors ${m.kit.game.user.mirror.count().to_str()}"),
				],
			),
			el("p", [attr("id", "note")], [Html.scope("kit.status", text_of(|m| note(m.kit)))]),
		],
	)

note : Kit(W, Act, Ev, Cue) -> Str
note = |k|
	match k.status {
		Failed(why) => why
		_ => k.fault
	}
