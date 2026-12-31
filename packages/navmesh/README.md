# navmesh

Ways and speed for units on a map of areas of free shape, on the CPU. The outlines of woods, roads and water become triangles. Each triangle has one kind of ground, so a road of 3 m keeps its edge and a large meadow needs few triangles. Houses come and go while the game runs. All parts give the same bits on every target, so a simulation in lockstep can use them.

| Module | Use |
| --- | --- |
| `Mesh` | the triangles of a map, made once from its polygons |
| `Ground` | layers of kinds, houses, amounts such as snow, the pace of a unit, `step` along walls, the open line |
| `Ways` | the fields: `want` a route to a goal, `work` for a share of each step, `follow` for each unit, `lead` for a unit with its own goal, `path` for a unit that walks alone |

## navmesh or navgrid

| | `navmesh` | `navgrid` |
| --- | --- | --- |
| The map | outlines and lines of free shape, from `areas` or your own polygons | cells |
| Games | strategy and role play on a landscape, with roads and houses at any angle | tower defense, colonies and games in turns, where a building or a unit stands on cells |
| Size of a map | up to 4 km, its cost grows with the detail | up to 512 x 512 cells, its cost grows with the area |
| A house | any polygon, to 1/16 m | whole cells |
| Units of several widths | each class has a radius, and does not go into narrow gaps | one width |
| Who sees what (`Sight`), cells in reach of a move | no | yes |

Both have the same names for the same idea: `layer`, `amounts`, `add`, `renew`, `pace`, `explain`, `beside`, `want`, `work`, `way`, `lead`. In a crowd on `navmesh` a unit calls `follow` in place of `way` and keeps an `aim`. The same map can feed both: `areas` answers for a point, as `Grid.layer` asks, and gives the polygons for `Mesh.new`.

## Use

```roc
mesh = Mesh.new(built.outlines(0.1), { side: 20, least: 2.5 })     # `built` is a map of `areas`

# One percent for each class of unit: men and carts.
ground = Ground.new(mesh, {
	radii: [0.3, 1.2],
	paces: |kind| match kind {
		Meadow => [100, 100]
		Road => [125, 140]
		Swamp => [50, 0]
		Water => [0, 0]
	},
	houses: [[0, 0]],
})
ways = Ways.new({ slots: 32 })

# In each step: the routes that the units follow, one share of work, and a way for each unit.
(ways2, route) = ways.want(ground, { goal, reach: 2, class: 0 })
ways3 = ways2.work(ground, Ways.step_limit)
(ahead, aim) = ways3.follow(ground, route, unit.aim, unit.spot, unit.at)
match ahead {
	Go(dir) => ..       # a unit vector
	Near => ..          # walk straight to the own point
	Wait => ..          # the field is not complete
	Blocked => ..       # no way leads there
	Gone => ..          # the route lost its field: `want` gives a new one
}
far = walk * dt * ground.pace(unit.spot, unit.at, 0)
next = ground.step(unit.spot, unit.at, { x: unit.at.x + dir.x * far, z: unit.at.z + dir.z * far }, 0)
moved = { ..unit, spot: next.spot, at: next.at, aim }

# A house, at any angle.
(ground2, number) = ground.build({ corners: [{ x: 40, z: 61 }, { x: 48, z: 63 }, { x: 46, z: 71 }, { x: 38, z: 69 }], kind: 0 })
ground3 = ground2.clear(number)
```

- A unit keeps its spot, the number of its triangle, next to its position. A new unit begins with `Ground.nowhere`. A spot stays good when houses come and go.
- A unit also keeps its aim, the place to which `follow` sends it. A new unit begins with `Ways.no_aim`.

| Call | For | Cost with 10,000 animals, wasm32 |
| --- | --- | --- |
| `follow` | each unit in each step | 170 to 200 ns on the mean |
| `way` | one question, such as an arrow on a map or a check | about 3,000 ns |

- `step` slides along walls and keeps the radius of the unit away from them. Use it for each move, also for a push by other units.
- Call `want` in each step for each route that a unit follows. That keeps its field.
- A goal can lie in a house. The field then leads to its outline, and `Near` comes there. The unit has arrived when `step` brings it no closer to the goal. `beside` gives a point next to a house for each unit, on the side from which it comes.
- `path` gives a few points for one unit. It computes the times up to the unit and keeps nothing.

## Triangles

`side` is the longest side of a triangle, in metres. A smaller one makes better ways and more work. `least` is the side below which no more points are added. On a map of 512 m with woods, a swamp, roads and 40 houses:

| `side`, `least` | Triangles | Ways against the best way, mean and 95 % |
| --- | --- | --- |
| 20, 2.5 | 4,890 | 1.027, 1.070 |
| 13.5, 1.5 | 9,111 | 1.024, 1.057 |
| `navgrid` with cells of 2 m | 65,536 cells | 1.056, 1.094 |

The ways are those of a unit of 0.3 m that uses `follow` and `step`, from 597 places.

`Ground.triangles` and `Ways.arrows` give what a debug picture needs.

The mesh is for the ways, not for the picture. The picture needs more triangles in other places, and changes with the distance of the camera.

## Cost

On a Pixel 8, one thread, medians in ms, with `side` 20 and `least` 2.5. The classes have radii of 0.3, 0.6, 1.2 and 2 m.

| Work | 512 m, 40 houses | 512 m, 500 houses | 4 km, 500 houses |
| --- | --- | --- | --- |
| One whole field | 1.3 | 1.6 | 116 |
| `work` with `step_limit` in a step, 32 new goals | 0.8 | 0.7 | 1.7 |
| `follow` and `step` for 10,000 units on 32 routes | 5.5 | 6.6 | 8.2 |
| A house comes or goes, and 32 fields mend at once | 11 | 6 | 280 |

