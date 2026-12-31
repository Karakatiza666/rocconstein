import navgrid.Grid
import Land

## How one goes over the land: the grid of the paths with the layers of `Land`, the factor of each
## step, and the bodies that make ground heavy where many have fallen.
Going :: [].{

	## The grid of the paths of a battle. `seed` changes nothing in it, but makes the run build
	## it: a grid of constants alone is built by the compiler into the program, and the first
	## body that falls would copy its lists.
	grid : U32 -> Grid
	grid = |seed| {
		shift = (seed % 1).to_f32()
		Grid.square({ width: Land.cells, height: Land.cells, cell: Land.cell, x: 0, z: 0 })
			.layer("ground", Land.ground_paces, |at| Land.ground(at.x + shift, at.z))
			.layer("slope", Land.slope_paces, |at| if (Land.is_steep(at.x + shift, at.z)) 1 else 0)
			.amounts("bodies", Land.body_paces, Land.body_levels)
	}

	## The part of its speed with which one goes from (x, z), at the height `y`, along the unit
	## vector (dx, dz): the pace of the ground, and the slope of the next metre.
	pace : Grid, { x : F32, y : F32, z : F32, dx : F32, dz : F32 } -> F32
	pace = |paths, { x, y, z, dx, dz }| paths.pace({ x, z }, 0) * Grid.slope_pace(Land.height(x + dx, z + dz) - y)

	## Why a squad is slow: the slowest ground under it and its percent, such as "wood 65 %", or
	## an empty text. `wide` and `deep` are half of its size.
	why : Grid, { x : F32, z : F32, dx : F32, dz : F32, wide : F32, deep : F32 } -> Str
	why = |paths, s| {
		places = [(0, 0), (-1, 0), (1, 0), (0, 1), (0, -1), (-1, 1), (1, 1), (-1, -1), (1, -1)]
			.map(|(side, ahead)| { x: s.x + ahead * s.deep * s.dx - side * s.wide * s.dz, z: s.z + ahead * s.deep * s.dz + side * s.wide * s.dx })
			.keep_if(|at| paths.cost(at) != Grid.wall)
		slowest = places.fold(
			{ part: 1.F32, at: { x: s.x, z: s.z } },
			|best, at| {
				part = paths.pace(at, 0)
				if (part < best.part) { part, at } else best
			},
		)
		if slowest.part >= 0.85 {
			""
		} else {
			paths.explain(slowest.at, 0)
				.keep_if(|l| l.percent < 100)
				.map(|l| "${layer_name(l)} ${l.percent.to_str()} %")
				|> Str.join_with(", ")
		}
	}

	## A body falls (1) or is taken away (-1) at a point.
	body : Grid, Grid.Point, I32 -> Grid
	body = |paths, at, delta| paths.add("bodies", { x0: at.x, z0: at.z, x1: at.x, z1: at.z }, delta)
}

layer_name : { layer : Str, kind : U32, .. } -> Str
layer_name = |{ layer, kind, .. }|
	match layer {
		"ground" => Land.ground_names.get(kind.to_u64()) ?? layer
		"slope" => "steep slope"
		_ => layer
	}

# ---- Tests

# A line half in a wood is slow for the wood, and bodies add their part.
expect {
	line = |x, z| { x, z, dx: 0, dz: 1, wide: 14, deep: 2 }
	grid = Going.grid(1)
	fallen = Going.body(Going.body(Going.body(grid, { x: 200, z: 60 }, 1), { x: 200, z: 60 }, 1), { x: 200, z: 60 }, 1)
	[Going.why(grid, line(200, 60)), Going.why(grid, line(128, 188)), Going.why(fallen, line(200, 60))] == ["", "wood 65 %", "bodies 50 %"]
}

# Three bodies make a cell heavy, and it stays so until only one is left.
expect {
	at = { x: 200, z: 60 }
	two = Going.body(Going.body(Going.grid(1), at, 1), at, 1)
	three = Going.body(two, at, 1)
	again = Going.body(three, at, -1)
	free = Going.body(again, at, -1)
	[two, three, again, free].map(|g| g.pace(at, 0)) == [1, 0.5, 0.5, 1]
}
