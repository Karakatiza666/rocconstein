# core

The simulation core of a game: entity stores, a step of fixed length made of named phases, events, cues for sound and effects, rollback, and the latency rules for answers that come later (`Late`).

| Module | Use |
| --- | --- |
| `Game` | the spec of a game, `World` for handlers, one turn (`step`), one step without a clock (`one`) |
| `Store` | entities of one type with stable ids, changed in place |
| `Out` | what the step of an entity can emit: events and cues |
| `Events` | the queue of events that a `Game.on` phase handles |
| `Cues` | what a step tells sound, particles, the HUD and rumble. Each cue goes out once, also after a rollback |
| `Rewind` | the worlds of the last steps, to go back and run steps again |
| `Timer` | a step of the future, for an entity |
| `Near` | the entities near a point, without physics. `Near.within` for a world with edges |
| `Late` | the latency rules for answers of a worker or the GPU |
| `Hash` | a hash of values with the same bits on every target, to compare worlds. Not for secrets |

## Neighbors

`Near.new` hashes its cells, for a world with no edges. `Near.within` has a grid over the ground of a world with edges (x and y of `fill`, x and z of `fill3`). Its queries are several times faster, and each entity can have a mark, such as its side:

```roc
near = Near.within({ cell: 2, x: 0, z: 0, width: 256, height: 256, room: 10000 })
near2 = near.fill_marked3(units, |u| u.side)
near2.fold3({ x, y: 0, z, r: 1.5 }, 0, |sum, id, d| ..)         # as `Near.fold3`, of all marks
near2.nearest3({ x, y: 0, z, r: 24, marks: enemies }, |id| True) # Ok({ id, distance, x, y, z }) or Err(None)
near2.first3({ x, z, dx, dz, far: 40, r: 0.4, marks: enemies })  # the first one on a straight way, such as that of a bullet
near2.any3({ x, y: 0, z, r: 8, marks: enemies })                 # stops at the first one
near2.push3({ x, z, r: 1, marks: Near.all_marks, self: id })     # away from the others
```

## Changing stores

| Need | Write |
| --- | --- |
| Change each entity | the phase `Game.each` |
| Change each entity, and emit | the phase `Game.each_out` |
| Change one entity | `g.update(rocks, id, f)` |
| Change all of one store in a handler | `g.over(rocks, \|s\| s.each({}, f))` |
| Change store A by what is in store B | `g.over_with(a, \|w\| w.b, \|a1, b1\| b1.fold(a1, f))` |
| Change several stores in one go, for each item of a list | a lens that gives them as one record, and a `fold` in `g.over` (below) |
| Spawn, and keep the id | `g.ask(rocks, \|s\| s.spawn(rock))` |

A lens can give several stores as one part. Then one function changes them together:

```roc
stores_of : Game.Lens(World, { a : Store(Man), b : Store(Seat) }, r, c)
stores_of = |w, r, f| {
	(part, c) = f({ a: w.a, b: w.b }, r)
	({ ..w, a: part.a, b: part.b }, c)
}

seated = |g, ids|
	g.over(stores_of, |{ a, b }| {
		(a1, b1) = ids.fold((a, b), |(men, seats), id| sit(men, seats, id))
		{ a: a1, b: b1 }
	})
```

This copies nothing (`tests/copies/cases/core`, the case `handlers`). A `for` that keeps the stores in `var` can copy
them once in each step, on `nightly-2026-12-28`. A `fold` did not copy in any of the forms that were measured.

Two rules keep a step free of allocations:

- Do not fold over a store with the world as the start value. `g.read(|w| w.b).fold(g, ..)` copies the store that the fold changes.
- Make `Game.sent(state)` the last use of the state in a frame. A later use of the old state copies the cues.

## Limits

| Limit | Value |
| --- | --- |
| Steps in one turn | `max_steps` of the spec. Whole steps above it are dropped |
| Events in one `on` phase | 4 for each event that waits at its start, and 64 more. The rest waits for the next step |
| Cues | `room` of the spec, for the cues of a frame and of the `window` steps before it. A cue without room is dropped (`Cues.dropped`) |
| Rollback | at most `cues.window` steps for the cues, and the rows of `Rewind` for the world |
| Store size | `with_capacity` gives the room at the start. A store that grows past it allocates |
| Movement in one step | none. `store.jumps(200)`: an entity that moves more than 200 along an axis in one step, such as one that comes in again at the other edge, is drawn at its new place and not on the way |
| `Near` | a search over more cells than there are entities looks at all entities |
| `Near.within` | at most 4,194,304 cells. Each `fill` clears a number for every cell. Entities outside of the grid go to the cells of the edge. Marks are 0 to 31 |
| `Late` answers | `k` (or `max`) is 1 or more, and `k + 2 + max_steps` is at most 127 |
| Lost answers | a stall of more than `stall_frames` vsync turns gives `Lost` |

## Load

`Game.load` puts the world, the events and the tick of a save into a game. The cues of the old game stop, and `Rewind.back` gives `Gone` for the steps from before.

## Determinism

Steps have a fixed length, so the same input per step gives the same world. `core` does no IO.
