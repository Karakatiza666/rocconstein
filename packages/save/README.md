# save

The state of a game as bytes, and back. `Save` writes a list of named sections, one for each part of the world record, and reads them again. The values are MessagePack (the package roc-msgpack). The package imports no host: the bytes go to `Saves.write!` of roc-boink. A browser may remove stored data unless the game calls `ctx.durable_storage!`.

## Use

```roc
# A function, because a list of sections is made where it is used.
sections = |_| [
	Save.store("rocks", 1024, rocks),        # a store and its ids. `store3` for 3D
	Save.value("score", score),              # one value of the world record
	Save.value("seed", seed),
	Save.physics("sim", sim_of),             # the state of a physics world (see below)
	Save.part(                               # a part with its own form or check
		"zone",
		|w| w.zone.saved(),
		|w, kept| w.zone.restore(kept).map_ok(|zone| { ..w, zone }).map_err(|_| Bad("zone")),
	),
]

bytes = Save.write_game(sections({}), state)          # sections, events that wait, tick
match Save.read_game(sections({}), new_state, bytes) {   # the running state with a new world
	Ok(loaded) => ..
	Err(NotASave) => ..
	Err(Damaged(why)) => ..                           # `why` is for a log
}
```

`Save.write` and `Save.read` do the same for a world record without a game state.

A type in a file declares `encoder_for : _` and `parser_for : _`. An entity has both, and so does each type that it holds under its own name. `Store.Id` and `Timer` have them.

## What the reader promises

- It gives the new world or an error. It never changes a part of the world.
- A file is refused when it is cut or changed (a checksum), and when a length, count, tick or id table is out of range. A file that was made to do harm, with a correct checksum, gets the same checks.
- It does not check the values of your types. A position of 1e38 or a NaN loads. Check in `Save.part` what your game cannot stand.
- A list, set or dict inside a value has at most 65,536 items, and values are nested at most 64 deep. The writer crashes on a value past that. Stores and events have no such limit.

## Old and new files

| Change of the game | An old file |
| --- | --- |
| A new field `mood ?: U8` in a type | loads. Read it with `r.?mood ?? 0` |
| A field removed | loads. The field is skipped |
| A new field that is not optional, or a new type of a field | is refused |
| A new section | loads. The part stays as it is in the world that you give to `read` |
| A section removed | loads. It is skipped |
| A new tag in a tag union | loads |

A section that is missing leaves its part unchanged, so give `read` the world of a new game, not the one that is running, if a part must not stay.

## What a load does not restore

| Not restored | What to do |
| --- | --- |
| The physics world: contacts, sleeping bodies, impulses of the solver, joints | Add a `Save.physics` section and `checkpoint` the `Sim` before the write. Without it, or for a world that cannot take it, `Reload.game` of `game` starts from a new world and the first step makes a body for each entity |
| Velocities that only the physics world had | A `Body` of `game` keeps `at`, `v` and `spin`. Without it, keep the velocity in the entity |
| `Mirror`, `Owners`, `Replay` of `game` | `Reload.game` takes them from the new world |
| `Rewind` | Keep it. It gives no step from before the load |
| Cues | Not saved. The cues that the old game sent stop (see below) |
| The cache of `stream` | Call `Cells.restart(seed)`. Save the seed as a value |
| The camera, the HUD, sounds that play, anything outside the world record | Make it from the world |

A pile of bodies at rest stays at rest or settles for some steps. A pile that moves goes on with its velocities only.

Do not put a raw `Phys.Body` or joint handle in a saved type: without the state of the physics world it names a body of the old world. A `Body` of `game` can be saved: its handle counts only after a load that resumed the `Sim`.

`read_game` loads by `Game.load`: each cue that the old game sent gets a `Stop` in the next frame, and `Rewind` gives no step from before the load. A cue older than `cues.window` steps is no longer in the list, so stop long sounds that the game started itself.

A game with a physics world loads with `Reload.game` of `game`. Its README says how a save holds the state of the physics world and what differs without it.

## Which part differs

For a test of a load, or of two machines that have the sections:

```roc
match Save.difference(sections({}), world, loaded) {
	Same => ..
	Differs({ part, piece }) => ..     # the section, and in a store the entity in its order
}
```

It writes both worlds in pieces and stops at the first that differs.

## Large worlds

Measured with `--opt=speed` on wasm32 in Node, on a desktop machine, with entities of 9 fields (about 100 bytes each in the file):

| | 1,000 entities | 10,000 entities |
| --- | --- | --- |
| `write` in one call | 1.2 ms | 13 ms, at most 19 ms |
| `read` | 1.7 ms | 15 ms, at most 25 ms |
| `more(1000)` of a writer | 0.4 ms | 0.7 ms |
| `more(250)` of a writer | 0.15 ms | 0.16 ms |

A write of 10,000 entities in one call drops a frame, and more on a phone. Spread it over frames with a writer:

```roc
writer = Save.start_game(sections({}), state)    # in the model
# each frame:
match writer.more(1000) {
	Busy(next) => ..                              # keep it for the next frame
	Done(bytes) => ..                             # store them
}
```

The writer holds the world as it was at `start`, so the steps after it do not change the file. The first change of each list of the world record after `start` copies that list once, also a list that is not saved. The first step after `start`, with a store of 10,000 entities of about 50 bytes, takes 0.1 ms on average and at most 0.5 ms (the same machine). A world record that holds a large physics world copies that too, which is not measured. A piece is one entity, one value, or 256 bytes of the checksum at the end.

A read has no such split: load behind a loading screen.

## The format

`RSAV`, a version byte, the sections, and the FNV-1a of all bytes before it (4 bytes). A section is the length of its name (1 byte), the name, the length of its payload (4 bytes) and the payload. Numbers are little-endian. `.tick` and `.events` are the sections of a game state. A store is the number of entities, one MessagePack value for each, and the tables of the ids as lists of U32.

## Limits

| Limit | Value |
| --- | --- |
| Items of a list, set or dict inside a value | 65,536 |
| Depth of values inside values | 64 |
| Stores and events | no limit of their own |
| Time of `write` | measured above. Use a writer for a world that does not fit in a frame |
| Physics | a `physics` section needs a backend that can give its state after `checkpoint` |

## Determinism

The writer reads no clock and no random number. A file that is read and written again has the same bytes, and a writer of `start` gives the bytes of `write`. A dict or a set keeps the order of its insertions, so two that are equal can give different bytes.
