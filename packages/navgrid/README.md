# navgrid

Paths for crowds on a 2D grid, on the CPU: a cost for each cell, walls and stamps, islands, the test of a straight line, and flow fields that are computed a limit of cells at a time. For games with many units on a map, such as strategy, colony and tower defense games. All distances are integers, so a simulation in lockstep can use them.

| Module | Use |
| --- | --- |
| `Grid` | the grid: `square`, `four_ways`, cells (`cell_at`, `neighbours`, `distance`, `ring`, `disc`, `line`), `costs`, `stamp`, `reaches` (islands), `open` (the straight line), `beside` (a place at a building), and the ground: `layer`, `amounts`, `lay`, `add`, `renew`, `pace`, `explain` |
| `Flows` | the fields: `want` a route to a goal, `work` for a share of each step, `way` for each unit, `lead` for a unit with its own goal |
| `Sight` | what each side sees: discs around units, visible and explored cells |

```roc
grid = Grid.square({ width: 256, height: 256, cell: 2, x: 0, z: 0 }).costs(|x, z| cost_of(land, x, z))
flows = Flows.new(grid, { slots: 32 })

# In each step: the routes that the units follow, one share of work, and a way for each unit.
(flows2, route) = flows.want(grid, { goal: at, reach: 0 })
flows3 = flows2.work(grid, Flows.step_limit)
match flows3.way(grid, route, { x, z }) {
	Go(dir) => ..       # a unit vector
	Near => ..          # a goal cell: walk straight to the own point
	Wait => ..          # the field has not reached this cell
	Blocked => ..       # no path, such as from another island
	Gone => ..          # the route lost its field: `want` gives a new one
}

# A building.
grid2 = grid.stamp({ x: 40, z: 61, width: 5, height: 5 }, Wall)
```

`tests/navgrid/app.roc` is a whole program: 200 units that walk to 4 goals past walls.

- A field follows the cheapest way. A unit that has an open line to its own point (`Grid.open`) walks straight to it. `open` looks at walls only, not at costs.
- Goals close to each other share a field: the goal of a small `reach` is its block of 4 by 4 cells.
- Call `want` in each step for each route that a unit follows. It costs a look at the block and at the slots, and it keeps the field from eviction.
- A stamp restarts only the fields whose work has read a stamped cell. Until the new field reaches a unit, the unit follows the old steps, and `Wait` comes where a step would lead into the wall.

## A unit with its own goal

A walk straight to a near goal goes into a wall when the goal is behind a corner. `lead` looks at the line first and asks for a field only when it is not open:

```roc
(flows2, way) = flows.lead(grid, at, { goal: unit.to, reach: 3 })
next = Ranks.steer(grid, { at, to: unit.to, push, way, speed, dt })
```

A building walls whole cells, so a point "at its wall" can lie inside one, and a unit walks against it for ever. `beside` gives the middle of an open cell next to the area that the unit can reach, on the side from which it comes:

```roc
door = grid.beside({ x0: 20, z0: 8, x1: 26, z1: 14 }, at, number)?
```

## Ground: the way and the speed

A road is faster and a swamp slower only if the walk reads the same data as the path cost. `costs` alone does not give that: the game would keep a second table of speeds, and could let the two disagree. So describe the ground in layers, each with a table: a row for each kind of the layer, with the percent of its pace that this leaves to each class of unit. 100 changes nothing, 0 is no way, and `Grid.only(p)` replaces what the layers below say.

```roc
# Classes: men and riders.
soil = [[100, 100], [125, 140], [50, 35], [0, 0]]       # meadow, road, swamp, water
slope = [[100, 100], [80, 55]]                          # flat, steep
areas = [[100, 100], [Grid.only(100), Grid.only(90)]]     # none, a bridge: over the water
snow = [[100, 100], [80, 70], [50, 35]]                 # none, some, deep

grid = Grid.square(size)
    .layer("soil", soil, |at| map.soil(at))
    .layer("slope", slope, |at| map.steep(at))
    .layer("areas", areas, |at| map.area(at))
    .amounts("snow", snow, [{ from: 10, until: 8 }, { from: 50, until: 40 }])

speed = walk * grid.pace(at, class)                     # in the step of a unit

grid2 = grid.add("snow", { x0: 0, z0: 0, x1: 512, z1: 170 }, 1)     # it snows in the north
grid3 = grid2.lay_on("areas", { x0: 200, z0: 90, x1: 212, z1: 96 }, 0)  # a bridge breaks
grid4 = if (tick % 300 == 0) grid3.renew() else grid3               # the ways follow
grid4.explain(at, class)                                # the kind and percent of each layer
```

