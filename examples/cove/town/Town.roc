import Guard
import Labels
import Person
import Signals
import Streets
import assets.Look
import draw.Models
import input.Actions
import math.Camera
import math.Math
import phys.Phys
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import scene.Level
import stage.Stage

## A town with a guard and 200 people, each with a name over the head. Walls hide the names.
Town :: [].{
	W : {
		people : Store(Person),
		guards : Store(Guard),
		player : Phys.Pose,
		yaw : F32,
		pitch : F32,
		halts : U64,
	}

	spec : Kit.Spec(Town.W, Signals.Act, Signals.Ev, Signals.Cue)
	spec = { canvas: "town", picture: { ..Stage.solid, clear: sky }, keys: Signals.keys, game, start, show, models: Kit.draw_models, words: Labels.book }

	## How many people the town has.
	count : U64
	count = 200

	people : Game.Lens(Town.W, Store(Person), b, c)
	people = |w, b, f| {
		(a, c) = f(w.people, b)
		({ ..w, people: a }, c)
	}

	guards : Game.Lens(Town.W, Store(Guard), b, c)
	guards = |w, b, f| {
		(a, c) = f(w.guards, b)
		({ ..w, guards: a }, c)
	}

	start : {} -> Town.W
	start = |_| {
		var $people = Store.with_capacity3(Town.count)
		var $i = 0.U64
		while $i < Town.count {
			$people = $people.spawn3(person($i)).0
			$i = $i + 1
		}
		{
			people: $people,
			guards: Store.with_capacity3(1).spawn3(Guard.new({})).0,
			player: { ..Phys.identity, x: 0, z: -17 },
			yaw: 0,
			pitch: 0.4,
			halts: 0,
		}
	}
}

# The people go around the houses in turn, each on a path of its own.
person : U64 -> Person
person = |i| {
	house = i.rem_by(12)
	rank = (i // 12).to_f32()
	rx = 3 + 0.08 * rank
	rz = 2.5 + 0.08 * rank
	round = 4 * (rx + rz)
	start = (i * 37).rem_by(101).to_u32_wrap().to_f32() / 101 * round
	Person.({ cx: (house.rem_by(4)).to_u32_wrap().to_f32() * 10 - 15, cz: (house // 4).to_u32_wrap().to_f32() * 10 - 10, rx, rz, way: start, speed: 0.6 + (i * 13).rem_by(7).to_u32_wrap().to_f32() * 0.12, name: i })
}

game : Game.Spec(Town.W, Actions(Signals.Act), Signals.Ev, Signals.Cue, RoccoFrame.Lent)
game = {
	step_ns: 16666667,
	max_steps: 4,
	events: 8,
	cues: { room: 4, window: 0 },
	stores: [Game.store3("people", Town.people), Game.store3("guards", Town.guards)],
	phases: [
		Game.run("walk", walk),
		Game.each("people", Town.people, Person.step),
		Game.each_out("guards", Town.guards, |w| w.player, Guard.step),
		Game.on("events", |g, _, ev| match ev {
			Halted => g.edit(|w| { ..w, halts: w.halts + 1 })
		}),
	],
	huds: [Game.hud("halts", |w| w.halts)],
	merge: Actions.merge,
}

Ctx : Game.Ctx(Actions(Signals.Act))

# The player walks where the camera looks, and stops at the walls of a house.
walk : Game.World(Town.W, Signals.Ev, Signals.Cue), Ctx -> Game.World(Town.W, Signals.Ev, Signals.Cue)
walk = |g, c| {
	turn = c.input.motion2(Look)
	stick = c.input.axis2(Move)
	dt = c.dt
	g.edit(|w| {
		yaw = w.yaw - turn.x
		pitch = (w.pitch - turn.y).min(1.2).max(0.05)
		(sin, cos) = (Math.sin(yaw) * 4 * dt, Math.cos(yaw) * 4 * dt)
		x = w.player.x + stick.y * sin - stick.x * cos
		z = w.player.z + stick.y * cos + stick.x * sin
		kept_x = if (inside_house(x, w.player.z)) w.player.x else x
		kept_z = if (inside_house(kept_x, z)) w.player.z else z
		{ ..w, yaw, pitch, player: { ..w.player, x: kept_x, z: kept_z } }
	})
}

inside_house : F32, F32 -> Bool
inside_house = |x, z| {
	column = nearest((x + 15) / 10).max(0).min(3) * 10 - 15
	row = nearest(z / 10).max(-1).min(1) * 10
	(x - column).abs() < 2.8 and (z - row).abs() < 2.3
}

nearest : F32 -> F32
nearest = |v| (v.round_to_i32_try() ?? 0).to_f32()

show : Town.W, Show -> Show
show = |w, s| {
	back = 6
	eye = {
		x: w.player.x - Math.sin(w.yaw) * back * Math.cos(w.pitch),
		y: 1.2 + back * Math.sin(w.pitch),
		z: w.player.z - Math.cos(w.yaw) * back * Math.cos(w.pitch),
	}
	s.eye(Deep(Camera.look_at(eye, { x: w.player.x, y: 1.4, z: w.player.z })))
		.light(Sun({ toward: { x: 0.5, y: 0.8, z: -0.45 }, colour: { x: 2.4, y: 2.2, z: 2 }, casts: True }))
		.light(Ambient({ up: { x: 0.45, y: 0.55, z: 0.7 }, down: { x: 0.2, y: 0.18, z: 0.15 } }))
		.models_with(Streets.streets, |models, streets, _| streets.scenery(models, Models.one))
		.models(w.people)
		.models(w.guards)
		.model(Look.ball(0.35, 0xFF30_D0F0), { x: w.player.x, y: 0.35, z: w.player.z, qx: 0, qy: 0, qz: 0, qw: 1 })
		# `Blend` is depth tested, so a wall that is nearer hides a name. The names of a store have one
		# distance, so a name lies over the names before it in the store, also over a nearer one.
		.sprites3(0, w.people)
		.sprites3(0, w.guards)
}

sky : { r : F32, g : F32, b : F32, a : F32 }
sky = { r: 0.55, g: 0.72, b: 0.88, a: 1 }
