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
| `Reload` | loads a save into a running game |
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

`Reload.game` loads a save into a running game. It starts from the world of a new game, so no `Sim`, `Mirror`, `Owners`, `Replay`, wall or joint of the running game stays. The save replaces the parts that its sections name (the package `save`).

```roc
Reload.game(state, {
	fresh: |{}| new_world(seed),                          # new Sims with walls, floors and geometry
	read: |base| Save.read_game(sections({}), base, file),
	rejoin: |g| make_ropes(Bodies.embody(g, crates, sim)),  # |g| g when there is nothing to make
})
```

- The store of a save replaces the store of `fresh`. So `fresh` must not give an entity a body (`Bodies.spawn`), because the body would stay without its entity.
- Make joints between entities in `rejoin`, from what the entities hold. A joint that broke before the save comes back unless the entity records that it broke.
- Load the geometry in `fresh` in the same order as in a new game, so that a saved `Phys.Geometry` names the same shape.
- With a physics world in a worker, `fresh` takes the port of a new service.
- The config needs `out.velocities`. Without it, a body starts with the velocity of its `spec`.

### What differs from a run without the save

A load of one file always gives the same run, whatever game it is loaded into. That run is not the run that went on after the save:

| Difference | Size |
| --- | --- |
| A body starts where the last view had it. The view is behind the physics world by the latency (1 step by default), so the physics world goes back by that many steps and the game logic does not | a body that flies at 20 m/s is 0.4 m behind after 2 s |
| Contact impulses and sleeping are not saved | a stack or a hanging body moves a few cm in another way |
| Contacts that existed at the save give `Begin` again, and the events of the results that the old game had not read are lost | a sound on `Begin` plays again |
| A character on a moving platform does not get the velocity of the platform in its first step | 7 cm on a platform at 2 m/s |
| The `Sim` counts its steps from 1. `Past(n)` asks and ask ids of the old world mean nothing | |
| The input that waited for a step is dropped | |

### Replay

`contacts_noted` notes the steps of the `Sim`, so a loaded game records as a new one does. To replay a run that started with a load, load the same file again, put the note of the run into the new world, and call `Replay.play_from` with the tick of the first input.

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
