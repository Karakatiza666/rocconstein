import Arena
import Knight
import Pieces
import Player
import Props
import Signals
import Sounds
import World
import assets.Look
import draw.Models
import draw.Pen
import game.Bodies
import game.Loop
import input.Actions
import math.Camera
import math.Vec3
import phys.Phys
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import scene.Level
import sound.Speakers
import stage.Stage
import text.Book

## A small game in a yard by the sea: a knight walks, jumps, rides a raft, takes coins, and hits
## crates and lamps with a sword.
Cove :: [].{
	G : Game.World(World.W, Signals.Ev, Signals.Cue)

	Ctx : Game.Ctx(Actions(Signals.Act))

	spec : Kit.Spec(World.W, Signals.Act, Signals.Ev, Signals.Cue)
	spec = { canvas: "cove", picture: { ..Stage.solid, clear: sky }, keys: Signals.keys, game, start: World.start, show, models: Kit.draw_models, packs: Kit.packs([Knight.pack, Props.pack, Sounds.pack]), sounds: Speakers.take }

	## The picture for phones.
	light_picture : Stage.Config
	light_picture = { ..Stage.light_solid, clear: sky }
}

game : Game.Spec(World.W, Actions(Signals.Act), Signals.Ev, Signals.Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 64,
	cues: { room: 64, window: 0 },
	stores: [Game.store3("players", World.players), Game.store3("loose", World.loose), Game.store3("rafts", World.rafts), Game.store3("coins", World.coins)],
	phases: [
		Loop.contacts("contacts", World.sim, touched),
		Bodies.follow("follow players", World.players, World.sim),
		Bodies.follow("follow loose", World.loose, World.sim),
		Bodies.follow("follow rafts", World.rafts, World.sim),
		Game.run("enter", enter),
		Game.run("look", look_around),
		Game.each_out("players", World.players, |w| w.yaw, Player.step),
		Game.each("rafts", World.rafts, Pieces.Raft.step),
		Game.each_out("coins", World.coins, |w| w.player, Pieces.Coin.step),
		Game.on("events", happened),
		Game.each_out("loose", World.loose, |w| w.blow, Pieces.Loose.step),
		Bodies.drive("drive players", World.players, World.sim),
		Bodies.drive("drive loose", World.loose, World.sim),
		Bodies.drive("drive rafts", World.rafts, World.sim),
		Loop.seal("seal", World.sim),
	],
	huds: [Game.hud("loot", |w| w.loot)],
	merge: Actions.merge,
}

# The level comes in over several steps, eight things in each.
enter : Cove.G, Cove.Ctx -> Cove.G
enter = |g, _| {
	first = g.read(|w| w.row)
	if first < Arena.arena.len() {
		(g2, next) = Arena.arena.enter(g, { first, count: 8 }, place)
		g2.edit(|w| { ..w, row: next })
	} else {
		g
	}
}

place : Cove.G, Level.Row(Arena.Kind), Level.Built(Arena.Kind) -> Cove.G
place = |g, row, _|
	match (row.kind, row.body) {
		(Plain, Body(spec)) => g.over(World.sim, |s| s.add(spec).0)
		(Kind(Start), _) => g.spawn3(World.players, Player.new(row.at))
		(Kind(Coin), _) => g.spawn3(World.coins, { at: row.at, turn: row.at.x, taken: False })
		(Kind(Crate), Body(spec)) => g.spawn3(World.loose, Pieces.crate(spec))
		(Kind(Raft({ to })), Body(spec)) => g.spawn3(World.rafts, Pieces.raft(spec, to))
		(Kind(Lamp), _) => hang(g, row.at)
		_ => g
	}

# A lamp needs its body before the rope can hold it.
hang : Cove.G, Phys.Pose -> Cove.G
hang = |g, hook| {
	spec = Pieces.lamp_spec(hook)
	match g.ask(World.sim, |s| s.add(spec)) {
		(g2, Ok(body)) => {
			(g3, joint) = g2.ask(World.sim, |s| s.join(Pieces.rope(body, hook)))
			g3.spawn3(World.loose, Pieces.lamp(body, spec, { joint: joint ?? crash "no room for the rope of a lamp", hook: { x: hook.x, y: hook.y, z: hook.z } }))
		}
		(_, Err(_)) => crash "no room for a lamp"
	}
}

