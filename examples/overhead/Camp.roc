import assets.Look
import core.Controls
import draw.Canvas
import draw.Marks
import draw.Models
import draw.Pen
import draw.Streams
import game.Overhead
import input.Actions
import input.Binding
import input.Bindings
import input.Gesture
import math.Math
import rb.Game
import rb.Store
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoObjects
import rocco.Show
import stage.Stage
import text.Book

## A camp of 2,000 soldiers on hills, to show the tools of a game seen from above: the camera
## (`Overhead`), the gestures of the mouse and the fingers (`Gesture`), a box and a double tap to
## select, rings and the ground of a new building (`Marks`), and a minimap (`Canvas`).
Camp :: [].{

	## The keys. `Order` sends the selected soldiers to the point under the pointer.
	Act := [Pan, TurnLeft, TurnRight, Order, Build, Clear].{
		index : Act -> U64
		index = |a|
			match a {
				Pan => 0
				TurnLeft => 8
				TurnRight => 9
				Order => 10
				Build => 11
				Clear => 12
			}
	}

	keys : Bindings(Camp.Act)
	keys = Bindings.new(
		[("pan", Pan), ("turn-left", TurnLeft), ("turn-right", TurnRight), ("order", Order), ("build", Build), ("clear", Clear)],
		[
			{
				name: "camp",
				modal: False,
				bindings: [
					Binding.cross(Pan, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
					Binding.cross(Pan, { up: Key(ArrowUp), left: Key(ArrowLeft), down: Key(ArrowDown), right: Key(ArrowRight) }),
					Binding.on(TurnLeft, Key(KeyQ)),
					Binding.on(TurnRight, Key(KeyE)),
					Binding.on(Order, Button(Secondary)),
					Binding.on(Build, Key(KeyB)),
					Binding.on(Build, Virtual(0)),
					Binding.on(Clear, Key(Escape)),
				],
			},
		],
	)

	## The side of the map in metres.
	size : F32
	size = 256

	## The height of the land: flat plains with hills between them.
	height : F32, F32 -> F32
	height = |x, z| (Math.sin(x * 0.061) * Math.sin(z * 0.047) - 0.25).max(0) * 9

	# A soldier stands, or walks to `to`.
	Soldier := { x : F32, z : F32, to_x : F32, to_z : F32, musket : Bool }.{
		pose3 : Soldier -> Store.Pose3
		pose3 = |s| { x: s.x, y: Camp.height(s.x, s.z) + 0.8, z: s.z, qx: 0, qy: 0, qz: 0, qw: 1 }

		alive : Soldier -> Bool
		alive = |_| True

		look : Soldier -> Look
		look = |s| if (s.musket) Look.capsule(0.32, 0.48, 0xFF30_40C8) else Look.box(0.3, 0.8, 0.3, 0xFFC8_7830)

		step : Soldier, Game.Ctx(Actions(Camp.Act)) -> Soldier
		step = |s, c| {
			(x, z) = (s.to_x - s.x, s.to_z - s.z)
			left = (x * x + z * z).sqrt()
			way = 8 * c.dt
			if left <= way {
				{ ..s, x: s.to_x, z: s.to_z }
			} else {
				{ ..s, x: s.x + x / left * way, z: s.z + z / left * way }
			}
		}
	}

	## The objects of the GPU that a task makes: the mesh of the land, the marks and the minimap.
	Gpu : {
		streams : Streams.Handles,
		marks : Marks.Handles,
		map : Canvas.Handles,
		land : { groups : { positions : U64, normals : U64 }, indices : U64, count : U32 },
	}

	## What the player of this machine sees and does. No phase reads it, but for `order`.
	W : {
		soldiers : Store(Soldier),
		# The command of the player that the next step takes.
		order : [None, Go({ x : F32, z : F32 })],
		houses : List({ x : F32, z : F32 }),
		over : Overhead,
		gesture : Gesture,
		selected : List(Store.Id),
		box : [None, Box({ from : { x : F32, y : F32 }, to : { x : F32, y : F32 } })],
		building : Bool,
		ghost : { x : F32, z : F32 },
		marks : Marks,
		# The pixels of the land, and of the minimap with its dots.
		land : List(U8),
		map : List(U8),
		map_age : F32,
		map_new : Bool,
		map_drag : Bool,
		screen : Overhead.Size,
		gpu : Gpu,
	}

	soldiers : Game.Lens(Camp.W, Store(Soldier), b, c)
	soldiers = |w, b, f| {
		(a, c) = f(w.soldiers, b)
		({ ..w, soldiers: a }, c)
	}

	count : U64
	count = 2000

	## Quads of the mesh of the land on each side.
	land_side : U64
	land_side = 128

	## The layout of the vertex buffers of the land: 3 floats for each vertex.
	vertices : { offset : U64, stride : U32, at : U32 }
	vertices = { offset: 0, stride: 12, at: 0 }

	vertices_normals : { offset : U64, stride : U32, at : U32 }
	vertices_normals = { offset: 0, stride: 12, at: 0 }

	## The positions, the normals and the 16-bit indices of the mesh of the land.
	land_mesh : {} -> { positions : List(U8), normals : List(U8), indices : List(U8), count : U32 }
	land_mesh = |{}| {
		n = Camp.land_side + 1
		cell = Camp.size / Camp.land_side.to_f32()
		var $positions = List.with_capacity(12 * n * n)
		var $normals = List.with_capacity(12 * n * n)
		var $indices = List.with_capacity(12 * Camp.land_side * Camp.land_side)
		var $i = 0.U64
		while $i < n * n {
			x = ($i % n).to_f32() * cell
			z = ($i // n).to_f32() * cell
			up = Marks.slope(Camp.height, x, z, cell / 2)
			$positions = triple($positions, x, Camp.height(x, z), z)
			$normals = triple($normals, up.x, up.y, up.z)
			if $i % n < Camp.land_side and $i // n < Camp.land_side {
				# Counterclockwise from above.
				$indices = [$i, $i + n, $i + 1, $i + 1, $i + n, $i + n + 1].fold($indices, |l, v| l.append(v.to_u8_wrap()).append((v // 256).to_u8_wrap()))
			}
			$i = $i + 1
		}
		{ positions: $positions, normals: $normals, indices: $indices, count: (6 * Camp.land_side * Camp.land_side).to_u32_wrap() }
	}

	overhead : Overhead.Config
	overhead = { ..Overhead.config, width: Camp.size, depth: Camp.size }

	## Where the minimap is on the screen, in CSS pixels.
	map_rect : { x : F32, y : F32, width : F32, height : F32 }
	map_rect = { x: 12, y: 12, width: 192, height: 192 }

	start : {} -> Camp.W
	start = |{}| {
		soldiers: spawned(Store.with_capacity3(Camp.count), 0),
		order: None,
		houses: List.with_capacity(64),
		over: Overhead.new(Camp.overhead, { x: 128, z: 128 }, 45),
		gesture: Gesture.new(Gesture.tuning),
		selected: List.with_capacity(Camp.count),
		box: None,
		building: False,
		ghost: { x: 128, z: 140 },
		marks: Marks.new(Camp.count + 8),
		land: land_pixels(0, List.with_capacity(4 * map_side * map_side)),
		map: List.repeat(0, 4 * map_side * map_side),
		map_age: 1,
		map_new: False,
		map_drag: False,
		screen: { width: 1, height: 1, scale: 1 },
		gpu: { streams: Streams.no_handles, marks: Marks.no_handles, map: Canvas.no_handles, land: { groups: { positions: 0, normals: 0 }, indices: 0, count: 0 } },
	}

	game : Game.Spec(Camp.W, Actions(Camp.Act), {}, [Nothing], RoccoFrame.Lent)
	game = {
		step_ns: 16666667,
		max_steps: 4,
		events: 1,
		cues: { room: 1, window: 0 },
		stores: [Game.store3("soldiers", Camp.soldiers)],
		phases: [Game.run("orders", orders), Game.each("march", Camp.soldiers, Soldier.step)],
		huds: [Game.hud("selected", |w| w.selected.len()), Game.hud("houses", |w| w.houses.len()), Game.hud("building", |w| if (w.building) 1 else 0)],
		merge: Actions.merge,
	}

	spec : Kit.Spec(Camp.W, Camp.Act, {}, [Nothing])
	spec = {
		canvas: "camp",
		picture: { ..Stage.light_solid, shadows: NoShadows, clear: { r: 0.62, g: 0.76, b: 0.88, a: 1 } },
		keys: Camp.keys,
		game: Camp.game,
		start: Camp.start,
		show: Camp.show,
		view: Camp.view,
		models: Kit.draw_models,
		objects: Kit.objects({ of: |w| w.gpu, put: |w, gpu| { ..w, gpu }, make!: objects! }),
	}

	## One line for the page: what is selected and built, and where the camera looks.
	report : Camp.W -> Str
	report = |w| {
		at = w.over.focus()
		"selected ${w.selected.len().to_str()}, houses ${w.houses.len().to_str()}, at ${(at.x.floor_to_u64_try() ?? 0).to_str()} ${(at.z.floor_to_u64_try() ?? 0).to_str()} from ${(w.over.distance().floor_to_u64_try() ?? 0).to_str()}${if (w.building) ", building" else ""}"
	}

	## The view of one frame, for `Kit`.
	view : Camp.W, Actions(Camp.Act), Kit.Eye -> Camp.W
	view = |w, acts, eye| {
		i = eye.frame
		see(w, acts, i.controls, RoccoFrame.size(i), i.gap_ns, eye.alpha)
	}

	show : Camp.W, Show -> Show
	show = |w, s| {
		lit = s.eye(Deep(w.over.camera()))
			.light(Sun({ toward: { x: 0.4, y: 0.8, z: -0.35 }, colour: { x: 1.9, y: 1.8, z: 1.6 }, casts: False }))
			.light(Ambient({ up: { x: 0.35, y: 0.42, z: 0.55 }, down: { x: 0.16, y: 0.14, z: 0.1 } }))
			.models(w.soldiers)
			.models_with(w, built)
			.hud(w, selection_box)
		on_gpu(lit, w)
	}
}

# The buildings, and the one that is about to be placed.
built : Models, Camp.W, F32 -> Models
built = |models, w, _| {
	houses = w.houses.fold(models, |m, at| house(m, at, 0xFF70_90B0))
	if (w.building) house(houses, w.ghost, if (steep(w.ghost)) 0xFF40_40E0 else 0xFF60_E060) else houses
}

# The box of a selection that is under way.
selection_box : Pen, Camp.W -> Pen
selection_box = |pen, w|
	match w.box {
		None => pen
		Box({ from, to }) => {
			k = 1 / w.screen.scale
			(x, y) = ((from.x + to.x) / 2 * k, (from.y + to.y) / 2 * k)
			(wide, high) = ((from.x - to.x).abs() * k, (from.y - to.y).abs() * k)
			pen
				|> bar(x, y, wide, high, 0x3060_FF60)
				|> bar(x, y - high / 2, wide, 1.5, 0xFF60_FF60)
				|> bar(x, y + high / 2, wide, 1.5, 0xFF60_FF60)
				|> bar(x - wide / 2, y, 1.5, high, 0xFF60_FF60)
				|> bar(x + wide / 2, y, 1.5, high, 0xFF60_FF60)
		}
	}

# The pipelines of the mesh, the marks and the minimap, and the buffers of the land.
objects! : RoccoObjects(s) => Try(Camp.Gpu, Str)
objects! = |gpu| {
	streams = gpu.streams!()?
	marks = gpu.marks!()?
	map = gpu.canvas!({ width: 128, height: 128 })?
	mesh = Camp.land_mesh({})
	positions = gpu.upload!([Storage], mesh.positions)?
	normals = gpu.upload!([Storage], mesh.normals)?
	indices = gpu.upload!([Index], mesh.indices)?
	made = gpu.make!(|config| Streams.mesh_groups(config, { positions: positions.id, normals: normals.id }))?
	groups = { positions: made.groups.get(0) ?? 0, normals: made.groups.get(1) ?? 0 }
	Ok({ streams, marks, map, land: { groups, indices: indices.id, count: mesh.count } })
}

# The land, the marks and the minimap.
on_gpu : Show, Camp.W -> Show
on_gpu = |s, w| {
	gpu = w.gpu
	parts = s.parts()
	meshed = Streams.mesh(
		parts.stage,
		gpu.streams,
		parts.art.models(),
		{
			groups: gpu.land.groups,
			positions: Camp.vertices,
			normals: Camp.vertices_normals,
			indices: { buffer: gpu.land.indices, format: Index16, count: gpu.land.count },
			colour: 0xFF3C_8C55,
			casts: False,
		},
	)
	marked_on = Marks.draw(meshed, gpu.marks, w.marks)
	written = if (w.map_new) Canvas.write(marked_on, gpu.map, { x: 0, y: 0, width: 128, height: 128 }, w.map) else marked_on
	Show.make({ ..parts, stage: Canvas.draw(written, gpu.map, Camp.map_rect) })
}

# The camera, the gestures, the selection, the marks and the minimap of one frame.
see : Camp.W, Actions(Camp.Act), Controls, Overhead.Size, U64, F32 -> Camp.W
see = |w0, acts, controls, screen, gap_ns, alpha| {
	dt = (gap_ns.to_f32() / 1000000000).min(0.1)
	{ gesture, event } = Gesture.step(w0.gesture, controls, gap_ns)
	at = controls.pointer()
	on_map = w0.map_drag or (controls.button_pressed(Primary) and map_point(at, screen) != Out)
	map_drag = on_map and controls.button_down(Primary)
	pointer = Gesture.pointer(controls)
	edge = match pointer {
		At(p) if !gesture.boxing() and !on_map and map_point(p, screen) == Out => At(p)
		_ => Out
	}
	turn = (if (acts.down(TurnRight)) 1.5 else 0) - (if (acts.down(TurnLeft)) 1.5 else 0)
	input = { ..Overhead.still(screen, dt), scroll: acts.axis2(Pan), turn: turn * dt, pointer: edge }
	followed = if (on_map) input else Overhead.follow(input, event)
	moved = w0.over.step(followed, Camp.height)
	over = match map_point(at, screen) {
		At(p) if on_map => moved.look_at(p)
		_ => moved
	}
	building = if (acts.pressed(Clear)) False else if (acts.pressed(Build)) !w0.building else w0.building
	ghost = match pointer {
		At(p) => ground_point(over, p, screen, w0.ghost)
		Out => w0.ghost
	}
	w1 = { ..w0, gesture, over, building, ghost, map_drag, screen }
	w2 = if (on_map) { ..w1, box: None } else acted(w1, event, alpha)
	w3 = if (acts.pressed(Clear)) cleared(w2) else w2
	w4 = match pointer {
		At(p) if acts.pressed(Order) => ordered(w3, p)
		_ => w3
	}
	minimap(marked(w4), dt)
}

bar : Pen, F32, F32, F32, F32, U32 -> Pen
bar = |pen, x, y, w, h, tint| pen.sprite({ image: Book.white, w, h, tint }, { x, y, angle: 0 })

spawned : Store(Camp.Soldier), U64 -> Store(Camp.Soldier)
spawned = |store, i|
	if i == Camp.count {
		store
	} else {
		# Four blocks of 500, 25 by 20, around the middle.
		block = i // 500
		n = i % 500
		x = 128 + (if (block % 2 == 0) -26 else 8) + (n % 25).to_f32() * 0.8
		z = 128 + (if (block < 2) -20 else 6) + (n // 25).to_f32() * 0.8
		spawned(store.spawn3({ x, z, to_x: x, to_z: z, musket: block % 2 == 1 }).0, i + 1)
	}

# The soldiers that are selected walk to the point, in a block around it.
orders : Game.World(Camp.W, {}, [Nothing]), Game.Ctx(Actions(Camp.Act)) -> Game.World(Camp.W, {}, [Nothing])
orders = |g, _|
	g.edit(
		|w| {
			{ order, selected, soldiers, over, gesture, houses, box, building, ghost, marks, land, map, map_age, map_new, map_drag, screen, gpu } = w
			sent = match order {
				None => soldiers
				Go(at) => march(soldiers, selected, at, 0)
			}
			{ order: None, selected, soldiers: sent, over, gesture, houses, box, building, ghost, marks, land, map, map_age, map_new, map_drag, screen, gpu }
		},
	)

march : Store(Camp.Soldier), List(Store.Id), { x : F32, z : F32 }, U64 -> Store(Camp.Soldier)
march = |soldiers, selected, at, i|
	match selected.get(i) {
		Err(_) => soldiers
		Ok(id) => {
			columns = (selected.len().to_f32().sqrt().floor_to_u64_try() ?? 0) + 1
			x = at.x + (i % columns).to_f32() * 0.9 - columns.to_f32() * 0.45
			z = at.z + (i // columns).to_f32() * 0.9 - columns.to_f32() * 0.45
			march(soldiers.update(id, |s| { ..s, to_x: x, to_z: z }), selected, at, i + 1)
		}
	}

# The point of the land under a pixel, or `fallback` where the pixel shows the sky.
ground_point : Overhead, { x : F32, y : F32 }, Overhead.Size, { x : F32, z : F32 } -> { x : F32, z : F32 }
ground_point = |over, pixel, screen, fallback|
	match over.ground(pixel, screen, Camp.height) {
		Ground(p) => { x: p.x, z: p.z }
		Sky => fallback
	}

ordered : Camp.W, { x : F32, y : F32 } -> Camp.W
ordered = |w, pixel|
	match w.over.ground(pixel, w.screen, Camp.height) {
		Ground(p) => { ..w, order: Go({ x: p.x, z: p.z }) }
		Sky => w
	}

cleared : Camp.W -> Camp.W
cleared = |w| {
	{ order, selected, soldiers, over, gesture, houses, box, building, ghost, marks, land, map, map_age, map_new, map_drag, screen, gpu } = w
	{ order, selected: selected.clear(), soldiers, over, gesture, houses, box, building, ghost, marks, land, map, map_age, map_new, map_drag, screen, gpu }
}

# What a gesture does with the selection and the new building.
acted : Camp.W, Gesture.Event, F32 -> Camp.W
acted = |w, event, alpha|
	match event {
		Box({ from, to, done }) =>
			if done {
				picked = w.over.pick({ from, to, size: w.screen, alpha, lift: 0 }, w.soldiers, w.selected.clear())
				{ ..w, selected: picked, box: None }
			} else {
				{ ..w, box: Box({ from, to }) }
			}
		Tap({ at, by }) => {
			w1 = { ..w, box: None }
			if w1.building {
				place(w1, ground_point(w1.over, at, w1.screen, w1.ghost))
			} else {
				match w1.over.pick_at({ at, radius: 20 * w1.screen.scale, size: w1.screen, alpha, lift: 0 }, w1.soldiers) {
					Hit(id) => { ..w1, selected: w1.selected.clear().append(id) }
					# A finger has no second button: a tap on the ground is the order.
					Miss => if (by == Finger and !w1.selected.is_empty()) ordered(w1, at) else cleared(w1)
				}
			}
		}
		DoubleTap({ at, .. }) => {
			match w.over.pick_at({ at, radius: 20 * w.screen.scale, size: w.screen, alpha, lift: 0 }, w.soldiers) {
				Hit(id) => same_kind(w, id, alpha)
				Miss => w
			}
		}
		_ => { ..w, box: None }
	}

# All soldiers in the picture of the kind of `id`.
same_kind : Camp.W, Store.Id, F32 -> Camp.W
same_kind = |w, id, alpha| {
	musket = w.soldiers.get(id).map_ok(|s| s.musket) ?? False
	all = { x: w.screen.width.to_f32(), y: w.screen.height.to_f32() }
	seen = w.over.pick({ from: { x: 0, y: 0 }, to: all, size: w.screen, alpha, lift: 0 }, w.soldiers, w.selected.clear())
	soldiers = w.soldiers
	{ ..w, selected: seen.keep_if(|other| soldiers.get(other).map_ok(|s| s.musket) == Ok(musket)) }
}

# Whether the ground under a building at `at` is too uneven for it.
steep : { x : F32, z : F32 } -> Bool
steep = |{ x, z }| {
	a = Camp.height(x - 3, z - 2.5)
	b = Camp.height(x + 3, z - 2.5)
	c = Camp.height(x - 3, z + 2.5)
	d = Camp.height(x + 3, z + 2.5)
	a.max(b).max(c).max(d) - a.min(b).min(c).min(d) > 0.6
}

place : Camp.W, { x : F32, z : F32 } -> Camp.W
place = |w, at| if (steep(at)) w else { ..w, houses: w.houses.append(at), ghost: at, building: False }

house : Models, { x : F32, z : F32 }, U32 -> Models
house = |models, { x, z }, colour| {
	y = Camp.height(x, z)
	level = |h| { x, y: y + h, z, qx: 0, qy: 0, qz: 0, qw: 1 }
	models.one(Look.box(2.6, 1.4, 2.1, colour), level(1.4)).one(Look.box(3, 0.3, 2.5, 0xFF30_3870), level(3.1))
}

# The rings under the selected soldiers, and the ground of the new building.
marked : Camp.W -> Camp.W
marked = |w| {
	{ order, selected, soldiers, over, gesture, houses, box, building, ghost, marks, land, map, map_age, map_new, map_drag, screen, gpu } = w
	rung = rings(marks.clear(), selected, soldiers, 0)
	drawn = if (building) rung.draped(Camp.height, ghost, 0, { x: 3.4, z: 2.9 }, Frame, if (steep(ghost)) 0xC020_20E0 else 0xC060_E060) else rung
	{ order, selected, soldiers, over, gesture, houses, box, building, ghost, marks: drawn, land, map, map_age, map_new, map_drag, screen, gpu }
}

rings : Marks, List(Store.Id), Store(Camp.Soldier), U64 -> Marks
rings = |marks, selected, soldiers, i|
	match selected.get(i) {
		Err(_) => marks
		Ok(id) =>
			match soldiers.get(id) {
				Ok(s) => {
					at = { x: s.x, y: Camp.height(s.x, s.z), z: s.z }
					rings(marks.ring(at, Marks.slope(Camp.height, s.x, s.z, 0.5), 0.55, 0xFF60_FF60), selected, soldiers, i + 1)
				}
				Err(_) => rings(marks, selected, soldiers, i + 1)
			}
	}

map_side : U64
map_side = 128

# The metres of one pixel of the minimap.
map_cell : F32
map_cell = Camp.size / 128

# The pixels of the land, north (+z) at the top, as the camera sees it at the start.
land_pixels : U64, List(U8) -> List(U8)
land_pixels = |i, out|
	if i == map_side * map_side {
		out
	} else {
		x = Camp.size - (i % map_side).to_f32() * map_cell
		z = Camp.size - (i // map_side).to_f32() * map_cell
		shade = (Camp.height(x, z) * 12).floor_to_u32_try() ?? 0
		green = (110 + shade).min(220).to_u8_wrap()
		land_pixels(i + 1, out.append(60 + (shade // 2).to_u8_wrap()).append(green).append(50).append(255))
	}

# The point of the map under a pixel of the surface, if the pixel is on the minimap.
map_point : { x : F32, y : F32 }, Overhead.Size -> [At({ x : F32, z : F32 }), Out]
map_point = |pixel, screen| {
	u = (pixel.x / screen.scale - Camp.map_rect.x) / Camp.map_rect.width
	v = (pixel.y / screen.scale - Camp.map_rect.y) / Camp.map_rect.height
	if (u >= 0 and v >= 0 and u < 1 and v < 1) At({ x: (1 - u) * Camp.size, z: (1 - v) * Camp.size }) else Out
}

# The minimap, five times a second: the land, a dot for each soldier and the corners of the view.
minimap : Camp.W, F32 -> Camp.W
minimap = |w, dt| {
	age = w.map_age + dt
	if age < 0.2 and !w.map_drag {
		{ ..w, map_age: age, map_new: False }
	} else {
		{ order, selected, soldiers, over, gesture, houses, box, building, ghost, marks, land, map, map_age: _, map_new: _, map_drag, screen, gpu } = w
		dotted = soldiers.fold(copied(map, land, 0), |m, _, s| dot(m, s.x, s.z, if (s.musket) (230, 60, 50) else (40, 110, 230)))
		(wide, high) = (screen.width.to_f32(), screen.height.to_f32())
		centre = { x: over.focus().x, z: over.focus().z }
		corner = |x, y| ground_point(over, { x, y }, screen, centre)
		(a, b) = (corner(0, 0), corner(wide, 0))
		(c, d) = (corner(wide, high), corner(0, high))
		framed = line(line(line(line(dotted, a, b, 0), b, c, 0), c, d, 0), d, a, 0)
		{ order, selected, soldiers, over, gesture, houses, box, building, ghost, marks, land, map: framed, map_age: 0, map_new: True, map_drag, screen, gpu }
	}
}

copied : List(U8), List(U8), U64 -> List(U8)
copied = |map, land, i|
	match land.get(i) {
		Err(_) => map
		Ok(byte) => copied(map.set(i, byte) ?? [], land, i + 1)
	}

dot : List(U8), F32, F32, (U8, U8, U8) -> List(U8)
dot = |map, x, z, (r, g, b)| {
	u = ((Camp.size - x) / map_cell).floor_to_u64_try() ?? 0
	v = ((Camp.size - z) / map_cell).floor_to_u64_try() ?? 0
	if u < map_side and v < map_side {
		at = 4 * (v * map_side + u)
		m1 = map.set(at, r) ?? []
		m2 = m1.set(at + 1, g) ?? []
		m2.set(at + 2, b) ?? []
	} else {
		map
	}
}

line : List(U8), { x : F32, z : F32 }, { x : F32, z : F32 }, U64 -> List(U8)
line = |map, from, to, i|
	if i == 96 {
		map
	} else {
		t = i.to_f32() / 95
		line(dot(map, from.x + (to.x - from.x) * t, from.z + (to.z - from.z) * t, (255, 255, 255)), from, to, i + 1)
	}

triple : List(U8), F32, F32, F32 -> List(U8)
triple = |list, x, y, z| [x, y, z].fold(list, |l, v| v.to_bits().to_u64().append_le_bytes_to(l, 4) ?? [])
