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
import game.Chase
import input.Actions
import input.Mapper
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
	phases: Bodies.phases(World.sim, touched, [
		Bodies.pair("players", World.players, World.sim),
		Bodies.pair("loose", World.loose, World.sim),
		Bodies.pair("rafts", World.rafts, World.sim),
	], [
		Game.run("enter", enter),
		Game.run("look", look_around),
		Game.each_out("players", World.players, |w| w.yaw, Player.step),
		Game.each("rafts", World.rafts, Pieces.Raft.step),
		Game.each_out("coins", World.coins, |w| w.player, Pieces.Coin.step),
		Game.on("events", happened),
		Game.each_out("loose", World.loose, |w| w.blow, Pieces.Loose.step),
	]),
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
		(Kind(Lamp), _) => Bodies.spawn_joined(g, World.loose, World.sim, Pieces.lamp(row.at), { joint: |held| Pieces.rope(held, row.at), hold: |l, joint| l.hang(joint, row.at) })
		_ => g
	}

look_around : Cove.G, Cove.Ctx -> Cove.G
look_around = |g, c| {
	turn = c.input.motion2(Look)
	g.edit(|w| {
		yaw = w.yaw - turn.x
		pitch = (w.pitch + turn.y).min(0.2).max(-1.2)
		player = w.players.fold(w.player, |_, _, p| p.body.at)
		chase = w.chase.step(w.sim, Chase.tuning, { at: { x: player.x, y: player.y + 0.6, z: player.z }, yaw, pitch, mask: Arena.blocks_view, dt: c.dt })
		{ ..w, yaw, pitch, player, chase, blow: NoBlow }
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
		Broke(joint) => {
			at = g.read(|w| { x: w.player.x, y: w.player.y, z: w.player.z })
			g.over(World.loose, |all| all.each(joint, Pieces.Loose.fall)).cue(0, Snap(at))
		}
		_ => g
	}

show : World.W, Show -> Show
show = |w, s| {
	# Read before the chain: a read of `s` inside of it makes each turn copy the frame.
	(device, size) = (s.device(), s.size())
	target = w.players.fold_drawn3(s.alpha(), { x: 0, y: 0, z: 0 }, |_, _, _, at| { x: at.x, y: at.y + 1.6, z: at.z })
	s.eye(Deep(w.chase.camera({ at: target, yaw: w.yaw, pitch: w.pitch, alpha: s.alpha() })))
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
		.hud({ loot: w.loot, device, size }, hud)
}

hud : Pen, { loot : U64, device : Mapper.Device, size : Stage.Size } -> Pen
hud = |pen, { loot, device, size }| {
	p1 = pen.number({ value: loot.to_i64_wrap(), decimals: 0, plus: False }, { ink, size: 32, unit: Px, colour: 0xFF60_D0FF, align: Start }, { x: 24, y: 48, z: 0 })
	if (device == Touch) buttons(p1, size, 0) else p1
}

# A disc in the middle of each area of `Signals.touch` that is a button.
buttons : Pen, Stage.Size, U64 -> Pen
buttons = |pen, size, i|
	match Signals.touch.get(i) {
		Ok({ x, y, width, height, kind: Press }) => {
			at = { x: (x + width / 2) * size.width.to_f32() / size.scale, y: (y + height / 2) * size.height.to_f32() / size.scale, angle: 0 }
			buttons(pen.disc({ image: Book.white, w: 64, h: 64, tint: if (i == 0) 0x80FF_FFFF else 0x8060_80FF }, at), size, i + 1)
		}
		Ok(_) => buttons(pen, size, i + 1)
		Err(_) => pen
	}

shine : Stage, Store.Id, Pieces.Loose, Store.Pose3 -> Stage
shine = |stage, _, thing, { x, y, z, .. }| if (thing.is_lamp()) stage.light(Point({ at: { x, y, z }, range: 7, colour: { x: 5, y: 2.8, z: 1 } })) else stage

ink : Book.InkId
ink = Book.ink(Book.tiny, "tiny")

sky : { r : F32, g : F32, b : F32, a : F32 }
sky = { r: 0.55, g: 0.72, b: 0.88, a: 1 }
