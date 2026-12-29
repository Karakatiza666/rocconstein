import draw.Pen
import input.Actions
import input.Binding
import input.Bindings
import input.Mapper
import input.Menu
import input.Rumble
import input.Touch
import rb.Game
import rb.Near
import rb.Out
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import sound.Sound
import sound.Speakers
import stage.Stage
import text.Book
import Art
import Things exposing [Pop, Rock, Ship, Shot, Spark, Star]
import Words

## The game: rocks fall, the ship shoots them, and a large rock breaks into smaller ones. This
## module has the world, the rules, the keys and what a frame shows. `Things` has the entities.
Dots :: [].{

	## The part of the game that runs. A pause is not one of them: it stops the clock (`control`).
	Part := [Title, Play, Over].{
		is_eq : _

		number : Dots.Part -> U64
		number = |p|
			match p {
				Title => 0
				Play => 1
				Over => 2
			}
	}

	W : {
		ships : Store(Ship),
		shots : Store(Shot),
		rocks : Store(Rock),
		sparks : Store(Spark),
		pops : Store(Pop),
		stars : Store(Star),
		near : Near,
		part : Dots.Part,
		score : U64,
		lives : U64,
		wave : U64,
		# The state of the random numbers.
		dice : U32,
		language : Words.Language,
	}

	Act := [Move, Fire, Start, Pause, Up, Down, Press].{
		index : Act -> U64
		index = |a|
			match a {
				Move => 0
				Fire => 8
				Start => 9
				Pause => 10
				Up => 11
				Down => 12
				Press => 13
			}
	}

	In : Actions(Dots.Act)

	Ev : [Fired(F32, F32), Hit({ rock : Store.Id, x : F32, y : F32, damage : U32 }), Hurt({ rock : Store.Id, x : F32, y : F32 })]

	Cue := [Pew(F32, F32), Tick(F32, F32), Boom(F32, F32, F32), Ouch].{
		index : Cue -> U64
		index = |c|
			match c {
				Pew(_, _) => 0
				Tick(_, _) => 1
				Boom(_, _, _) => 2
				Ouch => 3
			}

		sound : Cue -> Speakers.Say
		sound = |c|
			match c {
				Pew(x, y) => Say(pew, At2({ x, y }))
				Tick(x, y) => Say(tick, At2({ x, y }))
				Boom(x, y, size) => Say(boom.pitch(1.6 - size / 64), At2({ x, y }))
				Ouch => Say(ouch, Here)
			}

		rumble : Cue -> Rumble.Say
		rumble = |c|
			match c {
				Boom(_, _, size) => Shake({ pad: 0, low: size / 128, high: 0, ms: 90 })
				Ouch => Shake({ pad: 0, low: 1, high: 0.6, ms: 350 })
				_ => Quiet
			}
	}

	spec : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	spec = { ..Dots.untold, told }

	# The spec that `told` gives to `Kit.play`.
	untold : Kit.Spec(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
	untold = {
		canvas: "dots",
		picture: { ..Stage.flat, clear: { r: 0.063, g: 0.055, b: 0.11, a: 1 } },
		keys,
		game,
		start: |_| Dots.start(Title, 1, English),
		show,
		packs: Kit.packs([Art.pack]),
		words: Words.book,
		text_of: Words.english,
		sounds: Speakers.take,
		rumble: Rumble.take,
		control,
		menu: |out, acts| Menu.write(out, acts, menu_moves),
	}

	## A new world. `dice` is not 0.
	start : Dots.Part, U32, Words.Language -> Dots.W
	start = |part, dice, language| {
		w = {
			ships: if (part == Play) Store.with_capacity(1).spawn(Ship.new).0 else Store.with_capacity(1),
			shots: Store.with_capacity(64),
			# Rocks and stars that leave the field come in again at the other side.
			rocks: Store.with_capacity(256).jumps(200),
			sparks: Store.with_capacity(1024),
			pops: Store.with_capacity(64),
			stars: Dots.sky(Store.with_capacity(1000).jumps(200), 0, 1000, dice),
			near: Near.new({ cell: 64, room: 256 }),
			part,
			score: 0,
			lives: 3,
			wave: 0,
			dice,
			language,
		}
		if (part == Title) { ..w, rocks: rain(w.rocks, 0, 7, dice) } else w
	}

	## `n` more stars.
	sky : Store(Star), U64, U64, U32 -> Store(Star)
	sky = |all, i, n, dice| {
		a = Things.next(dice)
		b = Things.next(a)
		if (i < n) Dots.sky(all.spawn(Star.new(a, b)).0, i + 1, n, b) else all
	}

	## Whether the menu is on the page.
	menu_open : Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue) -> Bool
	menu_open = |k| k.paused or k.world().part != Play
}

pew : Sound
pew = Sound.of(Art.pew).gain(0.5).vary(0.08).priority(60)

