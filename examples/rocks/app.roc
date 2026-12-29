app [Model, main] {
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	draw: "../../packages/draw/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import html.Html exposing [attr, el, on_click, text, text_of]
import rb.Game
import rb.Store
import input.Actions
import input.Binding
import input.Bindings
import input.Mapper
import draw.Draw
import draw.Pen
import math.Math
import phys.Phys
import rocco.Held
import rocco.RoccoFrame
import rocco.RoccoGpu
import rocco.RoccoInput
import rocco.RoccoText
import stage.Stage
import text.Book

# The B0 game of rocconstein (README.md of this folder): a field of 10,000 rocks that drift and
# spin, and a turret at the center that fires a shot each fixed step (about 1,000 shots in the
# air). The rocks of a wave live 6 to 8 seconds. When the field is empty, the next wave starts.
# Space fires a ring of 32 shots (in one step only), the arrows turn the turret. The rocks and
# the shots have one instanced draw each.
# This example has no `Kit`: the frame loop, the load task and the draw are its own.
# The button "break" turns on a wrong form in `react` (the store from before a wave kept in the
# world: one store copy per wave), for the test that the frame counters see it.

field_w : F32
field_w = 800

field_h : F32
field_h = 600

wave_size : U64
wave_size = 10000

Rock := { x : F32, y : F32, vx : F32, vy : F32, angle : F32, spin : F32, life : F32 }.{
	pose : Rock -> Store.Pose
	pose = |r| { x: r.x, y: r.y, angle: r.angle }

	alive : Rock -> Bool
	alive = |r| r.life > 0

	# Scalars in, scalars out: no list, no Str, no closure.
	step : Rock, Game.Ctx(Actions(Act)) -> Rock
	step = |r, c| { ..r, x: wrap(r.x + r.vx * c.dt, field_w), y: wrap(r.y + r.vy * c.dt, field_h), angle: r.angle + r.spin * c.dt, life: r.life - c.dt }

	draw : Rock, Pen, Store.Pose -> Pen
	draw = |_r, pen, at| pen.disc({ image: Book.white, w: 10, h: 10, tint: 0xFFA0_A0A0 }, at)
}

Shot := { x : F32, y : F32, vx : F32, vy : F32, ttl : F32 }.{
	pose : Shot -> Store.Pose
	pose = |s| { x: s.x, y: s.y, angle: 0 }

	alive : Shot -> Bool
	alive = |s| s.ttl > 0

	step : Shot, Game.Ctx(Actions(Act)) -> Shot
	step = |s, c| { ..s, x: s.x + s.vx * c.dt, y: s.y + s.vy * c.dt, ttl: s.ttl - c.dt }

	draw : Shot, Pen, Store.Pose -> Pen
	draw = |_s, pen, at| pen.disc({ image: Book.white, w: 5, h: 5, tint: 0xFF40_E0FF }, at)
}

# The actions of the game. `Turn` holds an axis value, so its index is below 8.
Act := [Turn, Fire].{
	index : Act -> U64
	index = |a|
		match a {
			Turn => 0
			Fire => 8
		}
}

# Space fires once a press. The left arrow turns the other way.
keys : Bindings(Act)
keys = Bindings.new(
	[("turn", Turn), ("fire", Fire)],
	[
		{
			name: "play",
			modal: False,
			bindings: [
				Binding.on(Fire, Key(Space)),
				Binding.on(Turn, Key(ArrowRight)),
				Binding.scale(Binding.on(Turn, Key(ArrowLeft)), -1),
			],
		},
	],
)

Ev : [NoEvent]

Cue := [NoCue].{
	index : Cue -> U64
	index = |_| 0
}

# `old` and `broken`: the wrong form of the test only.
W : { rocks : Store(Rock), shots : Store(Shot), wave : U64, turret : F32, broken : Bool, old : Store(Rock) }

G : Game.World(W, Ev, Cue)

wrap : F32, F32 -> F32
wrap = |v, size| if (v < 0) v + size else if (v > size) v - size else v

rocks : Game.Lens(W, Store(Rock), b, c)
rocks = |w, b, f| {
	(a, c) = f(w.rocks, b)
	({ ..w, rocks: a }, c)
}

shots : Game.Lens(W, Store(Shot), b, c)
shots = |w, b, f| {
	(a, c) = f(w.shots, b)
	({ ..w, shots: a }, c)
}

# A number from 0 to 1 for item `i` of wave `wave` and `salt`.
noise : U64, U64, U32 -> F32
noise = |wave, i, salt| {
	a = i.to_u32_wrap().times_wrap(2654435761).bitwise_xor(wave.to_u32_wrap().times_wrap(40503)).bitwise_xor(salt.times_wrap(0x9E3779B9))
	b = a.bitwise_xor(a.shr_zf_wrap(15)).times_wrap(2246822519)
	c = b.bitwise_xor(b.shr_zf_wrap(13)).times_wrap(3266489917)
	c.bitwise_xor(c.shr_zf_wrap(16)).shr_zf_wrap(8).to_f32() / 16777216
}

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
		life: 6 + 2 * noise(wave, i, 6),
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

# Once a step: turn and fire, and a new wave when the field is empty.
react : G, Game.Ctx(Actions(Act)) -> G
react = |g0, c| {
	turret = g0.read(|w| w.turret) + c.input.axis1(Turn) * 3 * c.dt
	g1 = g0.edit(|w| { ..w, turret }).spawn(shots, shot_of(turret + 0.05 * c.tick.to_f32(), 1000 * c.dt))
	shots_n = if (c.input.pressed(Fire)) 32 else 0
	g2 = ring(g1, turret, shots_n)
	if g2.read(|w| w.rocks.len()) > 0 {
		g2
	} else if g2.read(|w| w.broken) {
		# The wrong form: the store from before the wave is kept (for a compare), so the first
		# spawn of the wave finds it with two holders and copies it, once a wave.
		kept = g2.read(|w| w.rocks)
		spawn_rocks(g2).edit(|w| { ..w, wave: w.wave + 1, old: kept })
	} else {
		spawn_rocks(g2).edit(|w| { ..w, wave: w.wave + 1 })
	}
}

spawn_rocks : G -> G
spawn_rocks = |g| g.spawn_n(rocks, wave_size, g.read(|w| w.wave), rock_of)

# A ring of `n` shots around the turret.
ring : G, F32, U64 -> G
ring = |g, turret, n| g.spawn_n(shots, n, turret, |t, i| shot_of(t + 6.2831853 * i.to_f32() / 32, 3))

game : Game.Spec(W, Actions(Act), Ev, Cue, RoccoFrame.Lent)
game = {
	step_ns: 8333333,
	max_steps: 4,
	events: 16,
	cues: { room: 16, window: 0 },
	stores: [Game.store("rocks", rocks), Game.store("shots", shots)],
	phases: [Game.each("rocks", rocks, Rock.step), Game.each("shots", shots, Shot.step), Game.run("react", react)],
	huds: [Game.hud("wave", |w| w.wave)],
	merge: Actions.merge,
}

picture : Stage.Config
picture = { ..Stage.flat, clear: { r: 0.02, g: 0.02, b: 0.08, a: 1 } }

# The game part of the model: the game, its input, and the picture with what it needs.
# `enc` takes the posts of a step (none here) and `events` the events of the physics (none here),
# as `Game.step` asks for both. `art` is in a box, which a turn passes on and does not copy. The
# mapper and the stage are in a `Held`: a turn changes them there, and does not copy them either.
Play : { game : Game.State(W, Actions(Act), Ev, Cue), parts : Held(Parts), art : Box(Draw.Handles), enc : Encoder, events : List(Phys.Event) }

Parts : { mapper : Mapper(Act), stage : Stage }

Model : { play : Play, note : Str }

frame_spec : Frame.Spec
frame_spec = RoccoFrame.spec("board", "play", game)

loop : Frame.Loop(Model)
loop = Frame.loop(frame_spec, Lens.new(|m| m.play, |m, f| { ..m, play: f(m.play) }), turn, out)

main = App.{ init!, view, game: loop }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.run!(load!)
	{
		play: {
			game: Game.start(game, { rocks: Store.with_capacity(wave_size), shots: Store.with_capacity(2048), wave: 0, turret: 0, broken: False, old: Store.with_capacity(0) }),
			parts: Held.new({ mapper: Mapper.new({}), stage: Stage.new(picture) }),
			art: Box.box(Draw.no_handles),
			enc: Encoder.new({}),
			events: List.with_capacity(0),
		},
		note: "",
	}
}

