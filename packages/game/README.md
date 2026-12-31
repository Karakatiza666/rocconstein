# game

Physics worlds for a game of `core`. The parts are phases for `Game.Spec`.

| Module | Use |
| --- | --- |
| `Loop` | the phases of a world: `contacts`, `seal`, and `effects` for a cosmetic world. `Loop.lend` makes what a frame gives to its steps |
| `Bodies`, `Body` | an entity holds a `Body`. The phases of `Bodies` add it to the world, copy its pose and velocity, and remove it when the entity dies |
| `Owners` | the entity of a body, for the events of `Loop.contacts` |
| `Joint` | a joint that an entity keeps and a save holds |
| `Mirror` | proxies of the bodies of one world in another |
| `Stride` | acceleration, turning and speed of a walking character |
| `Chase` | a camera behind a character that walls do not hide |
| `Overhead` | a camera that looks down on the land: pan, zoom and turn, the point of the land under a pixel, and the entities in a box of the picture |
| `Replay` | runs a game again from its inputs, with `Game.one` |
| `Reload` | loads a save into a running game |
| `Link` | the parts of a step, for a game that does not use `Loop` |

## Phases

```roc
stores: [Game.store3("crates", crates)],
phases: Bodies.phases(sim, touch, [
	Bodies.pair("crates", crates, sim),      # one line for each store
], [
	Game.run("rules", rules),
]),
```

`Bodies.phases` makes this list. In a game on `Kit` that costs one allocation a turn, whatever the stores hold. Write the list yourself for more than one world, or for a phase between `drive` and `seal`:

```roc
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

An entity on a joint needs its body before the joint. `Bodies.spawn_joined` makes both:

```roc
Bodies.spawn_joined(g, lamps, sim, new_lamp(hook), { joint: |body| rope(body, hook), hold: |lamp, joint| { ..lamp, joint: Hangs(joint) } })
```

## A camera behind a character

```roc
# The world
chase: Chase.new(Chase.tuning)
# In a phase of each step
g.edit(|w| { ..w, chase: w.chase.step(w.sim, Chase.tuning, { at: head, yaw: w.yaw, pitch: w.pitch, mask: walls, dt: c.dt }) })
# In the draw
s.eye(Deep(w.chase.camera({ at: drawn_head, yaw: w.yaw, pitch: w.pitch, alpha: s.alpha() })))
```

- `Chase` casts up to five rays in the world of the bodies. Its config needs `keep: 1` or more.
- `mask` has the layers that hide the character. Leave out the character, and small things such as crates.
- When something is in the way, the camera comes closer within a few steps, and it goes back slowly. In those first steps it can still be behind the thing.
- With its back to a wall, the character is seen from above, with the ground ahead of it.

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
	rejoin: [Reload.joints(sim, |g| make_ropes(Bodies.embody(g, crates, sim)))],   # [] with no joints
})
```

- The store of a save replaces the store of `fresh`. So `fresh` must not give an entity a body (`Bodies.spawn`), because the body would stay without its entity.
- An entity that keeps the handle of a joint keeps a `Joint`, not a `Phys.Joint`, so that the save holds it. After a load that resumed the world the handle is that of the saved joint. Else the function of `Reload.joints` gives the entity the new one, or takes the joint out of the entity when the world has no room.
- Make joints between entities in `rejoin`, from what the entities hold. `Reload.joints` takes the world of the joints and runs its function only when that world did not resume from the file, so no joint is made twice. With joints in several worlds, give one entry for each. A joint that broke before the save comes back in the fallback unless the entity records that it broke.
- Load the geometry in `fresh` in the same order as in a new game, so that a saved `Phys.Geometry` names the same shape.
- With a physics world in a worker, `fresh` takes the backend of the world that runs, `Sim.backend_of(state.user.sim)`. The load then uses the same service, and no answer of the old world reaches the new one (`Port`). A new service for each load leaves the old worker open.
- The config needs `out.velocities`. Without it, a body starts with the velocity of its `spec`.

### The same bits after a load

A save can hold the state of a physics world. A run that is loaded from it gives the same bits as the run that went on: bodies, joints, a character on a platform, sleeping piles, and contacts, so `Begin` does not come again.

1. Add `Save.physics("sim", sim_of)` to the sections.
2. To save, call `checkpoint` on the `Sim` between two frames, then run the frame.
3. When `awaiting` is False, write the file and call `release`.

```roc
state = { ..state, user: { ..state.user, sim: state.user.sim.checkpoint() } }   # 2
..                                                                              # the frame
if (!state.user.sim.awaiting()) {                                               # 3
	bytes = Save.write_game(sections({}), state)
	state = { ..state, user: { ..state.user, sim: state.user.sim.release() } }
}
```

The world runs the step of the checkpoint and then holds the game until `release`, so the entities and the bodies stay those of one step. An `Inline` world has its state at the end of that frame, a world in a worker one or more frames later. With several gameplay worlds, call `checkpoint` on each in the same frame and give each its section. Add nothing to the world between the frame and the write, or the section is empty.

| After such a load | |
| --- | --- |
| `Past(n)` asks and corrections of steps before the save | have no history |
| The answer of an ask that was given more than `keep` steps before the save | is `Gone` |
| Cosmetic worlds without a section of their own | start as new worlds |

In a turn loop of your own, `Save.Writer` spreads the write over frames. Start the writer when `awaiting` is False and call `release` at once: the writer keeps the world of that step.

The load resumes the `Sim` only into a world of the same backend, backend version, config and loaded geometry: `phys-cpu`, on `Inline` or in a worker. `Sim.resumed` is then True until the first step. A file without the state, a GPU world, another version or config, and a damaged section all load as below.

### What differs without the state of the physics world

A load of one file always gives the same run, whatever game it is loaded into. That run is not the run that went on after the save:

| Difference | Size |
| --- | --- |
| A body starts where the last view had it. The view is behind the physics world by the latency (1 step by default), so the physics world goes back by that many steps and the game logic does not | a body that flies at 20 m/s is 0.4 m behind after 2 s |
| What the last step asked of a body (a kick, a jump) is in the physics world only | it is lost |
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