look_around : Cove.G, Cove.Ctx -> Cove.G
look_around = |g, c| {
	turn = c.input.motion2(Look)
	g.edit(|w| {
		..w,
		yaw: w.yaw - turn.x,
		pitch: (w.pitch + turn.y).min(0.2).max(-1.2),
		player: w.players.fold(w.player, |_, _, p| p.body.at),
		blow: NoBlow,
	})
}

happened : Cove.G, Cove.Ctx, Signals.Ev -> Cove.G
happened = |g, _, ev|
	match ev {
		Struck(blow) => g.edit(|w| { ..w, blow: Blow(blow) })
		Found => g.edit(|w| { ..w, loot: w.loot + 1 })
	}

touched : Cove.G, Cove.Ctx, Phys.Event -> Cove.G
touched = |g, _, ev|
	match ev {
		Hit({ impulse, at, .. }) if impulse > 1.5 => g.cue(0, Knock(at))
		Broke(joint) => g.over(World.loose, |all| all.each(joint, Pieces.Loose.fall)).cue(0, Snap(g.read(|w| { x: w.player.x, y: w.player.y, z: w.player.z })))
		_ => g
	}

show : World.W, Show -> Show
show = |w, s| {
	target = w.players.fold_drawn3(s.alpha(), { x: 0, y: 0, z: 0 }, |_, _, _, at| { x: at.x, y: at.y + 1.6, z: at.z })
	way = Camera.forward(w.yaw, w.pitch)
	far = free_way(w, target, way)
	behind = Vec3.add(target, Vec3.scale(way, -far))
	# With a wall close behind, the camera looks from above, not into the helmet.
	eye = { ..behind, y: behind.y + (3 - far).max(0) }
	s.eye(Deep(Camera.look_at(eye, target)))
		.light(Sun({ toward: { x: 0.5, y: 0.8, z: -0.45 }, colour: { x: 2.6, y: 2.4, z: 2.1 }, casts: True }))
		.light(Ambient({ up: { x: 0.45, y: 0.55, z: 0.7 }, down: { x: 0.2, y: 0.18, z: 0.15 } }))
		.stage(w.loose, |stage, all, alpha| all.fold_drawn3(alpha, stage, shine))
		.models_with(Arena.arena, |models, arena, _| arena.scenery(models, Models.one))
		.models(w.loose)
		.models_with(w.loose, |models, all, alpha| all.fold_drawn3(alpha, models, Pieces.Loose.draw_rope))
		.models(w.rafts)
		.models(w.coins)
		.models_with(w.players, |models, all, alpha| models.actors_with(all, alpha, |m, _, knight| m.attach(knight, Knight.hand, Look.model(Knight.sword))))
		.music(Signals.waves)
		.hud(w.loot, |pen, n| pen.number({ value: n.to_i64_wrap(), decimals: 0, plus: False }, { ink, size: 32, unit: Px, colour: 0xFF60_D0FF, align: Start }, { x: 24, y: 48, z: 0 }))
}

# How far the camera can stand behind the player with no wall between them.
free_way : World.W, Vec3.Vec3, Vec3.Vec3 -> F32
free_way = |w, { x, y, z }, way| {
	far = 6
	ask = { what: Ray({ dx: -way.x, dy: -way.y, dz: -way.z, len: far }), from: { ..Phys.identity, x, y, z }, mask: Arena.blocks_view, at: Now }
	match w.sim.ray_at(w.sim.view_step(), ask) {
		Ok(Hit({ x: hx, y: hy, z: hz, .. })) => (Vec3.length(Vec3.sub({ x: hx, y: hy, z: hz }, { x, y, z })) - 0.2).max(1)
		_ => far
	}
}

shine : Stage, Store.Id, Pieces.Loose, Store.Pose3 -> Stage
shine = |stage, _, thing, { x, y, z, .. }| if (thing.is_lamp()) stage.light(Point({ at: { x, y, z }, range: 7, colour: { x: 5, y: 2.8, z: 1 } })) else stage

ink : Book.InkId
ink = Book.ink(Book.tiny, "tiny")

sky : { r : F32, g : F32, b : F32, a : F32 }
sky = { r: 0.55, g: 0.72, b: 0.88, a: 1 }