# One turn: the fixed steps, then on a display turn the draw at the pose between the last two.
turn : Play, Frame.Input -> Play
turn = |play, i| {
	{ game: g0, parts, art, enc, events } = play
	({ mapper, stage }, place) = parts.take()
	input = RoccoInput.actions(mapper, keys, i)
	(g, x) = Game.step(game, g0, { now_ns: i.now_ns, first: input.first, later: input.later }, RoccoFrame.lend(enc.reset(), i, RoccoFrame.no_cells({}), events))
	drawn =
		match i.turn {
			Vsync => picture_of(stage.turn(), Box.unbox(art), g.user, Game.alpha(g), i)
			Arrival(_) => stage.turn()
		}
	{ game: Game.sent(g), parts: place.put({ mapper: input.mapper, stage: drawn.records(x.post.bytes()).finish() }), art, enc: x.post, events: x.events }
}

picture_of : Stage, Draw.Handles, W, F32, Frame.Input -> Stage
picture_of = |stage, art, w, alpha, i| {
	begun = stage.begin(Field({ width: field_w, height: field_h }), RoccoFrame.size(i))
	Draw.batch(Draw.batch(begun, art, Blend(0), w.rocks, alpha), art, Blend(0), w.shots, alpha)
}

out : Play -> Frame.Out
out = |play| RoccoFrame.out(play.parts.get().stage.commands(), play.game)

