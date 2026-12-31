import areas.Areas
import draw.Floor
import draw.Pen
import input.Actions
import input.Binding
import input.Bindings
import rb.Game
import rocco.Kit
import rocco.RoccoObjects
import rocco.RoccoFrame
import rocco.Show
import stage.Stage
import text.Book
import Depot
import Zone

## A walker in the depot: mud and craters slow him down, walls stop him, the alarm opens the
## door and Space blows a crater into the floor. The map is `Depot.rocl`.
Walk :: [].{

	Act := [Move, Dig].{
		index : Act -> U64
		index = |a|
			match a {
				Move => 0
				Dig => 8
			}
	}

	keys : Bindings(Walk.Act)
	keys = Bindings.new(
		[("move", Move), ("dig", Dig)],
		[
			{
				name: "walk",
				modal: False,
				bindings: [
					Binding.cross(Move, { up: Key(KeyW), left: Key(KeyA), down: Key(KeyS), right: Key(KeyD) }),
					Binding.cross(Move, { up: Key(ArrowUp), left: Key(ArrowLeft), down: Key(ArrowDown), right: Key(ArrowRight) }),
					Binding.on(Dig, Key(Space)).pressed(),
				],
			},
		],
	)

	W : {
		map : Areas.Built(Zone),
		# The bytes of the picture of the map, made again when the map changes, and the steps
		# for which the picture still writes them to the GPU.
		picture : Areas.Layer,
		dirty : U64,
		floor : Floor.Handles,
		x : F32,
		y : F32,
		# The last way of the walker, for the crater ahead of him.
		way : { x : F32, y : F32 },
		open : Bool,
	}

	## The metres of the map on each side.
	side : F32
	side = 48

	start : {} -> Walk.W
	start = |{}| {
		map: Depot.built,
		picture: picture(Depot.built),
		dirty: 0,
		floor: Floor.no_handles,
		x: 10,
		y: 12,
		way: { x: 0, y: 1 },
		open: False,
	}

	game : Game.Spec(Walk.W, Actions(Walk.Act), {}, [Nothing], RoccoFrame.Lent)
	game = {
		step_ns: 16666667,
		max_steps: 4,
		events: 1,
		cues: { room: 1, window: 0 },
		stores: [],
		phases: [Game.run("walk", |g, c| g.edit(|w| walked(w, c.input.axis2(Move), c.input.pressed(Dig), c.dt)))],
		huds: [Game.hud("open", |w| if (w.open) 1 else 0)],
		merge: Actions.merge,
	}

	spec : Kit.Spec(Walk.W, Walk.Act, {}, [Nothing])
	spec = {
		canvas: "depot",
		picture: { ..Stage.flat, clear: { r: 0, g: 0, b: 0, a: 1 } },
		keys: Walk.keys,
		game: Walk.game,
		start: Walk.start,
		show: Walk.show,
		objects: Kit.objects({ of: |w| w.floor, put: |w, floor| { ..w, floor }, make!: floor! }),
	}

	## One line for the page.
	report : Walk.W -> Str
	report = |w| {
		whole = |v| (v.floor_to_u64_try() ?? 0).to_str()
		"on ${w.map.at({ x: w.x, z: w.y }).name()} at ${whole(w.x)} ${whole(w.y)}, door ${if (w.open) "open" else "closed"}"
	}

	show : Walk.W, Show -> Show
	show = |w, s|
		s
			.eye(Field({ width: Walk.side, height: Walk.side }))
			.stage(w, |stage, w1, _| floor_of(stage, w1))
			.paint(Over, w, drawn)
}

# The ground, after it is written again when the map changed.
floor_of : Stage, Walk.W -> Stage
floor_of = |stage, w| {
	written = if (w.dirty > 0) Floor.write(stage, w.floor, 0, w.picture.data) else stage
	Floor.draw(written, w.floor, { x: 0, y: 0, width: Walk.side, height: Walk.side })
}

# The walker.
drawn : Pen, Walk.W -> Pen
drawn = |pen, w| pen.disc({ image: Book.white, w: 1.2, h: 1.2, tint: 0xFF60_FF90 }, { x: w.x, y: w.y, angle: 0 })

# The picture of the map, with room for the craters that come.
picture : Areas.Built(Zone) -> Areas.Layer
picture = |map| {
	made = map.picture({ look: Zone.look, cell: 1 })
	{ ..made, data: made.data.concat(List.repeat(0, room - made.data.len().min(room))) }
}

# The bytes of the buffer of the floor.
room : U64
room = 262144

floor! : RoccoObjects(s) => Try(Floor.Handles, Str)
floor! = |gpu| {
	layer = picture(Depot.built)
	made = gpu.make!(|config| Floor.kit(config, layer))?
	Ok(Floor.handles(gpu.installed(), made, layer))
}

# One step of the walker: the pace of the ground under him, a wall stops one direction and
# leaves the other, and what the ground does.
walked : Walk.W, { x : F32, y : F32 }, Bool, F32 -> Walk.W
walked = |w, stick, dig, dt| {
	way = 7 * w.map.at({ x: w.x, z: w.y }).pace() * dt
	open_at = |x, y| w.map.at({ x, z: y }).pace() > 0
	(wish_x, wish_y) = (w.x + stick.x * way, w.y - stick.y * way)
	x = if (open_at(wish_x, w.y)) wish_x else w.x
	y = if (open_at(x, wish_y)) wish_y else w.y
	heading = if (stick.x == 0 and stick.y == 0) w.way else { x: stick.x, y: -stick.y }
	moved = { ..w, x, y, way: heading, dirty: if (w.dirty > 0) w.dirty - 1 else 0 }
	alarmed =
		match moved.map.at({ x, z: y }) {
			Alarm({ opens }) if !moved.open => {
				map = moved.map.set(opens, Floor)
				{ ..moved, map, picture: picture(map), dirty: 8, open: True }
			}
			_ => moved
		}
	if dig {
		hole = { x: alarmed.x + alarmed.way.x * 2.5, z: alarmed.y + alarmed.way.y * 2.5 }
		# A crater is a hole in the floor, and no way through a wall.
		if alarmed.map.at(hole).pace() > 0 {
			map = alarmed.map.lay(Areas.circle(Crater, hole.x, hole.z, 1.5))
			{ ..alarmed, map, picture: picture(map), dirty: 8 }
		} else {
			alarmed
		}
	} else {
		alarmed
	}
}
