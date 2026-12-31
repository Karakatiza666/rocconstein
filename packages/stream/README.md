# stream

The cells of a large world: which of them exist, when they take effect in the simulation, and where their bytes are. A cell that arrives late holds the game. It never changes a result.

| Module | Use |
| --- | --- |
| `Grid` | the names of cells (`Grid.Cell`), their keys, and offsets that are exact far from the origin |
| `Zone` | the cells where the simulation runs. It is simulation state, and a phase of a `core.Game` |
| `Cells` | the cache of the bytes of cells, filled by maker services or by loads. It is not simulation state |
| `Land` | the index of a world in files, which the plugin `assets` bakes: which cells have land, and where the bytes of a cell are |
| `Lane` | a maker of the bytes of cells, and the layout of those bytes |

## Use

```roc
# The world record holds the zone and the focus points. What the frame lends holds the cache.
phases: [
	Zone.phase("cells", zone_lens, |w| w.zone, |w| w.spots, |x, cell| x.cells.here(cell), |change| Ground(change)),
	..
]

# In `init!`, not at the top level.
zone = Zone.new({ edge: 32, radius: 64, keep: 16, delay: 12, per_step: 4, window: 16 })
cells = Cells.new({ dims: Flat, edge: 32, radii: [96, 192, 384], keep: 1, capacity: 512, in_flight: 8, data_bytes: 4356, solid_bytes: 0, lanes, only: All })?

# Each turn: answers in, jobs out, then the steps.
(cells1, pen1) = cells.look(camera.eye, zone, now_ns).take(input.mail, pen, upload)
(cells2, pen2) = cells1.ask(pen1, seed)

# The maker service: the step of `Worker.service`.
lane = Lane.new(scratch, make_tile)
(lane1, answer) = lane.step(message)
```

With no worker services, `lanes` is `[]`. The app calls `cells.next()`, runs a `Lane` or fetches a file, and gives the bytes to `cells.deliver(stamp, bytes)`. A load task waits for `cells.has_next()` with `io.when!`, and a turn in which it is true sets a bit of `Frame.Out.changed`, because only a write or a refresh wakes the task. `Kit.land` of roc-boink does this for the files of a `Land`.

When the host reports that a service was lost, call `cells.lost(port)`. The other lanes make its cells. `cells.ports(lanes)` sets all ports.

## The contract

The same inputs in each step give the same world at each step, for every order and time of arrival, on the conditions below.

The engine does this:

- `Zone` depends only on the focus points of past steps. Their order in the list does not matter.
- A wanted cell gets the step at which it enters: `delay` steps later, or more when `per_step` cells wait for that step. Nearer cells enter first.
- In one step, all `Leave` come before all `Enter`, and each group is in the order of the keys.
- A step runs only when the cache has the bytes of every cell that is in effect in it. That includes the live cells, so a world that was loaded or rolled back waits for them.
- A failed load holds the step (`Retry`) or counts as an empty cell (`Missing`). `Retry` asks again after 0.5, 1, 2 and 4 s, then every 4 s. `Cells.trouble` tells the game, to show a message.
- A damaged answer, an answer for another cell and a lost answer are `Retry` failures. An answer to an old stamp is dropped.
- `restart` drops every cell and every load in flight. It does not use a stamp twice, and a lane writes the seed of the job into its answer. So no answer of the old world reaches the new one. A new `Cells` on the same services also refuses the answers of another seed. With no services, use `restart` and not a new `Cells`: a new one counts its stamps from 1, so a load that runs on from before could name one of them.

The game does this:

- A step reads the cache (`word`, `data`, `solid`) only for a cell that the zone says is live (`Zone.live`, `Zone.live_at`). The handler of `Leave` can still read the cell. A cell that is not live can be `Pending` on one peer and here on another.
- A maker is a pure function of its job. It reads no clock and no other cell, and it uses `math` for functions such as `sin`.
- `Missing` and `only` come from the pack index, which is equal on all peers. A network error is always `Retry`.
- The zone is part of what `Rewind` keeps: the copy function of the game calls `zone.copy_from`.
- A save keeps `zone.saved()`, and a load calls `zone.restore` with it on the zone of the game. `packages/save` shows both.
- A new game or a loaded save calls `cells.restart(seed)` and keeps the cache and its lanes. `ask` with another seed does the same. With no worker services, nothing else tells the cache the seed, so call `restart`.
- `cells.renew(seed)` before `ask` keeps the world and changes its look: snow, a season, a new road. Each cell stays in the picture until its new answer is here, and `here` stays true for it. The bytes of a cell change in the turn of its answer, which is another one on each peer. So the seed may change only what no step reads.
- `cells.renew_in(boxes, margin)` asks only the cells again that meet a box in metres, under the same rule. `margin` is the share of its edge that a cell reads outside of itself.

## What stands in a cell

Trees, houses and spawn points of a level come into the game with the event `Enter` of their cell, and leave with `Leave`. The step in which they come is equal on all peers.

```roc
Ground(Enter(cell)) => places.keep_if(|p| Grid.cell_at(edge, 0, { ..p, y: 0 }) == cell).fold(g, |g1, p| g1.spawn3(houses, House.new(p)))
```

`places` is a constant, or a file of the first pack. The game keeps the places of the whole world in memory, but only the entities of the live cells. The cells of a `Flat` world have `y` 0, so the example leaves out the height of the place.

## The bytes of a cell

A maker fills three sections. `Cells` keeps `data` and `solid` in a slot of `data_bytes + solid_bytes`. It does not keep `mesh`: `take` gives its place in the mail, so that the app can copy it from the mail into a `WriteBuffer` record. After `deliver`, `Lane.sections` gives its place in the file.

| Section | For |
| --- | --- |
| `data` | the game: heights, authored spawns |
| `mesh` | the GPU: vertices |
| `solid` | the collider |

A file of an authored cell has the layout of an answer of a lane (see `Lane.roc`).

## Levels of detail

`radii` gives the draw radius of each level, level 0 first. A cell of level `l` has the edge `edge * 2^l`. Coarse cells load first. `fold_shown` gives the cells to draw: a coarse cell stays until its children cover it, so the view has no holes once the coarsest level is here. The zone uses level 0 only.

With `only`, list the parent of every listed cell, up to the top level. Without a parent in the list, the view can have a hole while its children load.

## Limits

| Limit | Value |
| --- | --- |
| Cells to each side of the origin | 524,288 of level 0 |
| Levels | 16 |
| `capacity` | at least what `radii` can need, plus the cells of the zone that are outside the camera radius. `new` checks the first part. `look` crashes when the zone alone does not fit |
| Cells that the zone left | kept for `window` steps, unless the zone needs their slots. Make `window` the deepest rollback plus `max_steps` |
| `in_flight` | at most 8 for each lane |
| `per_step` | above the number of cells that the focus points reach in a step, or the zone falls behind them |
| `keep` of `Cells` | 1 or more, so that a walk to and fro over a border of level 0 loads nothing again |
| `Zone` | a flat world, `y` is 0. It holds room for the cells of four focus points that are apart, and allocates when it grows past it |

## Allocation

A turn allocates nothing, with arrivals, failures and cells that enter and leave (`tests/copies/cases/stream`, x86_64 and wasm32). Give `data` and `solid` a list with room, and keep it.

## Determinism

The simulation sees only `Zone`, which depends on the focus points of past steps, and the bytes of the cells that are in effect. Both are the same on every peer for the same inputs and makers. When a load arrives changes only how long the game waits. The section "The contract" has the conditions.
