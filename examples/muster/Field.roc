import Foot
import Horse
import assets.Handle
import assets.Look
import core.Controls
import input.Actions
import input.Binding
import input.Bindings
import math.Camera
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import stage.Stage
import troops.Fallen
import troops.Troop

## Two armies that fire at each other, for `troops`: 10,000 figures with clips, and a field that keeps
## the bodies of all who fall. A step writes the `Troop` of a man only when his clip changes, and it
## never reads the bodies again.
Field :: [].{

	Act := [Near, Middle, Far].{
		index : Act -> U64
		index = |a|
			match a {
				Near => 0
				Middle => 1
				Far => 2
			}
	}

	# What a man does until the time `until`, and then he does the next thing.
	Man := { x : F32, z : F32, home : F32, side : F32, number : U32, troop : Troop, duty : [March, Stand, Aim, Fire, Reload, Ride], until : F32, end : F32 }.{
		is_eq : _

		pose3 : Man -> Store.Pose3
		pose3 = |m| { x: m.x, y: 0, z: m.z, qx: 0, qy: if (m.side < 0) 0 else 1, qz: 0, qw: if (m.side < 0) 1 else 0 }

		alive : Man -> Bool
		alive = |_| True

		troop : Man -> Troop
		troop = |m| m.troop
	}

	W : { men : Store(Man), fallen : Fallen, eye : Field.Eye }

	Eye : { height : F32, back : F32 }

	## `men` and `bodies` on the field at the start.
	Size : { men : U32, bodies : U32, eye : Field.Eye }

	men : Game.Lens(Field.W, Store(Man), b, c)
	men = |w, b, f| {
		(a, c) = f(w.men, b)
		({ ..w, men: a }, c)
	}

	near : Field.Eye
	near = { height: 9, back: 13 }

	middle : Field.Eye
	middle = { height: 30, back: 38 }

	far : Field.Eye
	far = { height: 85, back: 95 }

	## The camera of a strategy game at its usual distance.
	above : Field.Eye
	above = { height: 81, back: 58 }

	## The most bodies on the field.
	room : U32
	room = 16384

	game : Game.Spec(Field.W, Actions(Field.Act), {}, [Nothing], RoccoFrame.Lent)
	game = {
		step_ns: 16666667,
		max_steps: 4,
		events: 1,
		cues: { room: 1, window: 0 },
		stores: [Game.store3("men", Field.men)],
		phases: [Game.run("battle", battle)],
		huds: [Game.hud("men", |w| w.men.len()), Game.hud("bodies", |w| w.fallen.len())],
		merge: Actions.merge,
	}

	spec : Kit.Spec(Field.W, Field.Act, {}, [Nothing])
	spec = {
		canvas: "muster",
		# The top of a pike is less than 6 m above the ground.
		picture: { ..Stage.above, clear: { r: 0.62, g: 0.76, b: 0.88, a: 1 }, shadows: Ground({ count: 1, size: 2048, far: 400, low: -2, high: 6 }) },
		keys: Bindings.new(
			[("near", Near), ("middle", Middle), ("far", Far)],
			[{ name: "camera", modal: False, bindings: [Binding.on(Near, Key(Digit1)), Binding.on(Middle, Key(Digit2)), Binding.on(Far, Key(Digit3))] }],
		),
		game: Field.game,
		start: |_| Field.start({ men: 10000, bodies: 6000, eye: Field.middle }),
		show: Field.show,
		models: Kit.draw_models,
		packs: Kit.packs([Foot.pack, Horse.pack]),
		troops: Kit.troops({ figures: 10000, fallen: Field.room }),
	}

	start : Field.Size -> Field.W
	start = |size| {
		men: drawn_up(Store.with_capacity3(size.men.to_u64()).jumps(4), 0, size.men),
		fallen: strewn(Fallen.new(Field.room), 0, size.bodies),
		eye: size.eye,
	}

	show : Field.W, Show -> Show
	show = |w, s|
		s.eye(Deep(Camera.look_at({ x: 0, y: w.eye.height, z: 0 - w.eye.back }, { x: 0, y: 0, z: 0 })))
			.light(Sun({ toward: { x: 0.5, y: 0.8, z: -0.35 }, colour: { x: 1.9, y: 1.8, z: 1.55 }, casts: True }))
			.light(Ambient({ up: { x: 0.4, y: 0.47, z: 0.6 }, down: { x: 0.2, y: 0.17, z: 0.12 } }))
			.model(Look.box(300, 0.5, 300, 0xFF38_6A5A), { x: 0, y: -0.5, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 })
			.troops(w.men)
			.fallen(w.fallen)
}

