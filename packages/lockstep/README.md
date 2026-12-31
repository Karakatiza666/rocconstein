# lockstep

A match in lockstep: each machine runs the whole simulation, and only the orders of the players go over the network. For strategy games, colonies and all games with many units and few orders. The bandwidth grows with the orders and not with the units.

```roc
# A part of the world record. Count `rules` up with each change of the rules.
line = Lockstep.new({ rules: 1, step_ns: 50000000, turn: 1, every: 20 })

# The first phase of the game. `act` gets each order in the same step on all machines.
phases: [Lockstep.phase("orders", at_line, { act: obey, prints }), ..]

obey = |g, seat, said|
	match said {
		Order(Go({ first, count, x, y })) if on_map(x, y) => ..      # only units of `seat`
		Order(_) => g
		Left => ..                                                   # the army of this seat, as the game decides
	}

prints = |w, p| p.store("units", w.units, |h, u| h.f32(u.x).f32(u.z).u32(u.hp)).value("gold", |h| h.u32(w.gold))
```

```roc
# The lobby is that of `net.Room`. When the match starts, make the same world on each machine:
match line.room().started() {
	Ok({ bytes, players, .. }) => k.play(spec, world_of(bytes, players, line.begin()))     # `k`: the `Kit`
	Err(NotStarted) => ..
}

line.give(Go({ first, count, x, y }))      # the player gives an order
line.look()                                # what the page shows
```

`examples/herd` is a whole game with a lobby, a match, a replay and the computer as the other player.

## From one player to several, with `Kit`

A game with `Kit` needs five lines, and one in the app:

```roc
W : { .., line : Lockstep(Order) }                                                     # 1. in the world
phases: [Lockstep.phase("orders", at_line, { act: obey, prints }), ..]                 # 2. before the other phases
net: RoccoNet.part({ room: |w| w.line.room(), over_room: |w, f| { ..w, line: w.line.over_room(f) }, frame: |w, now| { line = w.line.frame(now); ({ ..w, line }, line.drive()) } }),   # 3. in the spec
Ok({ bytes, players, .. }) => k.play(spec, world_of(bytes, players, w.line.begin()))   # 4. in `control`: `w.line.room().started()`
w.line.give(order)                                                                     # 5. in place of the change of the world
Kit.online!(ctx, spec, at_kit, { url: |m| m.relay, open!: |io, url| WebSocket.connect!(io, { url: url }) })   # in `init!` of the app
```

The computer players stay phases of the game: each machine runs them and gets the same orders.

## Answer the player at once

An order has to reach the other machines before it runs. With turns of 50 ms it runs about 130 ms after it was given in a home network. On a longer line it runs about 150 ms after the longest time that a message needs from player to player. The player must not feel that. When you call `give`, also show it: a mark at the place, a sound, a selected unit that turns its head. These differ on each machine, so no rule may read them. Give the world a type variable for them, and the compiler refuses such a rule:

```roc
World(v) : { units : Store(Unit), line : Lockstep(Order), view : v }

# `view` of `Kit.Spec`, once in each frame
see = |w, _, eye| ..   # a click: line.give(Go(place)), and a mark at the place in w.view
```

`examples/herd` does this with a mark, a sound and sheep that turn their heads.

`look().delay_ms` says how long an order of this player waits. A match with no other player has the delay of one turn.

## What must be the same

A phase of the match reads nothing that belongs to one machine: no camera, no selection, no `me`, no clock, no random number that does not come from the world. All packages of this repository that say "the same bits" in `Determinism` can run in it.

When two machines differ all the same, the match stops at one step on all machines, and `look().split` gives a `Report`: the step, the part of the world, up to 8 entities and the hash of each seat. `Split.tell` makes a text of it. `replay_bytes` gives the orders up to there, so you can run the step again and look.

## Who is late, lost or gone

| What happens | What the others see | What the match does |
| --- | --- | --- |
| a slow line | `Late(ms)` after 1 s | waits. The delay grows when it stays slow, and shrinks after about 10 s of a good line. Each player has a delay of their own |
| a line that broke | `Away(ms)` | waits 30 s. The machine connects again and gets what it missed |
| the player leaves, or does not come back | `Gone` | goes on. `act` gets `Left` once |
| a machine stands still, such as a hidden browser tab | `Late(ms)` | after 30 s more than half of the others vote it out |
| the own line is gone for good | stage `Over(LineLost)` | `go_alone` plays on without the others |

`pause(True)` stops the match for all in the same step, and each player can end the pause.

## Alone and replays

- `Room.solo` starts a match with no other player. `at_speed(300)` then runs it three times as fast. The machine must be able to: `max_steps` of the spec limits the steps of a frame.
- `replay_bytes` gives the replay at any time, also for a match that runs. `replay` opens one. `at_speed` and `pause` work, and `jump(turn)` runs ahead without pictures, 40 steps in a frame. To go back, open the replay again and jump.
- A replay runs only with the rules that made it. It has the hashes of the match and stops when the world differs, so it is also a test: keep some and run them after a change that must not change the rules.

## A save of a match, played on alone

A game whose line waits does not step: `Game.one` and `Game.step` give it back with the same tick, and `Game.held` is true. The line says why: `line.look().stage` is not `Playing` (`Off` for a line that is in no room, such as that of a loaded save), or a seat in `line.look().seats` is `Late` or `Away`. After a match that was saved, for example when the others left, give the loaded world a line of its own:

```roc
own = Lockstep.new(conf)
	.over_room(|r| r.solo_value({ name: "Ana", pick: 0, seat: 1 }, setup))  # her seat of the match
	.begin()
game = Save.read_game(sections, Game.start(spec, world(setup, own)), bytes)?
```

The seats of the others are empty from the start, so `act` gets no `Left` for them: give their armies to the computer yourself. During a match, `go_alone` does all of this.

## Limits

| Limit | Value |
| --- | --- |
| Players | 8. A world of 1,000 units and 4 players needs 0.6 to 2 kB/s up and 2 to 8 kB/s down |
| Orders of a seat | 64 or 8,000 bytes in a turn. The rest goes with the next turn. One order is at most 8,000 bytes |
| Delay | 1 to 20 turns ahead. A turn of about 50 ms is a good length: a shorter one costs more messages, and a longer one makes each order wait |
| A slow machine | all wait for it |
| Joining a match that runs | not possible |
| Speed | 25 to 800 %, only alone or in a replay |
| Cheating | a changed machine can see the whole map. It cannot change the world of the others: the match stops |
| A seat that lies about its hash | can stop the match, as leaving can |
| Replays | no way back but from the start |

## Determinism

The orders of a turn run in the order of the seats and in the order in which each player gave them. The steps of a match, a replay and all its machines give the same hashes on x64 and wasm32 (`tests/lockstep`).
