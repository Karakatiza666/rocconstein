# snapshots

A match that one machine runs. The player who makes the room is the owner: only that machine runs the rules. The others send what their player does and get states of the world, 20 in a second. A state has only what its player may see. Players join and leave while the match runs.

`examples/prophunt3d` is a whole game with it, and `docs/design/multiplayer-design.md` says when to take `lockstep` instead.

```roc
line = Snapshots.new({ rules: 1, step_ns: 16_666_667, every: 3, behind_ms: 100, back_ms: 500, most: 1200 })

phases: [
	Snapshots.phase("line", at_line, {
		pad: |w, input| ..,                       # what this player does in this step
		write: |row, pad| row.real(pad.x, 100),   # a pad as whole numbers, and back
		read: |cells| ..,
		act: |g, seat, said| ..,                  # the rules: Came(player), Pad({ pad, ago }) and Left
		shows: |w, seat, draft| ..,               # what this seat may see
		apply: |w, seen| ..,                      # what the player sees goes into the world
		mine: |w, seen| ..,                       # the own figure, as the owner has it
		own: |w, pad| ..,                         # the own figure moves, as `act` does it
	}),
	..                                            # the other rules: only where `line.is_owner()`
]
```

```
 a player                                  the owner
 pad -> own (the figure moves at once)
     -- pads, 20 messages a second -->     act (one pad in a step), the rules
     <-- a state for this seat, 20/s --    shows
 mine, then own for the pads after it
 apply (all others, 100 ms late)
```

| Module | Use |
| --- | --- |
| `Snapshots` | the line of a player: the room, the phase, and what the page shows (`look`) |
| `Draft` | what `shows` fills: `store` for the entities that the seat sees, `value` for one row |
| `Seen` | what `apply` and `mine` read: `store`, `store3` and `value`, in the order of `shows` |
| `Row`, `Cells` | write and read the numbers of a thing: `real`, `num`, `flag`, `exact`, `pose`, `pose3` |
| `Sheet` | the tables of a state and the bytes of what changed |

The lobby is that of `net`: `line.over_room(|r| r.enter(..))`, and the owner calls `room.start(..)`. `Snapshots.begin` gives the line for the world of the match. Alone, `Room.solo` makes the player the owner, and the same code runs without a line.

## What a player can know

- Only what `shows` writes for a seat goes to it, and nobody else gets those bytes. Write each thing through a rule of sight.
- A thing has a number that only this seat knows. The number is new each time that the thing comes into view, and the order of new things follows from a secret of the owner. So a number does not say what a thing was before.
- What differs in the numbers of two things tells them apart, also when no player sees it. Round what a program could compare: `examples/prophunt3d` sends the height of a crate in steps of 2.5 cm, because the physics gives a real crate another height than a player's one.
- The owner sees the whole world, because it runs there. For strangers who play for points, use a machine that no player has.

## The rules get bytes from other machines

- `act` gets numbers of any value. Limit the speed of a figure in the function that moves it, and use the same function in `own`.
- A player runs as many pads as the time of the owner has steps, and 250 ms more for a line that is not steady. More pads do not make a figure faster.
- `ago` says how many steps before this one the player saw the world. Look up where the things were then, and judge a shot by that. It is at most `back_ms`.
- Broken bytes change nothing, and the match goes on.

## Numbers

| What | Value |
| --- | --- |
| Players | 16 |
| A state | what changed since the last state that the seat confirmed. A number that did not change costs 1 bit in a row that did, and a row that did not change nothing |
| `most` | the most bytes of rows in one state. More rows wait for the next states, in turns |
| A row | 32 numbers of 32 bits |
| Pads | each one is in 4 messages, so a lost message loses none |
| The others | 100 ms and one way late. The time grows by a step for each late state, up to 500 ms, and shrinks again when no state is late |

## Limits

| Limit | Value |
| --- | --- |
| The owner leaves | the match is over for all (`Over(OwnerLeft)`) |
| A pause, the hash of a world, a replay | only in `lockstep` |
| A lost packet | the line is a `WebSocket`, which gives its bytes in order. The states stop until the packet comes again: the others stand for a moment, and the own figure goes on |
| The owner without a window | not possible yet. The owner is a player |

## Determinism

The match needs none. Only the owner runs the rules, and the others show its numbers. The own figure is right at once when `own` and `act` move it with the same function. When they differ, the next state corrects it.
