# save

The state of a game as bytes, and back. `Save` writes a list of named sections, one for each part of the world record, and reads them again. The values are MessagePack (the package roc-msgpack). The package imports no host: the bytes go to `Saves.write!` of roc-boink. A browser may remove stored data unless the game calls `ctx.durable_storage!`.

## Use

```roc
# A function, because a list of sections is made where it is used.
sections = |_| [
	Save.store("rocks", 1024, rocks),        # a store and its ids. `store3` for 3D
	Save.value("score", score),              # one value of the world record
	Save.value("seed", seed),
	Save.part(                               # a part with its own form or check
		"zone",
		|w| w.zone.saved(),
		|w, kept| w.zone.restore(kept).map_ok(|zone| { ..w, zone }).map_err(|_| Bad("zone")),
	),
]

bytes = Save.write_game(sections({}), state)          # sections, events that wait, tick
match Save.read_game(sections({}), state, bytes) {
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
| The physics world: contacts, sleeping bodies, impulses of the solver, joints | Put a new `Sim.start(config, backend)` in the world record. The next step makes a body for each entity. Make the joints, floors and walls again |
| Velocities that only the physics world had | A `Body` of `game` keeps `at`, `v` and `spin`. Without it, keep the velocity in the entity |
| `Mirror`, `Owners`, `Replay` of `game` | Make them new (`Mirror.new`, `Owners.new`, `Replay.new`) |
| `Rewind` | Make a new one. Its rows are of the game before the load |
| Cues | Not saved. The cues that the old game sent stop (see below) |
| The cache of `stream` | Call `Cells.restart(seed)`. Save the seed as a value |
| The camera, the HUD, sounds that play, anything outside the world record | Make it from the world |

A pile of bodies at rest stays at rest or settles for some steps. A pile that moves goes on with its velocities only.

Do not put a raw `Phys.Body` or joint handle in a saved type: it names a body of the old world.

`read_game` stops all cues of steps up to the loaded tick with the next frame. After the load of an older save, a cue of a step after the loaded tick stops only when the game reaches that step again. Stop long sounds at a load.

A `Sim` counts its steps from the start, and a loaded game keeps its tick. `contacts_noted` and `Replay.play` compare the two, so do not use them in a loaded game.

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

The writer holds the world as it was at `start`, so the steps after it do not change the file. The first change of each list of the world record after `start` copies that list once, also a list that is not saved. A piece is one entity, one value, or 256 bytes of the checksum at the end.

A read has no such split: load behind a loading screen.

## The format

`RSAV`, a version byte, the sections, and the FNV-1a of all bytes before it (4 bytes). A section is the length of its name (1 byte), the name, the length of its payload (4 bytes) and the payload. Numbers are little-endian. `.tick` and `.events` are the sections of a game state. A store is the number of entities, one MessagePack value for each, and the tables of the ids as lists of U32.
