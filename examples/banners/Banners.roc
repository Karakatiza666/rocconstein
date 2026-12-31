import areas.Areas
import assets.Library
import draw.Canvas
import draw.Marks
import input.Actions
import input.Bindings
import live.Live
import math.Math
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import save.Save
import scene.Ref
import scene.Table
import stage.Stage
import terrain.Terrain
import terrain.Water
import Act
import Aim
import Battle
import Cue
import Foot
import Ground
import Heath
import Keys
import Houses
import Land
import Meadow
import Nation
import Objects
import Powder
import Rule
import Shape
import Soil
import Sounds
import Stats
import Tables
import View
import Village
import Voices
import World

## The strategy demo as a game of `Kit`: the battle, the tables of its rules, and the view of the
## player.
Banners :: [].{

	W : Battle.W(Banners.Rest)

	K : Kit(Banners.W, Act, Battle.Ev, Cue)

	Rest : {
		rules : Table.Built(Rule.Kind),
		nations : Table.Built(Nation.Row),
		shapes : Table.Built(Shape.Row),
		maps : Table.Built(Ground.Row),
		plans : Table.Built(Aim),
		# The numbers of Veldany and of Karsk.
		sides : List(Stats),
		view : View,
		trees : List(Land.Tree),
		# Who plays each side of a war.
		levels : List([Person, Easy, Normal, Hard]),
	}

	spec : World.Setup -> Kit.Spec(Banners.W, Act, Battle.Ev, Cue)
	spec = |setup| {
		canvas: "banners",
		picture: Banners.picture,
		keys: Banners.keys,
		game,
		start: |_| start(setup),
		view: Banners.view,
		show: Banners.show,
		models: Kit.draw_models,
		packs: Kit.packs([Foot.pack, Houses.pack, Sounds.pack]),
		library: Banners.library,
		sounds: |speakers, books, cues| speakers.take_with(books, cues, Voices.of),
		passes: |{ battle, rest }, pen, eye, cues| {
			(v, pen1) = rest.view.smoke(pen, eye, cues)
			({ battle, rest: { ..rest, view: v } }, pen1)
		},
		objects: Kit.objects({ of: |w| w.rest.view.gpu, put: |{ battle, rest }, gpu| { battle, rest: { ..rest, view: { ..rest.view, gpu } } }, make!: Objects.make! }),
		troops: Kit.troops({ figures: 10240, fallen: World.bodies }),
		stream: Banners.ground,
		no_gpu: Kit.run_without_gpu,
		live: Live.tables({
			tables: [
				Live.table("Rules.rows", |w| w.rest.rules, |w, rules| counted({ ..w, rest: { ..w.rest, rules } }, w.rest.nations)),
				Live.table("Nations.rows", |w| w.rest.nations, |w, nations| counted({ ..w, rest: { ..w.rest, nations } }, nations)),
				Live.table("Shapes.rows", |w| w.rest.shapes, |w, shapes| Ok({ ..w, rest: { ..w.rest, shapes } })),
				Live.table("Maps.rows", |w| w.rest.maps, |w, maps| Ok({ ..w, rest: { ..w.rest, maps } })),
				Live.table("Plans.rows", |w| w.rest.plans, |w, plans| Ok({ ..w, rest: { ..w.rest, plans } })),
			],
			sections: |{}| [Save.part("tick", |w| w.battle.base.tick, |w, _| Ok(w))],
			rejoin: |{}| [],
		}),
	}

	## The tables with the view of the player, who has the first side.
	resting : View -> Banners.Rest
	resting = |view_| { rules: Tables.rules, nations: Tables.nations, shapes: Tables.shapes, maps: Tables.maps, plans: Tables.plans, sides: Tables.sides, view: view_, trees: Land.trees({}), levels: [] }

	picture : Stage.Config
	picture = {
		..Stage.above,
		clear: { r: 0.6196, g: 0.7412, b: 0.8588, a: 1 },
		haze: Stage.haze_over({ near: 260, far: 620, colour: Meadow.sky }),
		shine: Stage.sky_shine,
		shadows: Ground({ count: 1, size: 2048, far: 400, low: -4, high: 30 }),
	}

	keys : Bindings(Act)
	keys = Bindings.new(
		[("pan", Pan), ("zoom", Zoom), ("turn", Turn), ("select", Select), ("order", Order), ("add", Add), ("stop", Stop), ("hold", Hold), ("line", Line), ("column", Column), ("square", Square), ("group1", Group1), ("group2", Group2), ("group3", Group3), ("group4", Group4), ("keep", Keep), ("menu", Menu)],
		[Keys.play],
	)

	## The ground of the picture: the heights of `Land.height` and the areas of `Heath.rocl`. The
	## steps read the functions of `Land`.
	ground : Kit.CellStream(w, Kit(w, Act, Battle.Ev, Cue))
	ground = land_of(Banners.soil)

	## `ground` for a phone: an atlas of 640 texels a level holds the drawn paint in 13 MB of the
	## GPU, not in 34.
	phone_ground : Kit.CellStream(w, Kit(w, Act, Battle.Ev, Cue))
	phone_ground = land_of({ ..Banners.soil, level: 640 })

	## The paint of the ground.
	soil : Areas.Layer
	soil = Heath.built.picture({ look: Soil.look })

	## The pond, whose bed is in `Heath.rocl`. For the steps it is a wall (`Land.cost`).
	waters : List(Water.Body)
	waters = {
		{ x, z, r } = Land.pond
		[{ level: Land.pond_level, area: { x0: x - r - 1, z0: z - r - 1, x1: x + r + 1, z1: z + r + 1 }, look: { ..Water.lake, clear: 0.6 } }]
	}

	## The room for the models of the packs, about twice what they need. `Library.defaults` takes 16 MB of the GPU.
	library : Library.Config
	library = { ..Library.defaults, vertices: 65536, skinned: 8192, indices: 131072, materials: 256, joints: 256, keys: 16384, packs: [Foot.pack, Houses.pack, Sounds.pack] }

	## A spec of this folder with `phone_picture` and `phone_ground`.
	on_phone : Kit.Spec(w, Act, Battle.Ev, Cue) -> Kit.Spec(w, Act, Battle.Ev, Cue)
	on_phone = |base| { ..base, picture: Banners.phone_picture, stream: Banners.phone_ground }

	## `picture` for a phone: it looks the same at arm's length for less work of the GPU.
	phone_picture : Stage.Config
	phone_picture = {
		..Stage.light_above,
		clear: Banners.picture.clear,
		haze: Banners.picture.haze,
		shadows: Ground({ count: 1, size: 1536, far: 400, low: -4, high: 30 }),
	}

	view : Banners.W, Actions(Act), Kit.Eye -> Banners.W
	view = |{ battle, rest }, acts, eye| {
		{ rules, nations, shapes, maps, plans, sides, view: v, trees, levels } = rest
		(v1, said) = View.step(v, battle, Field, acts, eye)
		told = if (said.is_empty()) battle else { ..battle, talk: { ..battle.talk, orders: said.fold(battle.talk.orders, |all, order| all.append({ side: v1.side, order })) } }
		{ battle: told, rest: { rules, nations, shapes, maps, plans, sides, view: v1, trees, levels } }
	}

	show : Banners.W, Show -> Show
	show = |w, s| Banners.scene(s, w.battle, w.rest, |lit| lit)

	## The land and the armies, what `more` draws, and the marks of the player.
	scene : Show, World.State, Banners.Rest, (Show -> Show) -> Show
	scene = |s, battle, { view: v, trees, .. }, more| {
		now_ns = battle.base.tick.to_u64() * Battle.step_ns + (s.alpha() * Battle.step_ns.to_f32()).to_u64_wrap()
		lit = s.eye(Deep(v.over.camera()))
			.light(Sun({ toward: { x: -0.45, y: 0.8, z: -0.4 }, colour: { x: 1.9, y: 1.78, z: 1.5 }, casts: True }))
			.light(Ambient({ up: { x: 0.36, y: 0.43, z: 0.56 }, down: { x: 0.2, y: 0.17, z: 0.12 } }))
			.terrain()
			.water(Banners.waters, now_ns)
			.models_with(trees, |models, all, _| all.fold(models, Village.tree))
			.troops(battle.army.men)
			.fallen(battle.army.fallen)
			.speakers(v, View.voice)
			.hud(v, View.paint)
		drawn(more(lit), v)
	}

	## The state of the kit, and for each nation the food that a peasant costs and the hash of its
	## numbers.
	status : Kit(Banners.W, Act, Battle.Ev, Cue) -> Str
	status = |k| {
		w = Kit.world(k)
		Banners.status_of(k, w.battle.base.tick, w.rest.sides)
	}

	status_of : Kit(w, Act, Battle.Ev, Cue), U32, List(Stats) -> Str
	status_of = |k, tick, stats| {
		state =
			match k.status {
				Loading(_) => "loading"
				Ready => "ready"
				Failed(why) => "failed: ${why}"
			}
		sides = stats.fold("", |text, side| "${text} peasant=${peasant_food(side).to_str()} hash=${side.hash().to_str()}")
		"${state} steps=${tick.to_str()}${sides} fault=${k.fault}"
	}

	## The selected squads in words.
	chosen : Banners.W -> Str
	chosen = |w| w.rest.view.told_of(w.battle)

	## How the battle ended for the player, or an empty text.
	result : Banners.W -> Str
	result = |w| match World.winner(w.battle) {
		Goes => ""
		Nobody => "Both armies have run"
		Won(side) => if (side == w.rest.view.side) "The field is yours" else "Your army has run"
	}
}