- One source. The pace of a cell is the product of its layers, in the order in which they were added, and `navgrid` keeps it baked, so `pace` costs two reads however many layers there are. The path cost is `Grid.cost_of` of the pace of the first class: 10 at 100 %, 8 at 125 %, 20 at 50 %. So the way is the quickest one of that class, and `distance` on such a grid counts in tenths.
- One layer. `paint(table, source)` and `lay(area, kind)` are the layer "ground". A game with one kind of ground needs nothing else.
- Each layer alone. `layer` with a name again replaces that layer. `lay_on` and `add` change theirs in an area, and only the cells whose kind changes are baked again. What is below comes back: the road is there when the snow has melted.
- Another map. `relayer(name, boxes, source)` asks the source of a layer again, only in these boxes: for a map that its author changes while the game runs.
- Amounts. For snow, mud or bodies, `add` to the amount of a cell and let the layer turn it into a kind. A level begins at `from` and ends below `until`, so a cell does not switch back and forth.
- The map. A source answers for a point in metres, so the map can be a picture, shapes or a mesh, and the game never names a cell. Give a layer and the material of `terrain` the same function, and a road that one sees is a road that one feels. Tables can live in a `.rocl` file and change while the game runs.
- Slopes. Steepness is a layer of kinds, and a cliff has pace 0. Uphill and downhill are a factor of the speed only: `Grid.slope_pace` of the rise over a metre along the step, from the height function of the game. The path costs know no direction, since that would add about a fifth to the time of each field and a list of heights.
- The error of a way. A field takes a way over a hill for as quick as a way on the flat of the same length and ground. It is not: going up a slope `s` costs `1 / (1 - 2 * s)` of the time. So a way over a hill of height `h` can be chosen although a way round that is up to `2 * h / (1 - 2 * s)` metres longer is quicker: 25 m for a hill of 8 m with slopes of 0.2. A layer that slows steep ground makes the error smaller.
- Frequent changes. The fields do not see `lay` and `add`. `renew` writes one change for all of them, and none when no cost differs. Call it seldom: every field that read a changed cell is computed again, one after another, and a unit follows the old field until the new one reaches it. A field over 256 x 256 cells takes 9 steps, so 32 fields take 10 seconds at 30 steps a second.
- Classes. One field serves all classes, and each walks at its own pace. A class that must take ways of its own, such as riders that go around a swamp that men cross, needs a second `Grid`, built with tables that have its pace first, and its own `Flows`. Stamp the buildings on both.
- Saves. `grid.saved()` has the stamps, what was laid and added, and the costs of the last `renew`. `Grid.restored(fresh, data)` puts them on a new grid with the same layers.

## Games in turns

A board with walls (`#`), a swamp (`~`) that costs double, and a unit with 4 points of movement:

    board = ["........", "..#~~...", "..#~~...", "..#.....", "........"]
    mark = |x, z| (board.get(z.to_u64()) ?? "").to_utf8().get(x.to_u64()) ?? '#'
    grid = Grid.square({ width: 8, height: 5, cell: 1, x: 0, z: 0 })
        .four_ways()                                  # steps over sides only; leave out for 8
        .costs(|x, z| if (mark(x, z) == '#') Grid.wall else if (mark(x, z) == '~') 2 else 1)
    unit = grid.cell_at({ x: 1.5, z: 2.5 })
    (flows, route) = Flows.new(grid, { slots: 1 }).want_cell(grid, unit)
    done = flows.work(grid, 8 * 5)                    # all cells
    marked = done.reached(grid, route, 5 * 4)         # 14 cells, each with its cost
    walk = done.path(grid, route, grid.cell_at({ x: 3.5, z: 2.5 }))   # 7 points, around the wall

A cost is what the cells cost that the unit enters, 5 for a straight step on land of cost 1 and 7 for a diagonal one. A wall is not entered; which cells other units hold is for the game to filter.

A `Grid.Cell` is a place on the board. The game gets it from the grid and asks the grid about it: `cell_at`, `middle`, `neighbours`, `distance` (steps), `ring`, `disc` and `line`. What a cell holds is not for the game, so these calls stay the same for another shape.

## The budget of a step

`Flows.step_limit`, 8192 cells, is the limit for `work` that fits most games. In wasm on a loaded desktop of 2026 one call takes about 0.6 ms, and at most 1 ms when fields start. A field over 256 x 256 cells is complete after 9 such calls, 0.3 s at 30 steps a second, and a unit has its way as soon as the field has reached its cell. A larger limit makes units wait less and the step longer, in proportion. The result of the game does not depend on the limit, only the step in which a field is complete.

A stamp costs a step 0.3 to 0.6 ms with 32 fields over 256 x 256 cells: it numbers the islands, and it clears no field.

The first write to a new `Flows` whose grid size is a constant of the program copies its lists out of the program once, with 5 bytes a cell for each slot. With 32 slots over 256 x 256 cells that is 11 MB and a few ms, one time, in the first step that works a field of that `Flows`. A stamp causes none, and neither does a `Flows` from `restored` or one of a grid whose size comes from a loaded map.

## Saves