red : U32
red = 0xFF30_30D0

blue : U32
blue = 0xFFD0_5020

# A number from 0 to 1 that is the same for the same two numbers.
chance : U32, U32 -> F32
chance = |a, b| {
	x = a.times_wrap(0x9E37_79B1).bitwise_xor(b.times_wrap(0x85EB_CA77)).plus_wrap(0x2C1B_3C6D)
	y = x.bitwise_xor(x.shr_zf_wrap(15)).times_wrap(0x2C1B_3C6D)
	z = y.bitwise_xor(y.shr_zf_wrap(12)).times_wrap(0x297A_2D39)
	z.bitwise_xor(z.shr_zf_wrap(15)).shr_zf_wrap(8).to_f32() / 16777216
}

files : U32
files = 100

# The front ranks of the armies are 24 m apart. A company has 10 files and 10 ranks: an officer and a drummer in
# front, five files with muskets and five with pikes. Riders are on the wings.
drawn_up : Store(Field.Man), U32, U32 -> Store(Field.Man)
drawn_up = |store, n, count|
	if n == count {
		store
	} else {
		side = if (n % 2 == 0) -1 else 1
		(file, rank) = ((n // 2) % files, (n // 2) // files)
		x = (file.to_f32() - (files.to_f32() - 1) / 2) * 1.1 + (file // 10).to_f32() * 1.2 - 5.4 + 0.2 * chance(n, 1)
		home = side * (12 + rank.to_f32() * 1.3 + (rank // 10).to_f32() * 3 + 0.2 * chance(n, 2))
		is_rider = file < 10 or file >= 90
		figure = figure_at(file, rank)
		clip = if (is_rider) Horse.stand else Foot.stand
		troop = Troop.start(figure, clip, 0 - 5 * chance(n, 3)).team(if (side < 0) blue else red)
		duty = if (is_rider) Ride else Stand
		man = Field.Man.({ x, z: home, home, side, number: n, troop, duty, until: 4 * chance(n, 4), end: end_of(n, 0, rank) })
		drawn_up(store.spawn3(man).0, n + 1, count)
	}

figure_at : U32, U32 -> Handle.Model
figure_at = |file, rank| {
	place = (file % 10, rank % 10)
	if (file < 10 or file >= 90) {
		Horse.rider
	} else if place == (4, 0) {
		Foot.officer
	} else if place == (5, 0) {
		Foot.drummer
	} else if file % 10 < 5 {
		Foot.musketeer
	} else {
		Foot.pikeman
	}
}

# When a man falls. The front ranks fall soon, and the others much later.
end_of : U32, U32, U32 -> F32
end_of = |n, turn, rank| turn.to_f32() / 60 + 3 + (10 + 25 * rank.to_f32()) * 6 * chance(n, turn + 5)

# The bodies of an earlier fight, between the armies and under them.
strewn : Fallen, U32, U32 -> Fallen
strewn = |fallen, n, count|
	if n == count {
		fallen
	} else {
		angle = 3.1416 * chance(n, 12)
		(sin, cos) = (angle.sin(), angle.cos())
		is_rider = n % 15 == 0
		(figure, fall) = if (is_rider) (Horse.rider, Horse.fall) else (figure_at(10 + n % 80, 1 + n % 9), Foot.fall)
		troop = Troop.start(figure, fall, -100).team(if (n % 2 == 0) blue else red)
		depth = 2 * chance(n, 10) - 1
		at = { x: 130 * (chance(n, 11) - 0.5), y: 0, z: 45 * depth * depth.abs(), qx: 0, qy: sin, qz: 0, qw: cos }
		strewn(fallen.add(troop, at), n + 1, count)
	}

battle : Game.World(Field.W, {}, [Nothing]), Game.Ctx(Actions(Field.Act)) -> Game.World(Field.W, {}, [Nothing])
battle = |g, c| {
	now = c.tick.to_f32() * c.dt
	(tick, dt) = (c.tick.to_u32_wrap(), c.dt)
	acts = c.input
	g.edit(|{ men, fallen, eye }| {
		(men1, fallen1) = men.each_out(fallen, |_, man, bodies| live(man, bodies, now, tick, dt))
		seen = if (acts.pressed(Near)) Field.near else if (acts.pressed(Middle)) Field.middle else if (acts.pressed(Far)) Field.far else eye
		{ men: men1, fallen: fallen1, eye: seen }
	})
}

# A step of one man. A man who falls becomes a body, and a recruit comes from behind to his place.
live : Field.Man, Fallen, F32, U32, F32 -> (Field.Man, Fallen)
live = |man, bodies, now, tick, dt|
	if now >= man.end {
		is_rider = man.duty == Ride
		body = man.troop.play(if (is_rider) Horse.fall else Foot.fall, { now, fade: 0.15 })
		recruit = man.troop.play(if (is_rider) Horse.walk else Foot.march, { now, fade: 0 })
		end = end_of(man.number, tick, 9) + 30
		({ ..man, z: man.home + man.side * 45, troop: recruit, duty: March, until: now + 1000, end }, bodies.add(body, man.pose3()))
	} else if man.duty == March {
		(marching(man, now, dt), bodies)
	} else if now >= man.until {
		(next_duty(man, now), bodies)
	} else {
		(man, bodies)
	}

marching : Field.Man, F32, F32 -> Field.Man
marching = |man, now, dt| {
	way = 1.5 * dt
	left = (man.z - man.home) * man.side
	if left <= way {
		is_rider = (man.number // 2) % files < 10 or (man.number // 2) % files >= 90
		troop = man.troop.play(if (is_rider) Horse.stand else Foot.stand, { now, fade: 0.3 })
		{ ..man, z: man.home, troop, duty: if (is_rider) Ride else Stand, until: now + 1 }
	} else {
		{ ..man, z: man.z - man.side * way }
	}
}

# A musketeer aims, fires and loads. The men behind him, pikes, officers and riders stand, and a drummer drums.
next_duty : Field.Man, F32 -> Field.Man
next_duty = |man, now| {
	file = (man.number // 2) % files
	rank = (man.number // 2) // files
	turn = |clip, duty, seconds| { ..man, troop: man.troop.play(clip, { now, fade: 0.2 }), duty, until: now + seconds }
	fires = file % 10 < 5 and rank % 10 > 0 and rank < 6
	match man.duty {
		Ride => { ..man, until: now + 1000 }
		Stand if fires => turn(Foot.aim, Aim, 1 + chance(man.number, now.to_u32_wrap()))
		Stand if file % 10 == 5 and rank % 10 == 0 => turn(Foot.drum, Stand, 1000)
		Aim => turn(Foot.fire, Fire, Foot.fire.seconds)
		Fire => turn(Foot.reload, Reload, Foot.reload.seconds)
		Reload => turn(Foot.stand, Stand, 2 * chance(man.number, now.to_u32_wrap() + 7))
		_ => { ..man, until: now + 1000 }
	}
}

# ---- Tests

small : Field.W
small = Field.start({ men: 40, bodies: 10, eye: Field.near })

# A man who reaches his end is a body on the field in the same step, and his recruit starts behind his place.
expect {
	man = Field.Man.({ x: 1, z: -12, home: -12, side: -1, number: 20, troop: Troop.start(Foot.musketeer, Foot.stand, 0), duty: Stand, until: 100, end: 5 })
	(same, none) = live(man, Fallen.new(4), 4.9, 294, 0.0167)
	(recruit, one) = live(man, Fallen.new(4), 5, 300, 0.0167)
	same == man and none.len() == 0 and one.len() == 1 and recruit.z == -57 and recruit.duty == March and recruit.end > 5
}

# The recruit comes to the place of the man and stands there.
expect {
	man = Field.Man.({ x: 1, z: -12.02, home: -12, side: -1, number: 20, troop: Troop.start(Foot.musketeer, Foot.march, 0), duty: March, until: 1000, end: 500 })
	there = marching(man, 5, 0.0167)
	there.z == -12 and there.duty == Stand and there.troop != man.troop and marching({ ..man, z: -14 }, 5, 1).z == -12.5
}

expect small.men.len() == 40 and small.fallen.len() == 10 and small.fallen.count() == 10
