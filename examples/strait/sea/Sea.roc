import areas.Areas
import areas.Heights
import assets.Look
import coast.Coast
import draw.Models
import game.Overhead
import input.Actions
import input.Binding
import input.Bindings
import input.Gesture
import math.Random
import navmesh.Ground
import navmesh.Ways
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.Show
import stage.Stage
import terrain.Terrain
import terrain.Water

# The strait of coast/Coast.roc in 3D: the ground of `terrain` from the outlines of the lands, the sea of
# `Water`, and the units of `Coast.step`. The heights and `navmesh` come from the same outlines, so a ship
# has water below it where it can go.
Sea :: [].{
	Act := [Pan].{
		index : Act -> U64
		index = |_| 0
	}

	keys : Bindings(Act)
	keys = Bindings.new([("pan", Pan)], [{ name: "sea", modal: False, bindings: [Binding.cross(Pan, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) })] }])

	W : { ground : Ground, ways : Ways, units : List(Coast.Unit), from : List(Turn), step : U64, over : Overhead, gesture : Gesture }

	# Where a unit was before the last step, and the way that it looks.
	Turn : { x : F32, z : F32, fx : F32, fz : F32 }

	## The place that the camera looks at, and its distance.
	usual : { x : F32, z : F32, far : F32 }
	usual = { x: 195, z: 110, far: 120 }

	## The sea is 8 m deep. A land has its shore at the level of the water, and goes up to 3.5 m inside.
	land : Areas.Built(Coast.Kind)
	land = Areas.new({ side: Coast.side, below: Coast.Kind.Sea })
		.add(Coast.lands.map(|points| Areas.outline(Coast.Kind.Land, points).round(6).level({ at: 0, bank: 27 }).raise({ height: 3.5, bank: 16 })))
		.build()

	## The one place with the height of the water, for the picture and for what floats.
	waters : List(Water.Body)
	waters = [{ level: 0, area: Water.everywhere, look: Water.sea }]

	## The land is a little rough, more so far from the shore.
	height : F32, F32 -> F32
	height = |x, z| {
		h = shapes.at(|_, _| -8, x, z)
		if (h > 0) h + ((x * 0.21).sin() + (z * 0.17 + x * 0.05).cos()) * 0.5 * h / 3.5 else h
	}

	material : F32, F32 -> U8
	material = |x, z| {
		h = Sea.height(x, z)
		if (h < 0.7) 0 else if (h < 1.2) 1 else 2
	}

	game : Game.Spec(Sea.W, Actions(Act), {}, [Nothing], RoccoFrame.Lent)
	game = {
		step_ns: 100000000,
		max_steps: 2,
		events: 1,
		cues: { room: 1, window: 0 },
		stores: [],
		phases: [Game.run("units", |g, _| g.edit(stepped))],
		huds: [Game.hud("seconds", |w| w.step // 10)],
		merge: Actions.merge,
	}

	spec : Kit.Spec(Sea.W, Act, {}, [Nothing])
	spec = {
		canvas: "sea",
		picture: { ..Stage.above, clear: { r: 0.62, g: 0.74, b: 0.86, a: 1 }, haze: Stage.haze_over({ near: 200, far: 480, colour: 0xFFDB_BD9E }) },
		keys: Sea.keys,
		game: Sea.game,
		start: |_| Sea.start(Sea.usual),
		view: Sea.view,
		show: Sea.show,
		models: Kit.draw_models,
		stream: Kit.made_land({
			width: Coast.side,
			depth: Coast.side,
			height: Sea.height,
			material: Sea.material,
			materials: [{ colour: 0xFF7F_A8BC, rough: 0.9 }, { colour: 0xFF5C_8C80, rough: 0.95 }, { colour: 0xFF46_7450, rough: 0.95 }],
			water: Kit.water,
		}),
	}

	start : { x : F32, z : F32, far : F32 } -> Sea.W
	start = |{ x, z, far }| {
		ground = Coast.ground_of(Coast.mesh)
		row = |class, count, at, gap, goal| List.repeat(0.U64, count).map_with_index(|_, i| Coast.unit(ground, class, { x: at.x + (i % 6).to_f32() * gap, z: at.z + (i // 6).to_f32() * gap }, goal))
		units = row(Coast.ship, 4, { x: 165, z: 30 }, 18, { x: 170, z: 285 })
			.concat(row(Coast.hover, 6, { x: 126, z: 100 }, 4, { x: 200, z: 100 }))
			.concat(row(Coast.man, 24, { x: 145, z: 140 }, 2, { x: 165, z: 160 }))
		{
			ground,
			ways: Ways.new({ slots: 16 }),
			units,
			from: units.map(|u| { x: u.at.x, z: u.at.z, fx: 0, fz: 1 }),
			step: 0,
			over: Overhead.new({ ..Overhead.config, near: 15, far: 260, pitch: 0.6, width: Coast.side, depth: Coast.side }, { x, z }, far),
			gesture: Gesture.new(Gesture.tuning),
		}
	}

	view : Sea.W, Actions(Act), Kit.Eye -> Sea.W
	view = |w, acts, eye| {
		{ gesture, event } = Gesture.step(w.gesture, eye.frame.controls, eye.frame.gap_ns)
		input = { ..Overhead.still(RoccoFrame.size(eye.frame), (eye.frame.gap_ns.to_f32() / 1000000000).min(0.1)), scroll: acts.axis2(Pan) }
		{ ..w, gesture, over: w.over.step(Overhead.follow(input, event), Sea.height) }
	}

	show : Sea.W, Show -> Show
	show = |w, s| {
		alpha = s.alpha()
		s.eye(Deep(w.over.camera()))
			.light(Sun({ toward: { x: -0.45, y: 0.55, z: 0.5 }, colour: { x: 1.95, y: 1.8, z: 1.5 }, casts: True }))
			.light(Ambient({ up: { x: 0.36, y: 0.43, z: 0.56 }, down: { x: 0.2, y: 0.18, z: 0.13 } }))
			.terrain()
			.water(Sea.waters, w.step * Sea.game.step_ns + (alpha * Sea.game.step_ns.to_f32()).to_u64_wrap())
			.models_with({ w, alpha }, |models, c, _| fleet(models, c.w, c.alpha, 0))
	}

	report : Sea.W -> Str
	report = |w| {
		there = |class| w.units.count_if(|u| u.class == class and u.state == There)
		"${there(Coast.ship).to_str()} ships there, step ${w.step.to_str()}"
	}
}

shapes : Heights
shapes = Sea.land.heights()

stepped : Sea.W -> Sea.W
stepped = |w| {
	(ways, units) = Coast.step(w.ways, w.ground, w.units)
	from = w.units.map_with_index(
		|u, i| {
			old = w.from.get(i) ?? { x: u.at.x, z: u.at.z, fx: 0, fz: 1 }
			(dx, dz) = (u.at.x - old.x, u.at.z - old.z)
			far = (dx * dx + dz * dz).sqrt()
			if (far > 0.02) turned({ x: u.at.x, z: u.at.z, fx: old.fx + dx / far * 0.15, fz: old.fz + dz / far * 0.15 }) else { ..old, x: u.at.x, z: u.at.z }
		},
	)
	{ ..w, ways, units, from, step: w.step + 1 }
}

turned : Sea.Turn -> Sea.Turn
turned = |t| {
	far = (t.fx * t.fx + t.fz * t.fz).sqrt().max(0.001)
	{ ..t, fx: t.fx / far, fz: t.fz / far }
}

# What floats stands at the level of the water, and the rest on the ground.
fleet : Models, Sea.W, F32, U64 -> Models
fleet = |models, w, alpha, i|
	match (w.units.get(i), w.from.get(i)) {
		(Ok(unit), Ok(was)) => {
			(x, z) = (was.x + (unit.at.x - was.x) * alpha, was.z + (unit.at.z - was.z) * alpha)
			ground = Sea.height(x, z)
			level = Water.level_at(Sea.waters, x, z) ?? ground
			# Half of the angle around y from +z to the way that it looks.
			qw = ((1 + was.fz) / 2).max(0).sqrt()
			at = |side, up, ahead| {
				turn = if (qw < 0.001) { qy: 1, qw: 0 } else { qy: was.fx / (2 * qw), qw }
				{ x: x + was.fz * side + was.fx * ahead, y: up, z: z - was.fx * side + was.fz * ahead, qx: 0, qy: turn.qy, qz: 0, qw: turn.qw }
			}
			drawn = if unit.class == Coast.ship {
				models
					.one(Look.box(1.8, 1, 6, 0xFF2C_4668), at(0, level + 0.5, 0))
					.one(Look.box(1.4, 0.7, 1.5, 0xFFB8_C8D0), at(0, level + 1.9, 0 - 3.5))
					.one(Look.box(0.12, 4, 0.12, 0xFF30_4860), at(0, level + 5, 1))
					.one(Look.box(2.4, 2.2, 0.08, 0xFFD8_E4E8), at(0, level + 6, 1.2))
			} else if unit.class == Coast.hover {
				models.one(Look.box(1.1, 0.45, 1.6, 0xFF2B_74D9), at(0, level.max(ground) + 0.45, 0))
			} else {
				models.one(Look.capsule(0.35, 1.1, 0xFF30_3078), at(0, ground + 0.9, 0))
			}
			fleet(drawn, w, alpha, i + 1)
		}
		_ => models
	}

# ---- Tests

# The shore of the picture is at most 0.1 m from the outline that the ships know: past that the drawn
# ground is on the right side of the water. A ship keeps 8 m from the land, and has 1.9 m
# of water below it, also between two lands.
expect {
	var $near = 0.U64
	var $wrong = 0.U64
	for i in 0.U32..<60000 {
		at = |salt| Random.at({ seed: 4, key: i, salt }).unit() * Coast.side
		(x, z) = (at(1), at(2))
		match Sea.land.edge({ x, z }, 1.5) {
			Edge({ distance, .. }) if distance.abs() > 0.1 => {
				$near = $near + 1
				$wrong = $wrong + if ((Terrain.height_drawn(Sea.height, 32, x, z) > 0) == (distance < 0)) 0 else 1
			}
			Edge(_) => {}
			NoEdge => {
				is_deep = Sea.height(x, z) < -1.9
				$wrong = $wrong + if (Sea.land.at({ x, z }) == Land or is_deep or Sea.land.edge({ x, z }, 8) != NoEdge) 0 else 1
			}
		}
	}
	$near > 1000 and $wrong == 0
}

expect Sea.height(20, 100) > 2.4 and Sea.height(200, 20) < -7.9