peasant_food : Stats -> U32
peasant_food = |side| side.number(Ref.of("peasant")).map_ok(|n| side.row(n).map_ok(|r| r.cost.food) ?? 0) ?? 0

# The numbers of both sides, made again from new tables, also for the men who fight now.
counted : Banners.W, Table.Built(Nation.Row) -> Try(Banners.W, Str)
counted = |w, nations| {
	var $sides = List.with_capacity(w.rest.sides.len())
	for side in w.rest.sides {
		$sides = $sides.append(side.again(w.rest.rules, nations)?)
	}
	Ok({ battle: { ..w.battle, base: { ..w.battle.base, arms: World.arms_of_all($sides) } }, rest: { ..w.rest, sides: $sides } })
}

start : World.Setup -> Banners.W
start = |setup| {
	battle: World.start(setup, Tables.sides, Tables.shapes),
	rest: Banners.resting(View.new(0, { at: { x: 256, z: 216 }, far: 100, sites: [] })),
}

game : Game.Spec(Banners.W, Actions(Act), Battle.Ev, Cue, RoccoFrame.Lent)
game = {
	step_ns: Battle.step_ns,
	max_steps: 4,
	events: 4,
	cues: { room: Battle.cue_room, window: 0 },
	stores: Battle.stores,
	phases: Battle.phases,
	huds: [Game.hud("seconds", |w| (w.battle.base.tick // 20).to_u64()), Game.hud("ended", |w| if (World.winner(w.battle) == Goes) 0 else 1)],
	merge: Actions.merge,
}

# The marks, the small map and the smoke.
drawn : Show, View -> Show
drawn = |s, v| {
	gpu = v.gpu
	parts = s.parts()
	marked = Marks.draw(parts.stage, gpu.marks, v.marks)
	written = if (v.map_new) Canvas.write(marked, gpu.map, { x: 0, y: 0, width: 128, height: 128 }, v.map) else marked
	smoked = Powder.draw(written, gpu.powder)
	Show.make({ ..parts, stage: Canvas.draw(smoked, gpu.map, View.map_rect) })
}

land_of : Areas.Layer -> Kit.CellStream(w, Kit(w, Act, Battle.Ev, Cue))
land_of = |layer| Kit.made_land({ width: Land.side, depth: Land.side, height: Land.height, material: Meadow.material, materials: Meadow.paints, ground: Kit.painted_ground(layer), water: Kit.water })
# ---- Tests

# The water of the picture ends at most 0.1 m from the outline of the pond that the steps know.
expect
	List.repeat({}, 200).map_with_index(|_, i| i.to_f32() * 0.0314159).all(
		|turn| {
			level = Water.level_at(Banners.waters, Land.pond.x, Land.pond.z) ?? 0
			at = |r| Terrain.height_drawn(Land.height, 32, Land.pond.x + r * Math.cos(turn), Land.pond.z + r * Math.sin(turn)) - level
			at(Land.pond.r - 0.1) < 0 and at(Land.pond.r + 0.1) > 0 and at(0) < -1.5
		},
	)
