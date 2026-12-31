import Hills
import Knight
import Props
import Signals
import Things
import World
import core.Worker
import game.Bodies
import input.Actions
import math.Camera
import math.Math
import math.Vec3
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoWorker
import rocco.Show
import stage.Stage
import stream.Zone
import terrain.Ground
import terrain.Terrain
import text.Book

## A walk over endless hills. Two workers make the cells of the land ahead of the player, and the
## cells behind the player are dropped.
Trek :: [].{
	G : Game.World(World.W, Signals.Ev, Signals.Cue)

	Ctx : Game.Ctx(Actions(Signals.Act))

	spec : Kit.Spec(World.W, Signals.Act, Signals.Ev, Signals.Cue)
	spec = {
		canvas: "trek",
		picture: { ..Stage.solid, clear: sky, haze, shadows: Cascades({ count: 3, size: 2048, far: 140 }) },
		keys: Signals.keys,
		game: Trek.game,
		start: World.start,
		show,
		models: Kit.draw_models,
		packs: Kit.packs([Knight.pack, Props.pack]),
		words,
		text_of: |_| "The land ahead does not load. Trying again",
		stream: {
			cells: { dims: Flat, edge: Hills.edge, radii: [96, 192, 384, 768, 1536], keep: 1, capacity: 512, in_flight: 8, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes: [], only: All },
			zone: |w| w.zone,
			seed: |w| w.seed,
			from: Kit.workers(|io| RoccoWorker.open_cells!(io, Trek.maker, 2)),
			ground: Kit.ground(Hills.terrain),
		},
	}

	## The picture for phones.
	light_picture : Stage.Config
	light_picture = { ..Stage.light_solid, clear: sky, haze }

	## The service that makes the cells.
	maker : Worker.Service
	maker = RoccoWorker.cells("hills", Terrain.scratch, Terrain.tile({ edge: Hills.edge, height: Hills.height, material: Hills.material }))

	game : Game.Spec(World.W, Actions(Signals.Act), Signals.Ev, Signals.Cue, RoccoFrame.Lent)
	game = {
		step_ns: 16666667,
		max_steps: 4,
		events: 64,
		cues: { room: 4, window: 0 },
		stores: [Game.store3("walkers", World.walkers), Game.store3("crates", World.crates)],
		phases: [
			Zone.phase("cells", World.zone, |w| w.zone, |w| w.spots, RoccoFrame.here, |change| Land(change)),
			Ground.phase("ground", World.ground, World.sim, |w| w.zone, |x| x.cache.cells),
		].concat(
			Bodies.phases(
				World.sim,
				|g, _, _| g,
				[
					Bodies.pair("walkers", World.walkers, World.sim),
					Bodies.pair("crates", World.crates, World.sim),
				],
				[
					Game.run("look", look_around),
					Game.on("events", happened),
					Game.each_out("walkers", World.walkers, |w| { yaw: w.yaw, stick: w.stick }, Things.Walker.step),
					Game.each_out("crates", World.crates, |w| w.zone, Things.Crate.step),
				],
			),
		),
		huds: [Game.hud("metres", |w| w.metres.floor_to_u64_try() ?? 0)],
		merge: Actions.merge,
	}
}

look_around : Trek.G, Trek.Ctx -> Trek.G
look_around = |g, c| {
	turn = c.input.motion2(Look)
	g.edit(
		|w| {
			player = w.walkers.fold(w.player, |_, _, p| p.body.at)
			(dx, dz) = (player.x - w.player.x, player.z - w.player.z)
			{
				..w,
				player,
				stick: c.input.axis2(Move),
				yaw: w.yaw - turn.x,
				pitch: (w.pitch + turn.y).min(0.3).max(-1.2),
				metres: w.metres + Math.sqrt(dx * dx + dz * dz),
				spots: w.spots.set(0, { x: player.x, z: player.z }) ?? [],
			}
		},
	)
}

# The crates of a cell come with it. The walker comes with the first cell.
happened : Trek.G, Trek.Ctx, Signals.Ev -> Trek.G
happened = |g, _, ev|
	match ev {
		Land(Enter(cell)) => {
			seed = g.read(|w| w.seed)
			with_crates = Things.crates_of(seed, cell).fold(g, |g1, crate| g1.spawn3(World.crates, crate))
			if (g.read(|w| w.walkers.len()) == 0 and cell.x == 0 and cell.z == 0) with_crates.spawn3(World.walkers, Things.Walker.new(seed, 0, 0)) else with_crates
		}
		Land(Leave(_)) => g
	}

show : World.W, Show -> Show
show = |w, s| {
	head = w.walkers.fold_drawn3(s.alpha(), { x: 0, y: Hills.ground(w.seed, 0, 0) + 1.6, z: 0 }, |_, _, _, at| { x: at.x, y: at.y + 1.6, z: at.z })
	eye = Vec3.sub(head, Vec3.scale(Camera.forward(w.yaw, w.pitch), 6))
	trouble = s.trouble()
	s.eye(Deep(Camera.look_at({ ..eye, y: eye.y + Hills.lift(w.seed, head, eye) }, head)))
		.light(Sun({ toward: { x: 0.5, y: 0.6, z: -0.45 }, colour: { x: 2.6, y: 2.4, z: 2.1 }, casts: True }))
		.light(Ambient({ up: { x: 0.45, y: 0.55, z: 0.7 }, down: { x: 0.2, y: 0.18, z: 0.15 } }))
		.terrain()
		.models(w.crates)
		.actors(w.walkers)
		.hud(trouble.seconds, |pen, seconds| if (seconds > 1) pen.text(Book.word(words, "trouble"), { ink: Book.ink(words, "bold"), size: 22, unit: Px, colour: 0xFFFF_FFFF, align: Start }, { x: 24, y: 48, z: 0 }) else pen)
}

words : Book.Spec
words = {
	..Book.tiny,
	fonts: [{ name: "bold", source: Host({ family: "system-ui, sans-serif", weight: 700, chars: FromWords }), px: 48, spread: 6 }],
	inks: [{ name: "bold", font: "bold", outline: 0.09, outline_colour: 0xFF25_1418, soft: 0, min_px: 0, max_px: 0 }],
	words: [{ key: "trouble", font: "bold" }],
}

# It ends before the last cells of the land.
haze : [NoHaze, Haze(Stage.HazePart)]
haze = Stage.haze_over({ near: 150, far: 1450, colour: Hills.sky })

sky : { r : F32, g : F32, b : F32, a : F32 }
sky = { r: 0.6196, g: 0.7608, b: 0.8784, a: 1 }