- Units wait until their field is complete. With `step_limit`, a field on 512 m takes 1 to 2 steps, and one on 4 km about 80 (calculated). On a large map, give `work` a higher limit, or send many units to few goals.
- Three classes with 8 goals each cost 2 times as much as one class with 8 goals, on a map with little water.

## Layers and amounts

`paces` gives the percents of the areas. `layer` adds more kinds, such as slopes, and the percents multiply:

```roc
sloped = ground.layer("slope", [[100, 100], [80, 55]], |at| map.steep(at))
snowy = sloped.amounts("snow", [[100, 100], [80, 70], [50, 35]], [{ from: 10, until: 8 }, { from: 50, until: 40 }])
fallen = snowy.add("snow", { x0: 0, z0: 0, x1: 512, z1: 170 }, 1)
renewed = if (tick % 300 == 0) fallen.renew() else fallen
```

- A layer has one kind for each triangle of the mesh, asked at its middle. A bridge or another place with exact edges belongs to the areas of the map.
- Amounts lie in cells of 2 m above the mesh, so trodden snow follows the feet and not the triangles. `pace` follows them at once. The ways follow at `renew`, with the mean over each triangle.
- Uphill and downhill are a factor of the speed only: `Ground.slope_pace`.

## Land and water

A class goes where its percent is above 0, so ships, men and hovercraft can share one mesh:

```roc
ground = Ground.new(mesh, {
	radii: [0.3, 8, 1.2],                              # men, ships, hovercraft
	paces: |kind| match kind {
		Land => [100, 0, 60]
		Sea => [0, 100, 100]
	},
	houses: [[0, 0, 0], [100, 0, 0], [100, 0, 100]],   # a house, a pier, a bridge over a hovercraft
}).layer("ice", [[100, 100, 100], [Ground.only(60), Ground.only(0), Ground.only(90)]], |_| 0)
frozen = ground.lay_on("ice", area, 1)
```

| Case | What happens |
| --- | --- |
| The border | `step` keeps each class on its ground with its whole radius, also when other units push it |
| A strait narrower than a ship | the ways of ships go around it |
| An order onto ground of the other kind | the way ends at the place nearest to the goal that the class can reach |
| An order to an island without a way | `Blocked` |
| A pier, a bridge | a kind of house, with a percent above 0 for those who go on it. `clear` takes it away, and a unit on it walks to the nearest ground of its class |
| Ice | a layer with `Ground.only`, because percents multiply and 0 stays 0. Its edge follows the triangles of the mesh |
| Men go ashore | `Ground.landing` gives a place for the ship and one for the men, at the border that both reach, nearest to the goal of the men |

`examples/strait` shows all of them.

## Houses

A house is cut into the triangles, and `clear` gives back the ground below it. Houses can touch, share sides and corners, overlap, and stand on an outline of the map. The triangles depend on the set of houses only, not on the order in which they came. So a loaded save has the same ways as the game that went on.

Each field mends in the part that the change made wrong. A mended field equals a new one bit for bit.

## Units of several sizes

Each class of unit has a radius, a column of percents and fields of its own. A field keeps the class out of gaps that are narrower than twice the radius. Give two kinds of unit one class when they are about as wide and as fast on each ground.

## Saves

```roc
(ground1, saved_ground) = ground.saved()        # the game goes on with `ground1` and `ways1`
(ways1, saved_ways) = ways.saved(ground1)

ground2 = Ground.restored(fresh_ground, saved_ground)?       # `fresh_ground`: made as at the start of a game
ways2 = Ways.restored(ground2, saved_ways)
units2 = units.map(|u| { ..u, spot: ground2.spot(Ground.nowhere, u.at), aim: Ways.no_aim })
```

Triangles have other numbers after a load, so each unit gets a new spot and no aim. The units then walk on bit for bit as in the game that went on.

`fresh_ground.taking(ground)` is the ground of a changed map with the houses and amounts of the old one, when the author changes the map while the game runs. The mesh is made as a whole: about 4 ms for a map of 512 m.

A save has the houses, the amounts and the goals, no triangle and no field. `saved` completes the fields and gives the state with which the game goes on. It has to: while a field mends, units follow the one from before the change, and that ground is gone after a load. In a game in lockstep every machine calls it in the same step, also one that keeps no save.

## Limits

| Limit | Value |
| --- | --- |
| Side of a map | 8192 m, measured up to 4096 m |
| Places | corners are taken to 1/16 m. A side can move by up to 1/16 m where others cross it |
| Kinds | the type of the kinds needs `is_eq` |
| `amounts` | cells of 2 m, from 0 to 65535. They change the pace and never make or open a wall |
| Goals in use | the `slots` of `Ways.new`. More goals that are asked for in one step: the last ones get `Gone` until a slot is free |
| Changes of the ground | a `Ways` that has not seen the last 64 computes all fields again |
| `reaches`, `beside`, `path` | they read all triangles up to the goal. Ask once for an order, not in each step |
| Houses around a wide unit | when new houses leave it only gaps that are too narrow, `step` holds it until one goes. `follow` says `Blocked` when only walls are around it, and can say `Go` when a narrow gap is there |
| Memory | a step in which units walk makes no list. A house, `renew`, a new goal and a unit that leaves a wall make short lists |
| Not in the package | floors above each other, bridges over a way, doors that move, jumps |

## Determinism

The triangles come from integers with exact tests. The times use `+`, `-`, `*`, `/` and `sqrt` of `F64`, and each time is the least over a fixed set of ways, so the order of the work does not change a bit. The words of `tests/navmesh` are equal on x64, arm64 and wasm32. The step in which a field is complete depends on the limits of `work` and not on the machine.
