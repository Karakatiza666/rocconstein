# game

Physics worlds for a game of `core`. The parts are phases for `Game.Spec`.

| Module | Use |
| --- | --- |
| `Loop` | the phases of a world: `contacts`, `seal`, and `effects` for a cosmetic world. `Loop.lend` makes what a frame gives to its steps |
| `Bodies`, `Body` | an entity holds a `Body`. `Bodies.follow` and `Bodies.drive` add it to the world, copy its pose and velocity, and remove it when the entity dies |
| `Owners` | the entity of a body, for the events of `Loop.contacts` |
| `Mirror` | proxies of the bodies of one world in another |
| `Stride` | acceleration, turning and speed of a walking character |
| `Replay` | runs a game again from its inputs, with `Game.one` |
| `Link` | the parts of a step, for a game that does not use `Loop` |

## Phases

```roc
stores: [Game.store3("crates", crates)],
phases: [
	Loop.contacts("contacts", sim, touch),
	Bodies.follow("follow crates", crates, sim),
	Game.run("rules", rules),
	Bodies.drive("drive crates", crates, sim),
	Owners.fill("owners", owners, |w| w.crates, |id, _| id),
	Loop.seal("seal", sim),
],
```

`Body.new(pose)` makes the body of a new entity, which then waits. The next `Bodies` phase adds it to the world with the `spec` of the entity.

## Errors in the phases

The game stops with a message that names the phase in these cases:

| Error | When the game stops |
| --- | --- |
| `Bodies.drive` is missing | second step with an entity |
| `Bodies.follow` is missing | second step with an entity |
| both are missing | after 64 calls of `Body.do` or `Body.walk` on one entity |
| the store is not in `stores` | the step after an entity dies |
| `Owners.fill` is missing | first call of `Owners.of` |

When both phases are missing and no entity calls `Body.do` or `Body.walk`, no message appears. The entities do not move.

## Load a save

A save has the pose and the velocity of each `Body`, but not its handle. Load into a new `Sim`. The next step adds a body for each entity. Call `Bodies.embody` when the game needs the handles before that step, e.g. for joints. The velocity comes from the save only when the config has `out.velocities`. Otherwise it comes from the `spec`.

## Limits

| Limit | Value |
| --- | --- |
| Full world | the entity waits until the world has room |
| Replay note | a view at most 3 steps old. An older or lost view is noted as 0, and a replay does not force it |
| Mirrors | a proxy lags by the latency of the home world. A full guest world skips the body and tries again in the next step |
| Cosmetic worlds | never hold a step |
| Host | no import of roc-boink. The app gives the encoder and the mail to `Loop.lend` |

## Determinism

Gameplay worlds give the results in step order. For a replay, use a `Fixed` latency, or a `Replay` note with `WhenReady`. Cosmetic worlds must not change game state.
