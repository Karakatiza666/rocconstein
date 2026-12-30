# terrain

The ground of a streamed world: height tiles in the cells of `stream`, drawn into a `stage` and matched by a collider of `phys`.

## Use

```roc
conf = { edge: 32, slots: 512, materials: [{ colour: 0xFF3A8A4A, rough: 0.95 }, { colour: 0xFFB8B8B8, rough: 0.7 }] }

# The maker, in a worker service or inline. `height` and `material` are pure functions of
# the seed and of integer sample positions.
lane = Lane.new(Terrain.scratch, Terrain.tile({ edge: 32, height, material }))

# The cache: the same edge, and no more cells than the tiles have slots.
cells = Cells.new({ dims: Flat, edge: 32, radii: [96, 192, 384], keep: 1, capacity: 512, in_flight: 8, data_bytes: Terrain.data_bytes, solid_bytes: 0, lanes, only: All })?

# In a load task, and then in the model. Call `install` before the first `ask`.
made = RoccoGpu.make!(gpu, Terrain.kit(config, conf))?
terrain1 = Terrain.new(conf).install(made, parts)

# Each turn: answers in, with their vertices into the buffer.
(cells1, stage1) = cells.look(camera.eye, zone, now_ns).take(input.mail, stage, |s, piece, mail| terrain.upload(s, piece, mail))

# Each turn with a picture, after `begin`.
(terrain2, stage2) = terrain1.draw(stage1, cells1)

# The simulation: the world record has a `Ground`, and a phase behind that of the zone gives each
# live cell its body. The config of the `Sim` has `geometry_cap` for them.
Ground.phase("ground", ground_lens, sim_lens, |w| w.zone, |x| x.cache.cells)
```

A game on `Kit` of roc-boink does all this with the field `stream` of its spec and `Show.terrain`. `examples/trek` is such a game. `Show.height_at` gives a camera the height of the ground, and says when the ground is not loaded there.

With no worker services, `cells.next()` names a cell and its slot. Run the lane, give the answer to `cells.deliver`, and call `terrain.upload_answer(stage, slot, answer)`.

## Shape

| Item | Value |
| --- | --- |
| Tile | 33 x 33 samples of one cell. Level `l` has a sample every `edge * 2^l / 32` |
| Sample names | integers in steps of level 0 from the origin, so shared samples are equal at all levels |
| Triangles | each square is split from (i + 1, k) to (i, k + 1), as the height collider of `phys` |
| `data` section | 4,364 bytes: 1,089 heights (`F32`, x first), the lowest and the highest |
| `mesh` section | 19,536 bytes: 1,089 vertices and 132 skirt vertices of 16 bytes |
| Vertex | grid place, skirt flag and material in one word, height, and the slopes at the spacing of its level and of the next coarser one |
| Index buffer | one for all tiles: 6,144 indices of the grid, 768 of the skirt |
| Instance | 16 bytes: the sample of the corner, slot, level, and what the neighbours are |
| Draws | one for all tiles in the picture, and one in each shadow cascade, which also has the tiles out of the picture that are near enough to cast into it |

A file of an authored cell has the layout of an answer of the lane (`stream/Lane.roc`), with these two sections.

## A land from files

The plugin `assets` makes the cells from height pictures (option `lands`), and `Kit.land` of roc-boink loads them by distance. The heights in a file are rounded. The bound of the error is an option of the bake. The host decodes a cell into the two sections above, so the picture, the collider and `height_at` have the same heights. Samples on the edges of cells are equal at all levels. The slopes for the light come from the mean of near heights, where the ground is smooth, so the rounding does not show.

## Haze

`haze: { near, far, colour }` in the config lets the ground take a colour with the distance, from `near` on and whole at `far`. Give it the colour of `Stage.Config.clear` and a `far` below the last radius of the cells: then the player sees no edge of the world. Other models take no haze, so keep them nearer than `near`.

## The ground of the simulation

`Ground` has one static body for each live cell of the zone. A cell that enters has its body in the same step, and a cell that leaves loses it.

- What lies on a cell falls when the cell leaves. The game removes such entities (`Zone.live_at`).
- `geometry_cap` is at least the cells that the zone can hold at one time, and those of the last `history` steps. A game with too little stops with a message.
- A save does not hold it. `Ground.new({})` with a new `Sim` makes the bodies of all live cells in the next step.
- Rays on the main thread (`Sim.ray_at`, `game.Chase`) do not see it, as no loaded geometry. For a camera, use `Terrain.height_at` or the height function of the game.

## Borders between levels

A vertex on an edge to a coarser tile takes its height, slope and material colour from the line between the two samples that the coarser tile has there. So both borders are the same line, and the light is the same on both sides. The draw finds the neighbours on the CPU from the tiles that `Cells.fold_shown` gives, so it works for any levels and any loading order.

A skirt hangs from each edge that has no neighbour of the same level. It fills single pixels that rounding leaves open along a border of two levels.

## Limits

| Limit | Value |
| --- | --- |
| Pictures | `Direct` and `Hdr`. For `Flat` the kit is empty and nothing is drawn |
| Slots | a cell with a slot from `slots` on is not drawn |
| Levels of neighbours | with 2 or more levels between neighbours the heights still meet, but the light can differ slightly. 5 levels and more are not joined exactly. Give each level a ring that is wider than one of its cells |
| Level of detail | a tile changes at once when its children arrive or leave. There is no blend with distance |
| Materials | 64, each a colour and a roughness |
| New GPU objects | the vertices are only on the GPU. After the objects are made anew, call `install` and then `cells.restart(seed)` |

## Allocation

A turn allocates nothing, with tiles that load, arrive and are drawn (`tests/copies/cases/terrain`, x86_64 and wasm32).

## Determinism

The bytes of a tile depend only on its cell, the seed, `edge` and the two functions, so `height` and `material` must be pure and use `math`. `collider` and `height_at` are for the simulation, under the rules of `stream`: a step reads only a cell that the zone says is live. `draw` and the uploads are output only.
