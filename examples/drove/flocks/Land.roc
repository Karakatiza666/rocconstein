import math.Math

## The land of the flocks: a river with a bridge and a ford, and north of it a ridge with three ways
## over it: a narrow pass with a road, a high saddle with snow, and the open land at its east end.
## The height is a function, so the picture and the steps have the same land.
Land :: [].{

	## The side of the map in metres.
	side : F32
	side = 512

	## The cells of the paths: `cells` on each side, `cell` metres long.
	cells : U32
	cells = 256

	cell : F32
	cell = 2

	## The middle of the pass, of the bridge and of the ford, along x.
	pass_x : F32
	pass_x = 191

	bridge_x : F32
	bridge_x = 191

	ford_x : F32
	ford_x = 392

	## Where the middle line of the ridge is, along z.
	ridge_z : F32 -> F32
	ridge_z = |x| 268 + 12 * Math.sin(x * 0.017) + 5 * Math.sin(x * 0.051 + 1)

	river_z : F32 -> F32
	river_z = |x| 128 + 13 * Math.sin(x * 0.014 + 2) + 4 * Math.sin(x * 0.043)

	## Half the width of the water.
	river_half : F32
	river_half = 6

	## The layers of the ground, with the percent of its pace that each kind leaves, and 0 is no way. `grounds`: nothing,
	## meadow, road, swamp, deep swamp, water and the snow of the tops. `slopes`: flat, steep, steeper. `falls`: fresh snow.
	## `blocks`: rocks of a slide, or water where the bridge was.
	grounds : List(List(U32))
	grounds = [[0], [100], [125], [45], [28], [40], [60]]

	slopes : List(List(U32))
	slopes = [[100], [80], [60]]

	falls : List(List(U32))
	falls = [[100], [60]]

	blocks : List(List(U32))
	blocks = [[100], [0]]

	## The kind of `grounds` at a point, from its height and how steep it is.
	ground : { x : F32, z : F32 }, F32, F32 -> U32
	ground = |{ x, z }, high, steep|
		if Land.in_river(x, z) {
			if (Land.on_bridge(x)) road else if (Land.in_ford(x)) water else nothing
		} else if steep > 1 or Land.in_grove(x, z) {
			nothing
		} else if high > 15 {
			tops
		} else if Land.on_road(x, z) {
			road
		} else {
			wet = Land.wetness(x, z)
			if (wet > 0.5) deep_swamp else if (wet > 0) swamp else meadow
		}

	slope : F32 -> U32
	slope = |steep| if (steep < 0.3) 0 else if (steep < 0.6) 1 else 2

	## Where the rocks of the slide lie, where the bridge breaks, and where the snow falls, in metres.
	slide : { x0 : F32, z0 : F32, x1 : F32, z1 : F32 }
	slide = { x0: 168, z0: 260, x1: 216, z1: 276 }

	gap_of_bridge : { x0 : F32, z0 : F32, x1 : F32, z1 : F32 }
	gap_of_bridge = {
		z = Land.river_z(Land.bridge_x)
		{ x0: 176, z0: z - 1, x1: 206, z1: z + 1 }
	}

	snowfall : { x0 : F32, z0 : F32, x1 : F32, z1 : F32 }
	snowfall = { x0: 0, z0: 256, x1: 512, z1: 428 }

	height : F32, F32 -> F32
	height = |x, z| {
		low = 3.2 * Math.sin(x * 0.031 + 0.7) * Math.sin(z * 0.027 + 1.9) + 1.6 * Math.sin(x * 0.067 + z * 0.049) + 5
		# The ridge falls to nothing at its east end, and has a saddle and the pass in it.
		across = (z - Land.ridge_z(x)) / 24
		wall = 1 + across * across
		saddle = bump((x - 72) / 34)
		tall = 44 * (1 - smooth((x - 340) / 90)) * (1 - 0.56 * saddle) * (1 - gap((x - Land.pass_x).abs(), 13, 30))
		ridge = tall / (wall * wall)
		# The bed of the river, which is shallow at the ford.
		from_river = (z - Land.river_z(x)).abs()
		depth = 3 - 2.3 * gap((x - Land.ford_x).abs(), 18, 34)
		bed = depth * gap(from_river, 3, 13)
		(low + ridge) * (0.35 + 0.65 * smooth((from_river - 6) / 26)) - bed
	}

	## The swamp: 1 in its middle, 0 at its edge and outside.
	wetness : F32, F32 -> F32
	wetness = |x, z| (1 - ((x - 366) * (x - 366) / (48 * 48) + (z - 196) * (z - 196) / (26 * 26))).max(0)

	## Whether the road is here: from the south over the bridge and the pass to the north.
	on_road : F32, F32 -> Bool
	on_road = |x, z| (x - road_x(z)).abs() < 5 and z > 30 and z < 470

	## Woods that no animal enters: they flow around them.
	groves : List({ x : F32, z : F32, r : F32 })
	groves = [{ x: 128, z: 90, r: 6 }, { x: 250, z: 94, r: 7 }, { x: 122, z: 196, r: 7 }, { x: 256, z: 206, r: 6 }, { x: 336, z: 326, r: 7 }, { x: 148, z: 342, r: 6 }, { x: 250, z: 352, r: 7 }, { x: 398, z: 336, r: 6 }]

	in_grove : F32, F32 -> Bool
	in_grove = |x, z| Land.groves.any(|g| (x - g.x) * (x - g.x) + (z - g.z) * (z - g.z) < g.r * g.r)

	## The height of the way: the ground, and over the river the deck of the bridge.
	way : F32, F32 -> F32
	way = |x, z| {
		at = Land.height(x, z)
		middle = Land.river_z(Land.bridge_x)
		if ((x - Land.bridge_x).abs() <= 12 and (z - middle).abs() <= Land.bridge_half) at.max(Land.deck({})) else at
	}

	## Half the length of the bridge, along z, and the height of its deck.
	bridge_half : F32
	bridge_half = 11

	deck : {} -> F32
	deck = |{}| {
		middle = Land.river_z(Land.bridge_x)
		(Land.height(Land.bridge_x, middle - Land.bridge_half) + Land.height(Land.bridge_x, middle + Land.bridge_half)) / 2
	}

	in_river : F32, F32 -> Bool
	in_river = |x, z| (z - Land.river_z(x)).abs() < Land.river_half

	on_bridge : F32 -> Bool
	on_bridge = |x| (x - Land.bridge_x).abs() < 11

	in_ford : F32 -> Bool
	in_ford = |x| (x - Land.ford_x).abs() < 20
}

# The rows of `grounds`.
nothing : U32
nothing = 0

meadow : U32
meadow = 1

road : U32
road = 2

swamp : U32
swamp = 3

deep_swamp : U32
deep_swamp = 4

water : U32
water = 5

tops : U32
tops = 6

# The road is straight over the bridge and through the pass, and bends beyond them.
road_x : F32 -> F32
road_x = |z| Land.pass_x + far_bend(z)

far_bend : F32 -> F32
far_bend = |z| 22 * smooth((z - 300) / 120) - 26 * smooth((100 - z) / 80)

smooth : F32 -> F32
smooth = |v| {
	t = v.max(0).min(1)
	t * t * (3 - 2 * t)
}

# 1 up to the distance `near`, 0 from `far` on.
gap : F32, F32, F32 -> F32
gap = |d, near, far| 1 - smooth((d - near) / (far - near))

bump : F32 -> F32
bump = |t| 1 / (1 + t * t * t * t)

# ---- Tests

expect Land.height(150, Land.ridge_z(150)) > 30 and Land.height(Land.pass_x, Land.ridge_z(Land.pass_x)) < 8
expect Land.height(300, Land.river_z(300)) < Land.height(300, Land.river_z(300) + 30) - 2