tick : Sound
tick = Sound.of(Art.tick).gain(0.7).vary(0.15).priority(50)

boom : Sound
boom = Sound.of(Art.boom).vary(0.1)

ouch : Sound
ouch = Sound.of(Art.ouch).priority(250)

song : Sound
song = Sound.of(Art.music).on(Music).loop()

# ------------------------------------------------------------ input

keys : Bindings(Dots.Act)
keys = Bindings.new(
	[("move", Move), ("fire", Fire), ("start", Start), ("pause", Pause), ("up", Up), ("down", Down), ("press", Press)],
	[
		{
			name: "play",
			modal: False,
			bindings: [
				Binding.cross(Move, { up: Key(ArrowUp), left: Key(ArrowLeft), down: Key(ArrowDown), right: Key(ArrowRight) }),
				Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
				Binding.cross(Move, { up: Pad(DpadUp), left: Pad(DpadLeft), down: Pad(DpadDown), right: Pad(DpadRight) }),
				Binding.on(Move, Stick(Left)),
				Binding.on(Fire, Key(Space)),
				Binding.on(Fire, Pad(South)),
				Binding.on(Fire, Trigger(Right)),
				Binding.on(Pause, Key(Escape)).pressed(),
				Binding.on(Pause, Pad(Start)).pressed(),
				Binding.on(Pause, Area(0)).pressed(),
				Binding.on(Move, Area(1)),
				Binding.on(Fire, Area(2)),
			],
		},
		{
			name: "menu",
			modal: True,
			bindings: [
				Binding.on(Up, Key(ArrowUp)).repeat(400, 120),
				Binding.on(Up, Pad(DpadUp)).repeat(400, 120),
				Binding.on(Up, StickTo(Left, Up)).repeat(400, 120),
				Binding.on(Down, Key(ArrowDown)).repeat(400, 120),
				Binding.on(Down, Pad(DpadDown)).repeat(400, 120),
				Binding.on(Down, StickTo(Left, Down)).repeat(400, 120),
				Binding.on(Press, Pad(Confirm)).pressed(),
				Binding.on(Start, Pad(Start)).pressed(),
				Binding.on(Pause, Key(Escape)).pressed(),
				Binding.on(Pause, Pad(Start)).pressed(),
			],
		},
	],
).with_areas(touch)

# On a touch screen: the corner with the pause sign, a joystick at the left and a button at the right.
touch : List(Touch.Area)
touch = [
	{ x: 0.88, y: 0, width: 0.12, height: 0.2, kind: Press },
	{ x: 0, y: 0, width: 0.5, height: 1, kind: Joystick({ radius: 48, floating: True }) },
	{ x: 0.5, y: 0, width: 0.5, height: 1, kind: Press },
]

menu_layer : Bindings.Layer
menu_layer = keys.layer("menu")

menu_moves : List((Dots.Act, Menu.Move))
menu_moves = [(Up, Up), (Down, Down), (Press, Press)]

control : Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue), Dots.In -> Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
control = |k, acts| {
	lost_pad = k.mapper.pads_lost()
	k1 = if k.game.user.part == Play and (acts.pressed(Pause) or (lost_pad and !k.paused)) {
		k.mode(if (k.paused) Run else Paused)
	} else {
		k
	}
	open = Dots.menu_open(k1)
	k1.input(|m| m.turn_on(menu_layer, open))
}

# A button of the page: "play", or the code of a language.
told : Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue), Str -> Kit(Dots.W, Dots.Act, Dots.Ev, Dots.Cue)
told = |k, text| {
	w = k.world()
	if text != "play" {
		{ ..k, game: { ..k.game, user: { ..w, language: Words.Language.of_code(text) } } }
	} else if k.paused {
		k.mode(Run)
	} else if w.part != Play {
		k.play(Dots.untold, Dots.start(Play, w.dice, w.language))
	} else {
		k
	}
}

# ------------------------------------------------------------ rules

game : Game.Spec(Dots.W, Dots.In, Dots.Ev, Dots.Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 5,
	events: 256,
	cues: { room: 256, window: 0 },
	stores: [
		Game.store("ships", ships),
		Game.store("shots", shots),
		Game.store_gone("rocks", rocks, broken),
		Game.store("sparks", sparks),
		Game.store("pops", pops),
		Game.store("stars", stars),
	],
	phases: [
		Game.run("start", |g, c| if (g.read(|w| w.part != Play) and c.input.pressed(Start)) g.edit(|w| Dots.start(Play, w.dice, w.language)) else g),
		Game.each("stars", stars, Star.step),
		Game.each("rocks", rocks, Rock.step),
		Game.each("sparks", sparks, Spark.step),
		Game.each("pops", pops, Pop.step),
		Game.run("near", |g, _| g.over_with(near, |w| w.rocks, |n, all| n.fill(all))),
		Game.each_out("ships", ships, |w| { near: w.near, rocks: w.rocks }, fly),
		Game.each_out("shots", shots, |w| { near: w.near, rocks: w.rocks }, strike),
		Game.on("events", handle),
		Game.run("wave", next_wave),
	],
	huds: [Game.hud("score", |w| w.score), Game.hud("lives", |w| w.lives), Game.hud("wave", |w| w.wave), Game.hud("part", |w| w.part.number())],
	merge: Actions.merge,
}

