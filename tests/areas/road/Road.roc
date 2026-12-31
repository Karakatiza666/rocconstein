import areas.Areas
import draw.Floor
import input.Actions
import input.Bindings
import rb.Game
import rocco.Kit
import rocco.RoccoFrame
import rocco.RoccoObjects
import rocco.Show
import stage.Stage
import Lane
import Way

## The map of Lane.rocl three times beside each other: all 32 m, 8 m and 2 m at a side of the road.
## Amounts of snow lie on its north east.
Road :: [].{

	W : { floor : Floor.Handles }

	## No action.
	Act := [None].{
		index : Act -> U64
		index = |_| 0
	}

	keys : Bindings(Road.Act)
	keys = Bindings.new([], [])

	start : {} -> Road.W
	start = |{}| { floor: Floor.no_handles }

	game : Game.Spec(Road.W, Actions(Road.Act), {}, [Nothing], RoccoFrame.Lent)
	game = {
		step_ns: 16666667,
		max_steps: 4,
		events: 1,
		cues: { room: 1, window: 0 },
		stores: [],
		phases: [],
		huds: [],
		merge: Actions.merge,
	}

	spec : Kit.Spec(Road.W, Road.Act, {}, [Nothing])
	spec = {
		canvas: "road",
		picture: Stage.flat,
		keys: Road.keys,
		game: Road.game,
		start: Road.start,
		show: Road.show,
		objects: Kit.objects({
			of: |w| w.floor,
			put: |w, floor| { ..w, floor },
			make!: floor!,
		}),
	}

	show : Road.W, Show -> Show
	show = |w, s| s.eye(Field({ width: 98, height: 32 })).stage(w, |stage, w1, _| panels(stage, w1.floor))
}

panels : Stage, Floor.Handles -> Stage
panels = |stage, floor| {
	panel = |i| { x: 33.0.F32 * i, y: 0, width: 32, height: 32 }
	s1 = Floor.view(stage, floor, panel(0), { x: 0, y: 0, width: 32, height: 32 })
	s2 = Floor.view(s1, floor, panel(1), { x: 7, y: 13, width: 8, height: 8 })
	Floor.view(s2, floor, panel(2), { x: 11, y: 17, width: 2, height: 2 })
}

# The picture with snow in a corner of the map, which covers the road but not the water.
layer : Areas.Layer
layer = {
	made = Lane.built.picture({ look: Way.look, amounts: { wide: 16, cell: 2, colour: 0xFFF4_EEE8, rough: 0.7 } })
	var $data = made.data
	for j in 0.U64..<9 {
		for i in 6.U64..<16 {
			$data = $data.set(made.amounts_at + j * 16 + i, 255) ?? $data
		}
	}
	{ ..made, data: $data }
}

floor! : RoccoObjects(s) => Try(Floor.Handles, Str)
floor! = |gpu| {
	made = gpu.make!(|config| Floor.kit(config, layer))?
	Ok(Floor.handles(gpu.installed(), made, layer))
}