`saved` gives plain data: the goals, the work done on each field, and the directions of a field that a stamp restarted. `restored` computes the fields again from the grid, so a save is small: 1 byte a cell only for each field that is between a stamp and its completion. The loaded `Flows` answers as the saved one in every later step, so a lockstep game keeps equal hashes after a load. The grid is not in it: build it with its layers from the map, then `Grid.restored(fresh, grid.saved())`.

```roc
data = flows.saved(grid)         # `flows` is not changed, so one machine of a lockstep game can save
flows2 = Flows.restored(grid, data)?
```

## Sight

`Sight` keeps for up to 8 sides which cells they see and which they have explored. It has its own cells, which can be those of the grid. Nothing hides anything.

```roc
sight = Sight.new({ width: 256, height: 256, cell: 2, x: 0, z: 0, sides: 4 })

# In a step: a quarter of the squads and loose units add their disc.
sight2 = squads.fold(sight, |s, _, q| if (q.number % 4 == phase) s.disc(q.side, { x: q.x, z: q.z, r: 24 }) else s)
sight3 = if (phase == 3) sight2.publish() else sight2

sight3.sees(me, { x, z })           # for targets and the opponent
shown2 = sight3.fade(shown, me, 16) # for the picture: `Stage.veil(shown2)`
```

`sees` and `explored` answer from the last `publish`. `fade` moves a list of bytes of the view toward 0 (never seen), 128 (explored) or 255 (visible), so the edge of the veil does not jump.

`saved` and `restored` give a save all three lists, so a loaded game goes on as the saved one, also between two `publish`.

## navgrid or navmesh

| | `navmesh` | `navgrid` |
| --- | --- | --- |
| The map | outlines and lines of free shape, from `areas` or your own polygons | cells |
| Games | strategy and role play on a landscape, with roads and houses at any angle | tower defense, colonies and games in turns, where a building or a unit stands on cells |
| Size of a map | up to 4 km, its cost grows with the detail | up to 512 x 512 cells, its cost grows with the area |
| A house | any polygon, to 1/16 m | whole cells |
| Units of several widths | each class has a radius, and does not go into narrow gaps | one width |
| Who sees what (`Sight`), cells in reach of a move | no | yes |

Both have the same names for the same idea: `layer`, `amounts`, `add`, `renew`, `pace`, `explain`, `beside`, `want`, `work`, `way`, `lead`. The same map can feed both: `areas` answers for a point, as `Grid.layer` asks, and gives the polygons for `Mesh.new`.

## navgrid or crowd

Both have the same cell costs (1 to 254, 255 is a wall), the same step costs (5 and 7) and the same rule for diagonals.

| | `navgrid` | `crowd` |
| --- | --- | --- |
| Runs on | the CPU, in the step of the game | the GPU |
| Same bits on every machine | yes | the field yes, the agents not |
| The game reads positions | yes: the units are its entities | a count only, with latency |
| Goals in use | as many as the slots, each field over several steps | 1 to 4 goal sets, all in each step |
| Units | as many as the game steps | 8,192 |

Take `navgrid` when the simulation needs the units (combat, lockstep, saves of single units, many goals). Take `crowd` for crowds that the game only shows, or whose rules fit a count.

## Limits

| Limit | Value |
| --- | --- |
| Grid | at most 512 x 512 cells. Larger maps need sectors, which the package does not have |
| Cost of a cell | 1 to 254, 255 is a wall |
| Memory | a `Grid`: 11 bytes a cell. Layers add 1 a cell for each layer, 2 for each with amounts, and 2 for each class: 21 for 4 layers, one with amounts, and 2 classes. A `Flows`: 5 bytes a cell for each slot, and 8 bytes a cell |
| Goals in use | the `slots` of `Flows.new`. More goals that are asked for in one step: the last ones get `Gone` until a slot is free |
| `reach` | at most 64 cells |
| A stamp that makes or removes a wall | numbers the islands again: it reads every cell |
| A new field | clears its distances first, one write a cell, outside of the limit of `work`. One call starts no more fields after `limit * 16` cells were cleared |
| Changes of the grid | a `Flows` that has not seen the last 64 starts all fields again |
| `Sight` | 1 to 8 sides, at most 4,194,304 cells, 3 bytes a cell. `publish` and `fade` read every cell |
| Movement | one field for all sizes of units. No several floors, moving walls or hexagons |
| Loading a save | `Flows.restored` computes each complete field at once: about the time of one full field for each slot in use |

## Determinism

Fields, islands and the answers of `way` are integers and unit vectors from a table, so they have the same bits on every target (`tests/navgrid`, x64 and wasm32). The result does not depend on the limits of `work`, only the step in which a field is complete. `Grid.open` and the cell of a point use `F32` arithmetic of the basic operations, which is the same on all targets. `Sight` picks its cells with `+`, `-`, `*`, `/` and `sqrt` of `F32`, and its cells are equal on x64 and wasm32 too.