# What a shot and the ship ask: the rocks and where they are.
Field : { near : Near, rocks : Store(Rock) }

# The rock that touches a circle, or `Store.Id.none`.
touched : Field, { x : F32, y : F32, r : F32 } -> Store.Id
touched = |field, { x, y, r }|
	field.near.fold(
		{ x, y, r: r + Things.largest },
		Store.Id.none,
		|found, id, away|
			match field.rocks.get(id) {
				Ok(rock) if away < r + rock.size.radius() and rock.alive() => id
				_ => found
			},
	)

fly : Ship, Game.Ctx(Dots.In), Field, Out(Dots.Ev, Dots.Cue) -> (Ship, Out(Dots.Ev, Dots.Cue))
fly = |ship, c, field, out| {
	s = ship.step(c.input.axis2(Move), c.dt)
	fires = c.input.down(Fire) and s.loaded.past(c)
	(s1, out1) = if (fires) (s.fired(c), out.emit(Fired(s.x, s.y - 18)).cue(Pew(s.x, s.y))) else (s, out)
	rock = if (s1.safe.past(c)) touched(field, { x: s1.x, y: s1.y, r: 9 }) else Store.Id.none
	if (rock == Store.Id.none) (s1, out1) else (s1.hurt(c), out1.emit(Hurt({ rock, x: s1.x, y: s1.y })).cue(Ouch))
}

strike : Shot, Game.Ctx(Dots.In), Field, Out(Dots.Ev, Dots.Cue) -> (Shot, Out(Dots.Ev, Dots.Cue))
strike = |shot, c, field, out| {
	s = shot.step(c.dt)
	rock = touched(field, { x: s.x, y: s.y, r: 3 })
	if rock == Store.Id.none {
		(s, out)
	} else {
		# 5 to 9, and now and then a hit of 24.
		roll = Things.next(out.me().key().to_u32_wrap().bitwise_xor(c.tick.to_u32_wrap().times_wrap(0x9E37_79B9)).max(1)) // 65536
		damage = if (roll % 8 == 0) 24 else 5 + roll % 5
		(s.spent(), out.emit(Hit({ rock, x: s.x, y: s.y, damage })).cue(Tick(s.x, s.y)))
	}
}

handle : Game.World(Dots.W, Dots.Ev, Dots.Cue), Game.Ctx(Dots.In), Dots.Ev -> Game.World(Dots.W, Dots.Ev, Dots.Cue)
handle = |g, c, ev|
	match ev {
		Fired(x, y) => g.spawn(shots, Shot.new(x, y))
		Hit({ rock, x, y, damage }) => g.update(rocks, rock, |r| r.hit(damage)).spawn(pops, Pop.new(x, y - 14, damage))
		Hurt({ rock, x, y }) => {
			left = g.read(|w| w.lives) - 1
			g1 = g.update(rocks, rock, |r| r.hit(1000)).edit(|w| { ..w, lives: left, part: if (left == 0) Over else w.part }).spawn_n(sparks, 30, { x, y, dice: c.tick.to_u32_wrap() + 1, colour: 0xFF45_E8F7 }, Spark.burst)
			if (left == 0) g1.over(ships, |s| s.each({}, |ship, _| ship.lost())) else g1
		}
	}

# A rock has left the store.
broken : Game.World(Dots.W, Dots.Ev, Dots.Cue), Store.Id, Rock -> Game.World(Dots.W, Dots.Ev, Dots.Cue)
broken = |g, id, rock| {
	{ x, y, .. } = rock
	dice = g.read(|w| w.dice)
	g1 = g.edit(|w| { ..w, score: w.score + rock.size.points(), dice: Things.next(dice) })
		.cue(id.key(), Boom(x, y, rock.size.side()))
		.spawn_n(sparks, 14, { x, y, dice, colour: 0xFFB4_9B8B }, Spark.burst)
	match rock.size {
		Large => g1.spawn_n(rocks, 2, { x, y, dice, size: Medium }, Rock.piece)
		Medium => g1.spawn_n(rocks, 2, { x, y, dice, size: Small }, Rock.piece)
		Small => g1
	}
}

