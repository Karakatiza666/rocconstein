import areas.Heights
import math.Math
import math.Random
import Heath

## The land of the battle: hills, two woods, a pond, a road, trampled grass and the trees. The
## height and the kind of ground are functions, so the steps, the picture and the camera read the
## same land and nobody keeps a table.
Land :: [].{

	## The side of the map in metres. The battle is around the middle.
	side : F32
	side = 512

	## The cells of the paths: `cells` on each side, `cell` metres long.
	cells : U32
	cells = 256

	cell : F32
	cell = 2

	Round : { x : F32, z : F32, r : F32 }

	## A hill is `height` metres high in its middle, and half of that at a distance of 0.64 `r`.
	hills : List({ x : F32, z : F32, r : F32, height : F32 })
	hills = [
		{ x: 176, z: 300, r: 46, height: 7 },
		{ x: 344, z: 236, r: 58, height: 8 },
		{ x: 262, z: 330, r: 70, height: 4 },
		{ x: 238, z: 176, r: 64, height: 3.5 },
		{ x: 90, z: 390, r: 70, height: 16 },
		{ x: 430, z: 110, r: 80, height: 18 },
		{ x: 440, z: 410, r: 70, height: 13 },
		{ x: 70, z: 100, r: 70, height: 14 },
	]

	woods : List(Land.Round)
	woods = [{ x: 128, z: 214, r: 26 }, { x: 108, z: 238, r: 20 }, { x: 386, z: 300, r: 28 }, { x: 412, z: 276, r: 20 }, { x: 96, z: 330, r: 34 }, { x: 420, z: 180, r: 34 }]

	pond : Land.Round
	pond = { x: 158, z: 246, r: 13 }

	## The height of its water. The land around it is at least 0.5 m higher.
	pond_level : F32
	pond_level = 1.3

	## The hills, with what the areas of `Heath.rocl` do to them.
	height : F32, F32 -> F32
	height = |x, z| shapes.at(hills_at, x, z)

	# The kinds of the layer "ground", the rows of `ground_paces`.
	meadow : U32
	meadow = 0

	road : U32
	road = 1

	trodden : U32
	trodden = 2

	wood : U32
	wood = 3

	shore : U32
	shore = 4

	water : U32
	water = 5

	## The kinds of the layer "ground" in words, for a player.
	ground_names : List(Str)
	ground_names = ["meadow", "road", "trampled grass", "wood", "shore", "water"]

	## For the layers of `navgrid`: the pace of men and of riders in percent, one row for each kind.
	## The pond is a wall.
	ground_paces : List(List(U32))
	ground_paces = [[100, 100], [125, 140], [90, 90], [65, 45], [50, 35], [0, 0]]

	## Flat and steep, on any ground.
	slope_paces : List(List(U32))
	slope_paces = [[100, 100], [75, 55]]

	## The amount layer of the bodies: where 3 have fallen on a cell one climbs over them, until
	## fewer than 2 are left.
	body_paces : List(List(U32))
	body_paces = [[100, 100], [50, 35]]

	body_levels : List({ from : U32, until : U32 })
	body_levels = [{ from: 3, until: 2 }]

	## The kind of ground at a point.
	ground : F32, F32 -> U32
	ground = |x, z| {
		if Land.within(Land.pond, x, z) {
			Land.water
		} else if Land.road_far(x, z) < 3.2 {
			Land.road
		} else if Land.within({ ..Land.pond, r: Land.pond.r + 4 }, x, z) {
			Land.shore
		} else if Land.trampled(x, z) > 0.25 {
			Land.trodden
		} else if Land.woods.any(|w| Land.within(w, x, z)) {
			Land.wood
		} else {
			Land.meadow
		}
	}

	## Whether the land rises more than 0.16 m over one metre.
	is_steep : F32, F32 -> Bool
	is_steep = |x, z| gradient(x, z) > 0.16

	## The metres from the middle of the road, which runs from north to south.
	road_far : F32, F32 -> F32
	road_far = |x, z| (x - 292 - 22 * Math.sin(z / 58)).abs()

	## Above 0.25 the grass between the armies is trampled to earth.
	trampled : F32, F32 -> F32
	trampled = |x, z| (Land.patches(x, z, 7, 4) * 0.6 + Land.patches(x, z, 36, 1) * 0.5 - 0.32 * ((z - 256).abs() / 34 + (x - 256).abs() / 150) - 0.5) * 7

	## Smooth random patches of `size` metres, from 0 to 1.
	patches : F32, F32, F32, U32 -> F32
	patches = |x, z, size, salt| {
		(u, v) = (x / size + 1024, z / size + 1024)
		(i, j) = (u.floor_to_u32_try() ?? 0, v.floor_to_u32_try() ?? 0)
		smooth = |t| t * t * (3 - 2 * t)
		(s, t) = (smooth(u - i.to_f32()), smooth(v - j.to_f32()))
		corner = |a, b| Random.at({ seed: 5, key: (i + a) * 4096 + j + b, salt }).unit()
		low = corner(0, 0) + (corner(1, 0) - corner(0, 0)) * s
		high = corner(0, 1) + (corner(1, 1) - corner(0, 1)) * s
		low + (high - low) * t
	}

	## The cost of a step for `Grid.costs`. The pond is a wall, and a wood is slow.
	cost : F32, F32 -> U32
	cost = |x, z| if (Land.within(Land.pond, x, z)) 255 else if (Land.woods.any(|w| Land.within(w, x, z))) 3 else 1

	within : Land.Round, F32, F32 -> Bool
	within = |r, x, z| (x - r.x) * (x - r.x) + (z - r.z) * (z - r.z) < r.r * r.r

	Tree : { x : F32, z : F32, size : F32, pine : Bool }

	## The trees of all woods. Their places come from the number of the tree.
	trees : {} -> List(Land.Tree)
	trees = |{}| {
		var $trees = List.with_capacity(640)
		var $wood = 0.U32
		for w in Land.woods {
			count = (w.r * w.r * 0.13).floor_to_u32_try() ?? 0
			var $i = 0.U32
			while $i < count {
				key = $wood * 1000 + $i
				$trees = $trees.append(tree_at(w, key))
				$i = $i + 1
			}
			$wood = $wood + 1
		}
		$trees
	}
}