# The GPU objects of the picture and of the sprites.
load! : Io(Model) => Try({}, [Canceled])
load! = |io| {
	match gpu!(io) {
		Ok({ parts, config, art }) => io.write!(|m| { ..m, play: { ..m.play, parts: m.play.parts.edit(|p| { ..p, stage: Stage.new(config).install(parts) }), art: Box.box(art) } })
		Err(why) => io.write!(|m| { ..m, note: why })
	}
	Ok({})
}

gpu! : Io(Model) => Try({ parts : Stage.Parts, config : Stage.Config, art : Draw.Handles }, Str)
gpu! = |io| {
	screen = RoccoGpu.open!(io, "board") ? GpuDevice.message
	config = Stage.fit(picture, screen.render.caps!() ? GpuDevice.message)
	made = RoccoGpu.make!(screen, Stage.kit(config)) ? GpuDevice.message
	parts = Stage.parts(config, screen.surface.id, made)
	art = RoccoText.make!(screen, config, parts, Book.tiny, |key| key, Book.no_packs, RoccoText.no_files)?
	Ok({ parts, config, art })
}

# A number of the HUD: a hole that reads the field at `label` alone.
number : Str, (Model -> Str) -> View(Model)
number = |label, f| Html.scope(label, text_of(f))

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "board"), attr("tabindex", "0"), attr("style", "width: 800px; height: 600px; display: block")], []),
			el(
				"p",
				[attr("id", "hud")],
				[
					number("play.game.user.wave", |m| "wave ${m.play.game.user.wave.to_str()} "),
					number("play.game.user.rocks", |m| "rocks ${m.play.game.user.rocks.len().to_str()} "),
					number("play.game.user.shots", |m| "shots ${m.play.game.user.shots.len().to_str()}"),
				],
			),
			el("button", [attr("id", "break"), on_click(|m| { ..m, play: { ..m.play, game: { ..m.play.game, user: { ..m.play.game.user, broken: True } } } })], [text("break")]),
			el("p", [attr("id", "note")], [Html.scope("note", text_of(|m| m.note))]),
		],
	)