next_wave : Game.World(Dots.W, Dots.Ev, Dots.Cue), Game.Ctx(Dots.In) -> Game.World(Dots.W, Dots.Ev, Dots.Cue)
next_wave = |g, _|
	if g.read(|w| w.part == Play and w.rocks.len() == 0) {
		(wave, dice) = g.read(|w| (w.wave + 1, w.dice))
		g.edit(|w| { ..w, wave, dice: Things.next(dice) }).over(rocks, |all| rain(all, 0, 3 + wave, dice))
	} else {
		g
	}

# `n` large rocks above the field.
rain : Store(Rock), U64, U64, U32 -> Store(Rock)
rain = |all, i, n, dice| {
	a = Things.next(dice)
	if (i < n) rain(all.spawn(Rock.fall(i, n, a)).0, i + 1, n, a) else all
}

# ------------------------------------------------------------ picture

show : Dots.W, Show -> Show
show = |w, s| {
	# Read before the chain: a read of `s` inside of it makes each turn copy the frame.
	(device, size) = (s.device(), s.size())
	s.eye(Field(Things.field))
		.sprites(5, w.stars)
		.sprites(4, w.sparks)
		.sprites(3, w.shots)
		.sprites(2, w.rocks)
		.sprites(1, w.ships)
		.sprites(0, w.pops)
		.show_as(Words.fire, fire_button(device))
		.hud({ score: w.score, lives: w.lives, wave: w.wave, part: w.part, device, size }, hud)
		.music(song)
}

# The button that shoots, on the gamepad in the hands of the player.
fire_button : Mapper.Device -> Book.Image
fire_button = |device|
	match device {
		Gamepad(_, PlayStation) => Words.cross
		Gamepad(_, Nintendo) => Words.b
		_ => Words.a
	}

Seen : { score : U64, lives : U64, wave : U64, part : Dots.Part, device : Mapper.Device, size : Stage.Size }

hud : Pen, Seen -> Pen
hud = |pen, { score, lives, wave, part, device, size }|
	if part == Title {
		pen
	} else {
		(width, height) = (size.width.to_f32() / size.scale, size.height.to_f32() / size.scale)
		figure = |n| { value: n.to_i64_wrap(), decimals: 0, plus: False }
		(pen0, right) = if (device == Touch) (pen.sprite({ image: Words.menu, w: 30, h: 30, tint: 0xFFFF_FFFF }, { x: width - 28, y: 26, angle: 0 }), width - 76) else (pen, width - 26)
		p1 = hearts(pen0, lives, right)
			.count(Words.score, figure(score), { ink: Words.bold, size: 24, unit: Px, colour: 0xFFFF_FFFF, align: Start }, { x: 16, y: 34, z: 0 })
			.count(Words.wave, figure(wave), { ink: Words.bold, size: 16, unit: Px, colour: 0xFFDC_CBC0, align: Middle }, { x: width / 2, y: 30, z: 0 })
		if part == Play and wave == 1 {
			help = match device {
				Gamepad(_, _) => Words.help_pad
				Touch => Words.help_touch
				_ => Words.help_keys
			}
			p1.text(help, { ink: Words.bold, size: 18, unit: Px, colour: 0xFFFF_FFFF, align: Middle }, { x: width / 2, y: height - 20, z: 0 })
		} else {
			p1
		}
	}

hearts : Pen, U64, F32 -> Pen
hearts = |pen, n, x|
	if (n == 0) pen else hearts(pen.sprite({ image: Words.heart, w: 27, h: 27, tint: 0xFFFF_FFFF }, { x, y: 26, angle: 0 }), n - 1, x - 32)

# ------------------------------------------------------------ lenses

ships : Game.Lens(Dots.W, Store(Ship), b, c)
ships = |w, b, f| {
	(a, c) = f(w.ships, b)
	({ ..w, ships: a }, c)
}

shots : Game.Lens(Dots.W, Store(Shot), b, c)
shots = |w, b, f| {
	(a, c) = f(w.shots, b)
	({ ..w, shots: a }, c)
}

rocks : Game.Lens(Dots.W, Store(Rock), b, c)
rocks = |w, b, f| {
	(a, c) = f(w.rocks, b)
	({ ..w, rocks: a }, c)
}

sparks : Game.Lens(Dots.W, Store(Spark), b, c)
sparks = |w, b, f| {
	(a, c) = f(w.sparks, b)
	({ ..w, sparks: a }, c)
}

pops : Game.Lens(Dots.W, Store(Pop), b, c)
pops = |w, b, f| {
	(a, c) = f(w.pops, b)
	({ ..w, pops: a }, c)
}

stars : Game.Lens(Dots.W, Store(Star), b, c)
stars = |w, b, f| {
	(a, c) = f(w.stars, b)
	({ ..w, stars: a }, c)
}

near : Game.Lens(Dots.W, Near, b, c)
near = |w, b, f| {
	(a, c) = f(w.near, b)
	({ ..w, near: a }, c)
}
