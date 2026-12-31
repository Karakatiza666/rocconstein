# net

What games with several players share: a room with seats, lost lines that come back, messages in one order, a clock for the delay, the hashes of a world and the bytes of a replay. How the machines agree about the game is the matter of another package: `lockstep` or `snapshots`. `docs/design/multiplayer-design.md` says which kinds there are and how to choose.

```roc
room = Room.new({ rules: 7 }).enter({ room: "tea", how: Make(4) }, { name: "Ana", ready: False, pick: 2 })

# In each frame, with the time and what the host brought.
(room2, news) = room.hear(now_ns)

# The first seat starts the match for all.
room3 = room2.start([map, seed]) ?? room2

# On each machine, when the match starts:
match room3.started() {
	Ok({ bytes, players, me }) => ..
	Err(NotStarted) => lobby(room3.look())
}
```

A game on `Kit` of `roc-boink/rocco` gives its spec the field `net` and calls `Kit.online!`, which brings the bytes. A game of one player starts with `Room.solo`, needs no relay and uses the same code. With `seat` in its record, the player keeps the seat that he had in a saved match.

A start of a type needs no bytes by hand. `lockstep` and the others give the room with `line.room()` and `line.over_room(..)`:

```roc
room3 = room2.start_value({ map: "meadow", seed: 7, nations: [1, 2] }) ?? room2
match room3.started_value() {
	Ok({ value, players, me }) => ..      # also for who joined later, and in a replay
	Err(BadStart) => ..                   # bytes of another type: they come from another machine
	Err(NotStarted) => lobby(room3.look())
}
```

| Module | Use |
| --- | --- |
| `Room` | the players before and during a match, and what they say, in one order |
| `Clock` | how many turns ahead a seat speaks, and how fast its clock runs |
| `Prints`, `Split` | hashes by entity, and the search for the entity that differs between two machines |
| `Record` | the bytes of a replay |
| `Relay` | the bytes between a seat and the relay (`relay/` of this repository) |
| `Reader` | reads bytes that can come from anywhere |
| `FakeRelay` | a relay for tests, with delay, jitter, loss and messages that overtake each other |

## What a player sees

`Room.look` gives each seat with its state, for the page:

| State | Meaning |
| --- | --- |
| `Here` | the line stands |
| `Away(ms)` | the line is lost for so long. The seat is kept for 30 s, and the machine connects again on its own |
| `Gone` | the seat left the match |

`same_rules: False` marks a player with another build before the match starts. `start` then gives `OtherRules`.

## A room with an owner

`Room.with_owner` makes a room for a kind in which one machine runs the match. The player who made the room is its owner.

| Part | What it does |
| --- | --- |
| `whisper(seat, bytes)` | a word that only this seat gets. The owner can say one to each seat, and the others to the owner |
| `Whispered` | the word at the other side. It can be lost, because the next one for the same seat replaces it |
| `Came(seat)` | a player joined the match that runs, and got the bytes of `start` |
| `Left(seat)` | the seat is free, and another player can take it |
| `Over(OwnerLeft)` | the owner left, and the match is over for all |

## Bytes from other machines

- A message that is cut, too long or of no known kind is dropped. It never stops the game.
- All seats read the same messages in the same order. So all of them drop the same ones, and agree about who is in the match.
- The relay says who sent a message. A seat cannot speak for another one.
- The values inside belong to the game. Check that a number is finite, that a place is on the map and that a unit belongs to the seat.

## A new kind of multiplayer

Keep a `Room` in your type, call `hear` once in each frame, and send with `say`. The first byte of a payload is 16 or more. Who carries the bytes knows only the `Room`, so your type runs over each connection. A part that no second kind can use belongs into the package of the kind, not here.

## Limits

| Limit | Value |
| --- | --- |
| Seats | 8 in a room, 16 in a room with an owner |
| One message | 16,000 bytes. The bytes of `start` at most 8,000 |
| Names | 32 bytes for a room and for a player. A room has no password, so take a name that nobody guesses |
| Joining a match that runs | only in a room with an owner |
| Messages that came too early | 256 wait. More are dropped, and the line then has to come back |
| `Prints` | 32 parts. A part that you leave out can differ with no message |
| What a player can read | all that `say` says in the room, and only the own words of `whisper` |

## Determinism

`Room`, `Split` and `Record` use whole numbers only. The hashes are those of `core.Hash`, the same on x64 and wasm32. `Clock` measures the time of one machine: what it gives may change the delay and the speed, and never the rules of the game.
