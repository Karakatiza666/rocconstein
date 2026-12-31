import Beasts
import Fell
import Things
import assets.Handle
import assets.Look
import core.Controls
import core.Worker
import draw.Models
import flocks.Drove
import flocks.Land
import flocks.Script
import game.Overhead
import input.Actions
import input.Binding
import input.Bindings
import input.Gesture
import math.Math
import math.Random
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoWorker
import rocco.Show
import stage.Stage
import stream.Zone
import terrain.Terrain
import troops.Troop

## 10,000 sheep in 8 flocks on the land of `flocks`, seen from above. A script interrupts them until the player does.
Pasture :: [].{

	Act := [Pan, TurnLeft, TurnRight, Send, Cross, Wolf, Thunder, Slide, Bridge, Snow, Change, Play].{
		index : Act -> U64
		index = |a|
			match a {
				Pan => 0
				TurnLeft => 8
				TurnRight => 9
				Send => 10
				Cross => 11
				Wolf => 12
				Thunder => 13
				Slide => 14
				Bridge => 15
				Snow => 16
				Change => 17
				Play => 18
			}
	}

	keys : Bindings(Act)
	keys = Bindings.new(
		[("pan", Pan), ("turn-left", TurnLeft), ("turn-right", TurnRight), ("send", Send), ("cross", Cross), ("wolf", Wolf), ("thunder", Thunder), ("slide", Slide), ("bridge", Bridge), ("snow", Snow), ("change", Change), ("play", Play)],
		[
			{
				name: "pasture",
				modal: False,
				bindings: [
					Binding.cross(Pan, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
					Binding.cross(Pan, { up: Key(ArrowUp), left: Key(ArrowLeft), down: Key(ArrowDown), right: Key(ArrowRight) }),
					Binding.on(TurnLeft, Key(KeyQ)),
					Binding.on(TurnRight, Key(KeyE)),
					Binding.on(Send, Button(Secondary)),
					Binding.on(Cross, Key(Digit1)),
					Binding.on(Wolf, Key(Digit2)),
					Binding.on(Thunder, Key(Digit3)),
					Binding.on(Slide, Key(Digit4)),
					Binding.on(Bridge, Key(Digit5)),
					Binding.on(Snow, Key(Digit6)),
					Binding.on(Change, Key(Digit7)),
					Binding.on(Play, Key(KeyP)),
				],
			},
		],
	)

	## What the picture has of an animal: its place, the way that it looks, and its clip.
	Coat := { x : F32, y : F32, z : F32, fx : F32, fz : F32, number : U32, troop : Troop }.{
		pose3 : Coat -> Store.Pose3
		pose3 = |c| {
			# Half of the angle around y from +z to (fx, fz).
			qw = ((1 + c.fz) / 2).max(0).sqrt()
			if (qw < 0.001) { x: c.x, y: c.y, z: c.z, qx: 0, qy: 1, qz: 0, qw: 0 } else { x: c.x, y: c.y, z: c.z, qx: 0, qy: c.fx / (2 * qw), qz: 0, qw }
		}

		alive : Coat -> Bool
		alive = |_| True

		troop : Coat -> Troop
		troop = |c| c.troop
	}

	## `turn`: how often all flocks were sent to the other side. `kind` and `since`: the interruption of the script and
	## the step when it began. `hand`: the point of the land under the pointer. `chosen`: the flock that the player sends.
	W : {
		drove : Drove.World,
		coats : Store(Coat),
		hunters : Store(Coat),
		homes : List(Drove.Point),
		plays : Bool,
		kind : U64,
		since : U64,
		turn : U64,
		slid : U64,
		chosen : U64,
		hand : [Out, At(Drove.Point)],
		trees : List(Tree),
		over : Overhead,
		gesture : Gesture,
	}

	Tree : { model : U32, at : Store.Pose3 }

	## `skip`: the steps that run before the first picture, for a test. `kind`: the interruption that comes first.
	Start : { kind : U64, skip : U64, eye : Eye }

	Eye : { x : F32, z : F32, far : F32 }

	usual : Start
	usual = { kind: 0, skip: 0, eye: { x: 191, z: 238, far: 130 } }

	coats : Game.Lens(Pasture.W, Store(Coat), b, c)
	coats = |w, b, f| {
		(a, c) = f(w.coats, b)
		({ ..w, coats: a }, c)
	}

	hunters : Game.Lens(Pasture.W, Store(Coat), b, c)
	hunters = |w, b, f| {
		(a, c) = f(w.hunters, b)
		({ ..w, hunters: a }, c)
	}

	game : Game.Spec(Pasture.W, Actions(Act), {}, [Nothing], RoccoFrame.Lent)
	game = {
		# `Drove.dt`.
		step_ns: 50000000,
		max_steps: 4,
		events: 1,
		cues: { room: 1, window: 0 },
		stores: [Game.store3("coats", Pasture.coats), Game.store3("hunters", Pasture.hunters)],
		phases: [Game.run("flocks", driven)],
		huds: [Game.hud("rest", |w| w.drove.flocks.fold(0.F32, |n, f| n + f.resting).floor_to_u64_try() ?? 0), Game.hud("steps", |w| w.drove.tick)],
		merge: Actions.merge,
	}

	spec : Kit.Spec(Pasture.W, Act, {}, [Nothing])
	spec = {
		canvas: "drove",
		picture: {
			..Stage.above,
			clear: { r: 0.6196, g: 0.7412, b: 0.8588, a: 1 },
			haze: Stage.haze_over({ near: 300, far: 700, colour: Fell.sky }),
			shadows: Ground({ count: 1, size: 2048, far: 400, low: -4, high: 48 }),
		},
		keys: Pasture.keys,
		game: Pasture.game,
		start: |_| Pasture.start(Pasture.usual),
		view: Pasture.view,
		show: Pasture.show,
		models: Kit.draw_models,
		packs: Kit.packs([Beasts.pack, Things.pack]),
		troops: Kit.troops({ figures: 10240, fallen: 16 }),
		stream: {
			cells: { dims: Flat, edge: Fell.terrain.edge, radii: [160, 320, 640], keep: 1, capacity: 512, in_flight: 16, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All },
			# The steps read the heights of `Drove` and no cell.
			zone: |_| no_cells,
			looks: |w| if (w.drove.snow) 1 else 0,
			from: Kit.workers(|io| RoccoWorker.open_cells!(io, Pasture.maker, 3)),
			ground: Kit.ground(Fell.terrain),
		},
	}

	## The service that makes the tiles of the land.
	maker : Worker.Service
	maker = RoccoWorker.cells("fell", Terrain.scratch, Terrain.tile({ edge: Fell.terrain.edge, height: Fell.height, material: Fell.material }))

	start : Start -> Pasture.W
	start = |{ kind, skip, eye }| {
		homes = Script.homes(1)
		w = {
			drove: Drove.start({ each, homes, seed: 1 }),
			coats: dressed(Store.with_capacity3(count), 0),
			hunters: hunting(Store.with_capacity3(2)),
			homes,
			plays: True,
			kind,
			since: 0,
			turn: 0,
			slid: 0,
			chosen: 1,
			hand: Out,
			trees: grown({}),
			over: Overhead.new({ ..Overhead.config, near: 10, far: 260, pitch: 0.78, width: Land.side, depth: Land.side }, { x: eye.x, z: eye.z }, eye.far),
			gesture: Gesture.new(Gesture.tuning),
		}
		skipped(w, skip)
	}

	view : Pasture.W, Actions(Act), Kit.Eye -> Pasture.W
	view = |w, acts, eye| {
		i = eye.frame
		screen = RoccoFrame.size(i)
		dt = (i.gap_ns.to_f32() / 1000000000).min(0.1)
		{ gesture, event } = Gesture.step(w.gesture, i.controls, i.gap_ns)
		turn = (if (acts.down(TurnRight)) 1.5 else 0) - (if (acts.down(TurnLeft)) 1.5 else 0)
		input = { ..Overhead.still(screen, dt), scroll: acts.axis2(Pan), turn: turn * dt }
		over = w.over.step(Overhead.follow(input, event), Land.height)
		hand = match Gesture.pointer(i.controls) {
			At(p) => match over.ground(p, screen, Land.height) {
				Ground(at) => At({ x: at.x, z: at.z })
				Sky => Out
			}
			_ => Out
		}
		held = if (i.controls.button_down(Primary)) hand else Out
		sent = match hand {
			At(at) if acts.pressed(Send) => sends(w, at)
			_ => w
		}
		{ ..sent, over, gesture, hand: held }
	}

	show : Pasture.W, Show -> Show
	show = |w, s|
		s.eye(Deep(w.over.camera()))
			.light(Sun({ toward: { x: -0.5, y: 0.75, z: -0.35 }, colour: { x: 1.95, y: 1.8, z: 1.5 }, casts: True }))
			.light(Ambient({ up: { x: 0.36, y: 0.43, z: 0.56 }, down: { x: 0.2, y: 0.18, z: 0.13 } }))
			.terrain()
			.models_with(w, things)
			.troops(w.coats)
			.troops(w.hunters)

	## One line for the page and for tests.
	report : Pasture.W -> Str
	report = |w| {
		rest = w.drove.flocks.fold(0.F32, |n, f| n + f.resting).floor_to_u64_try() ?? 0
		script = if (w.plays) "the script plays" else "you play"
		ground = "${if (w.drove.slide) ", the pass is closed" else ""}${if (w.drove.broken) ", the bridge is broken" else ""}${if (w.drove.snow) ", snow lies" else ""}"
		"${script}, ${rest.to_str()} of ${count.to_str()} sheep rest, flock ${(w.chosen + 1).to_str()} is chosen${ground}, step ${w.drove.tick.to_str()}"
	}
}

each : U32
each = 1250

count : U64
count = 10000

no_cells : Zone
no_cells = Zone.new({ edge: Fell.terrain.edge, radius: 1, keep: 0, delay: 1, per_step: 1, window: 1 })

# The dyes of the 8 flocks.
dyes : List(U32)
dyes = [0xFF30_30D8, 0xFFE0_7020, 0xFF20_C8F0, 0xFFB0_40B0, 0xFF30_A040, 0xFF30_80F0, 0xFFC0_B030, 0xFF50_4840]

dressed : Store(Pasture.Coat), U32 -> Store(Pasture.Coat)
dressed = |store, n|
	if n.to_u64() == count {
		store
	} else {
		angle = 6.2832 * Random.at({ seed: 5, key: n, salt: 1 }).unit()
		troop = Troop.start(Beasts.sheep, Beasts.graze, 0 - 4 * Random.at({ seed: 5, key: n, salt: 2 }).unit()).team(dyes.get((n // each).to_u64()) ?? 0)
		dressed(store.spawn3(Pasture.Coat.({ x: 0, y: 0, z: 0, fx: Math.sin(angle), fz: Math.cos(angle), number: n, troop })).0, n + 1)
	}

# The dog and the wolf. They are below the ground while they are not there.
hunting : Store(Pasture.Coat) -> Store(Pasture.Coat)
hunting = |store| {
	one = |model| Pasture.Coat.({ x: 0, y: -50, z: 0, fx: 0, fz: 1, number: 0, troop: Troop.start(model, Beasts.stand, 0) })
	store.spawn3(one(Beasts.dog)).0.spawn3(one(Beasts.wolf)).0
}

# ------------------------------------------------------------ a step

skipped : Pasture.W, U64 -> Pasture.W
skipped = |w, left| if (left == 0) w else skipped(stepped(w, script_of(w)), left - 1)

driven : Game.World(Pasture.W, {}, [Nothing]), Game.Ctx(Actions(Pasture.Act)) -> Game.World(Pasture.W, {}, [Nothing])
driven = |g, c| {
	acts = c.input
	g.edit(
		|w| {
			keyed = asked(w, acts)
			stepped(keyed.w, script_of(keyed.w).concat(keyed.deeds))
		},
	)
}

# The deeds of the script in this step.
script_of : Pasture.W -> List(Drove.Deed)
script_of = |w|
	if w.plays and w.drove.tick >= w.since {
		kind = Script.kinds.get(w.kind) ?? Cross
		Script.deeds(kind, places(w), 1, w.drove.tick - w.since)
	} else {
		[]
	}

# `Script` sends the flock i to the place i + 4. After each time, the sides are exchanged.
places : Pasture.W -> List(Drove.Point)
places = |w| if (w.turn % 2 == 0) w.homes else w.homes.map_with_index(|_, i| w.homes.get((i + 4) % 8) ?? { x: 0, z: 0 })

# The keys of the player. Each one stops the script.
asked : Pasture.W, Actions(Pasture.Act) -> { w : Pasture.W, deeds : List(Drove.Deed) }
asked = |w, acts| {
	d = w.drove
	at = w.over.focus()
	go = |by| w.homes.map_with_index(|_, i| Go(i, places(w).get((i + by) % 8) ?? { x: 0, z: 0 }))
	yours = { ..w, plays: False }
	if acts.pressed(Play) {
		{ w: { ..w, plays: !w.plays, since: d.tick }, deeds: [] }
	} else if acts.pressed(Cross) {
		{ w: { ..yours, turn: w.turn + 1 }, deeds: go(4) }
	} else if acts.pressed(Change) {
		{ w: yours, deeds: go(1 + d.tick % 7) }
	} else if acts.pressed(Wolf) {
		{ w: yours, deeds: [Run({ x: at.x - 60, z: at.z, vx: 9, vz: 0, r: 16, fear: 1.5, life: 14 })] }
	} else if acts.pressed(Thunder) {
		{ w: yours, deeds: [Run({ x: at.x, z: at.z, vx: 0, vz: 0, r: 900, fear: 4, life: 0.1 })] }
	} else if acts.pressed(Slide) {
		{ w: yours, deeds: [if (d.slide) Clear else Slide] }
	} else if acts.pressed(Bridge) {
		{ w: yours, deeds: [if (d.broken) Mend else Break] }
	} else if acts.pressed(Snow) {
		{ w: yours, deeds: [if (d.snow) Thaw else Snow] }
	} else {
		{ w, deeds: [] }
	}
}

# A click on a flock chooses it, and a click on another place sends the chosen one there.
sends : Pasture.W, Drove.Point -> Pasture.W
sends = |w, at| {
	near = w.drove.flocks.fold_with_index(
		{ i: 8.U64, d: 1.0e9.F32 },
		|best, f, i| {
			d = (f.x - at.x) * (f.x - at.x) + (f.z - at.z) * (f.z - at.z)
			if (d < best.d and d < f.radius * f.radius) { i, d } else best
		},
	)
	if (near.i < 8) { ..w, chosen: near.i, plays: False } else { ..w, plays: False, drove: Drove.act(w.drove, Go(w.chosen, at)) }
}

stepped : Pasture.W, List(Drove.Deed) -> Pasture.W
stepped = |w0, deeds| {
	{ drove, coats, hunters, homes, plays, kind, since, turn, slid, chosen, hand, trees, over, gesture } = w0
	# The dog runs where the player holds the button.
	acted = deeds.fold(drove, |d, deed| Drove.act(d, deed))
	herded = match hand {
		At(at) => Drove.act(acted, Run({ x: at.x, z: at.z, vx: 0, vz: 0, r: 13, fear: 0.8, life: Drove.dt * 1.5 }))
		Out => acted
	}
	next = Drove.step(herded)
	now = next.tick.to_f32() * Drove.dt
	beasts = next.beasts.saved().items
	(worn, _) = coats.each_out(
		0.U64,
		|_, c, i| match beasts.get(i) {
			Ok(b) => (dress(c, b, now), i + 1)
			Err(_) => (c, i + 1)
		},
	)
	wolf = next.threats.fold({ x: 0.F32, z: 0.F32, on: False }, |found, t| if (t.r == 16) { x: t.x, z: t.z, on: True } else found)
	dog = match hand {
		At(at) => { x: at.x, z: at.z, on: True }
		Out => { x: 0, z: 0, on: False }
	}
	(ran, _) = hunters.each_out(0.U64, |_, c, i| (hunt(c, if (i == 0) dog else wolf, next, now), i + 1))
	# The next interruption begins when nearly all rest.
	rest = next.flocks.fold(0.F32, |n, f| n + f.resting)
	ends = plays and next.tick > since + 700 and rest > 9900
	{
		drove: next,
		coats: worn,
		hunters: ran,
		homes,
		plays,
		kind: if (ends) (kind + 1) % 7 else kind,
		since: if (ends) next.tick + 40 else since,
		turn: if (ends) turn + 1 else turn,
		slid: if (next.slide) (if (slid == 0) next.tick else slid) else 0,
		chosen,
		hand,
		trees,
		over,
		gesture,
	}
}

# The coat of an animal after a step: it looks where it goes, and its clip is that of its speed.
dress : Pasture.Coat, Drove.Beast, F32 -> Pasture.Coat
dress = |c, b, now| {
	speed = (b.vx * b.vx + b.vz * b.vz).sqrt()
	moves = speed > 0.35 and !b.rests
	(fx, fz) = if (moves) turned(c, b.vx / speed, b.vz / speed) else (c.fx, c.fz)
	troop = if !moves {
		# One of five looks around.
		c.troop.play(if (c.number % 5 == 0) Beasts.stand else Beasts.graze, { now, fade: 0.4 })
	} else if speed < 3.4 {
		c.troop.play_paced(Beasts.walk, { speed, now, fade: 0.2 })
	} else {
		c.troop.play_paced(Beasts.run, { speed, now, fade: 0.2 })
	}
	Pasture.Coat.({ x: b.x, y: b.y, z: b.z, fx, fz, number: c.number, troop })
}

turned : Pasture.Coat, F32, F32 -> (F32, F32)
turned = |c, x, z| {
	(fx, fz) = (c.fx + (x - c.fx) * 0.3, c.fz + (z - c.fz) * 0.3)
	long = (fx * fx + fz * fz).sqrt()
	if (long > 0.01) (fx / long, fz / long) else (x, z)
}

hunt : Pasture.Coat, { x : F32, z : F32, on : Bool }, Drove.World, F32 -> Pasture.Coat
hunt = |c, to, drove, now|
	if to.on {
		(dx, dz) = (to.x - c.x, to.z - c.z)
		far = (dx * dx + dz * dz).sqrt()
		# It comes from below the ground at the place itself.
		way = if (c.y < -40 or far < 1.2) far else 1.2
		at = if (far > 0.05) { x: c.x + dx / far * way, z: c.z + dz / far * way } else { x: c.x, z: c.z }
		(fx, fz) = if (far > 0.05) turned(c, dx / far, dz / far) else (c.fx, c.fz)
		troop = if (far > 0.2) c.troop.play_paced(Beasts.run, { speed: way / Drove.dt, now, fade: 0.15 }) else c.troop.play(Beasts.stand, { now, fade: 0.2 })
		Pasture.Coat.({ x: at.x, y: Drove.height(drove, at), z: at.z, fx, fz, number: 0, troop })
	} else {
		Pasture.Coat.({ x: c.x, y: -50, z: c.z, fx: c.fx, fz: c.fz, number: 0, troop: c.troop })
	}

# ------------------------------------------------------------ the things of the land

stand : F32, F32, F32, F32 -> Store.Pose3
stand = |x, y, z, angle| { x, y, z, qx: 0, qy: Math.sin(angle / 2), qz: 0, qw: Math.cos(angle / 2) }

roll : U32, U32, F32, F32 -> F32
roll = |key, salt, low, high| Random.at({ seed: 9, key, salt }).between(low, high)

# The trees of the groves, and pines on the rocks where no animal goes.
grown : {} -> List(Pasture.Tree)
grown = |{}| {
	groves = Land.groves.fold_with_index(
		[],
		|all, g, n|
			[0, 1, 2, 3, 4, 5, 6, 7, 8].fold(
				all,
				|l, i| {
					key = n.to_u32_wrap() * 16 + i
					(far, angle) = (g.r * 0.92 * ((i.to_f32() + 0.3) / 9).sqrt(), 2.4 * i.to_f32() + roll(key, 1, 0, 1))
					(x, z) = (g.x + far * Math.cos(angle), g.z + far * Math.sin(angle))
					l.append({ model: if (roll(key, 2, 0, 1) < 0.7) Things.oak.id else Things.pine.id, at: stand(x, Land.height(x, z) - 0.2, z, roll(key, 3, 0, 6.28)) })
				},
			),
	)
	var $all = groves
	var $i = 0.U32
	while $i < 1400 and $all.len() < 260 {
		(x, z) = (roll($i, 11, 4, 508), roll($i, 12, 230, 310))
		(at, dx, dz) = (Land.height(x, z), Land.height(x + 1, z), Land.height(x, z + 1))
		steep = ((dx - at) * (dx - at) + (dz - at) * (dz - at)).sqrt()
		if steep > 1.05 and steep < 1.7 {
			$all = $all.append({ model: Things.pine.id, at: stand(x, at - 0.4, z, roll($i, 13, 0, 6.28)) })
		}
		$i = $i + 1
	}
	$all
}

things : Models, Pasture.W, F32 -> Models
things = |models, w, alpha| {
	wooded = w.trees.fold(models, |m, t| m.one(Look.model(if (t.model == Things.oak.id) Things.oak else Things.pine), t.at))
	bridged = bridge(wooded, w.drove.broken)
	flagged = match w.drove.flocks.get(w.chosen) {
		Ok(f) => {
			y = Drove.height(w.drove, { x: f.x, z: f.z })
			dye = dyes.get(w.chosen) ?? 0
			bridged.one(Look.box(0.09, 5, 0.09, 0xFF40_4850), stand(f.x, y + 5, f.z, 0)).one(Look.box(1.3, 0.75, 0.05, dye), stand(f.x + 1.35, y + 9.2, f.z, 0))
		}
		Err(_) => bridged
	}
	if (w.slid > 0) rocks(flagged, (w.drove.tick - w.slid).to_f32() * Drove.dt + alpha * Drove.dt, 0) else flagged
}

# The rocks of the slide come from both walls of the pass, within 2 s.
rocks : Models, F32, U32 -> Models
rocks = |models, age, n|
	if n == 130 {
		models
	} else {
		area = Land.slide
		(x, z) = (roll(n, 21, 176, 206), roll(n, 22, area.z0 + 0.5, area.z1 - 0.5))
		t = (age / 1.4 - roll(n, 23, 0, 0.5)).max(0).min(1)
		side = if (x < Land.pass_x) -1 else 1
		(px, up) = (x + side * (1 - t) * 14, (1 - t) * (1 - t) * 3 + 2.2 * Math.sin(3.1416 * t) * (1 - t))
		size = roll(n, 24, 0.7, 2.3)
		half = roll(n, 25, 0, 3) + (1 - t) * 4
		pose = { x: px, y: Land.height(px, z) + up + size * 0.25, z, qx: Math.sin(half) * 0.6, qy: Math.sin(half) * 0.8, qz: 0, qw: Math.cos(half) }
		rocks(models.one(Look.model(Things.rock).scale(size), pose), age, n + 1)
	}

# The deck is of planks across, on two banks. A broken bridge has lost those in the middle.
bridge : Models, Bool -> Models
bridge = |models, broken| {
	(x, z, y) = (Land.bridge_x, Land.river_z(Land.bridge_x), Land.deck({}))
	planks = [-10, -9, -8, -7, -6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10].fold(
		models,
		|m, i|
			if broken and I64.abs(i) < 4 {
				m
			} else {
				m.one(Look.box(11.5, 0.12, 0.47, if (i % 2 == 0) 0xFF4C_6F92 else 0xFF44_6486), stand(x, y - 0.12, z + i.to_f32() * 1.0, 0))
			},
	)
	[-11.6, 11.6].fold(
		planks,
		|m, dx|
			[-9, -5, 5, 9].fold(m, |m1, dz| m1.one(Look.box(0.16, 0.65, 0.16, 0xFF38_5070), stand(x + dx, y + 0.5, z + dz, 0)))
				.one(Look.box(0.1, 0.09, 2.6, 0xFF38_5070), stand(x + dx, y + 1.05, z - 7.4, 0))
				.one(Look.box(0.1, 0.09, 2.6, 0xFF38_5070), stand(x + dx, y + 1.05, z + 7.4, 0)),
	)
}