shapes : Heights
shapes = Heath.built.heights()

hills_at : F32, F32 -> F32
hills_at = |x, z|
	Land.hills.fold(
		0.F32,
		|sum, h| {
			(dx, dz) = (x - h.x, z - h.z)
			fall = 1 + (dx * dx + dz * dz) / (h.r * h.r)
			sum + h.height / (fall * fall)
		},
	)

# The metres that the land rises over one metre, where it is steepest.
gradient : F32, F32 -> F32
gradient = |x, z| {
	dx = (Land.height(x + 1, z) - Land.height(x - 1, z)) / 2
	dz = (Land.height(x, z + 1) - Land.height(x, z - 1)) / 2
	(dx * dx + dz * dz).sqrt()
}

# A point in the square around the wood, drawn toward the middle when it is outside of the circle.
tree_at : Land.Round, U32 -> Land.Tree
tree_at = |w, key| {
	dice = |salt| Random.at({ seed: 77, key, salt })
	dx = dice(1).between(-1, 1)
	dz = dice(2).between(-1, 1)
	pull = if (dx * dx + dz * dz > 1) 0.66 else 0.97
	{ x: w.x + dx * w.r * pull, z: w.z + dz * w.r * pull, size: dice(3).between(0.8, 1.35), pine: dice(4).unit() < 0.45 }
}

# ---- Tests

expect Land.height(430, 110) > 17 and Land.height(158, 246) < Land.height(178, 246)
expect Land.cost(158, 246) == 255 and Land.cost(128, 214) == 3 and Land.cost(256, 256) == 1
expect {
	trees = Land.trees({})
	trees.len() > 300 and trees.all(|t| Land.cost(t.x, t.z) == 3)
}

# The pond that the steps know is where the ground is below the level of the water.
expect
	List.repeat({}, 32).map_with_index(|_, i| i.to_f32() * 0.19634954).all(
		|turn| {
			at = |r| Land.height(Land.pond.x + r * Math.cos(turn), Land.pond.z + r * Math.sin(turn)) - Land.pond_level
			at(12.8) < 0 and at(13.2) > 0 and at(18.9) > 0.45 and at(19.1) == hills_at(Land.pond.x + 19.1 * Math.cos(turn), Land.pond.z + 19.1 * Math.sin(turn)) - Land.pond_level
		},
	)

# Each kind lies where it should.
expect {
	at = |x, z| Land.ground(x, z)
	at(158, 246) == Land.water and at(158, 262) == Land.shore and at(292, 0) == Land.road and at(128, 214) == Land.wood
		and at(200, 60) == Land.meadow
}

expect Land.is_steep(394, 110) and !Land.is_steep(200, 60)

expect !Land.ground_paces.concat(Land.slope_paces).concat(Land.body_paces).any(|row| row.len() != 2)
