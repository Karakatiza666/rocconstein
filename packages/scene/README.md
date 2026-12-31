# scene

The things of a level, prefabs, rigs and scripted actions as constants. A `.rocl` file lowers to these types.

| Module | Use |
| --- | --- |
| `Level` | the things of a level, and `Level.build`, which makes one list of rows |
| `Thing` | a wall, a prop, a mover, a spawn, or a group of things |
| `Ref` | the name of a thing |
| `Rig` | parts that joints move: a crane, a door, a windmill |
| `Part` | a part of a rig, its joints and the parts that it owns |
| `Rope` | a rope between two parts, for the picture |
| `Do` | what an entity does over time |
| `Table` | rows of game data that own other rows, such as the units of a building |

## A level

```roc
Kind := [Start, Crate({ hp : U32 })].{
	encoder_for : _
	parser_for : _
}
```

```roc
yard : Level.Built(Kind)
yard = Level.new({}).things([
	Thing.wall(12, 0.5, 12).at(0, -0.5, 0),
	Thing.spawn(Kind.Start).at(0, 1, -8),
	Thing.prop(crate_box).is(Kind.Crate({ hp: 3 })).at(-7, 0.5, 0).copies(8, (2, 0, 0)),
	hut(4).at(12, 0, 0).edit(lamp, |t| t.at(0, 3, 0)),
]).build()
```

| Rule | Reason |
| --- | --- |
| Write a tag with its type, `Kind.Crate(..)` | a wrong tag is then an error at its own line |
| Give the kind `encoder_for : _` and `parser_for : _` | an IDE reads the rows of a level as data, and a save of the rows does too. Both need the codec of the kind |
| Make the level a top-level constant | a wrong name or size is then a compile error |
| In a chain, write `at` before the `turn` that belongs to it | `hut(3).at(12, 0, 0).turn(Y, 1)` turns the whole hut about its new place. A `turn` before `at` turns the outer thing of the prefab about its own place |
| Change a place with `edit`, not with a second `at` | a second `at` moves the thing further, as an owner would |
| Use `resolve` when a kind holds a `Ref` | the game then does not search for names |

Messages name a thing by its name, or else by the numbers of its `at`.

The game reads the rows with `enter_all`, or with `enter` in parts. A row with a kind becomes an entity. Let the entity keep `row.number`, and let its method `spec` return `yard.spec(number)`. `yard.add_plain(sim)` adds the bodies of all other things, and `yard.scenery(models, Models.one)` draws them.

`tests/copies/cases/scene` has a level of 42 things and its game.

## A table

Game data that has no place, such as units, costs and lessons, is a `Table` of a tag type of the game. A row owns rows: a barracks the soldiers that it trains, a soldier its lessons.

```roc
Kind := [House({ hp : U32 }), Unit({ hp : U32, needs ?: Ref })].{
	encoder_for : _
	parser_for : _
}

house : { hp : U32 } -> Table(Kind)
house = |h| if (h.hp == 0) Table.row(House(h)).fails("a building needs `hp` above 0") else Table.row(House(h))
```

```rocl
import Kind
import scene.Table

rules : Table(Kind)
rules = Table.new({})
	barracks = house({ hp: 3000 })
		pikeman = Table.row(Kind.Unit({ hp: 100, needs: &barracks }))

built : Table.Built(Kind)
built = rules.build().acyclic(|kind| match kind {
	Unit({ needs, .. }) => [needs ?? &barracks]
	House(_) => []
})
```

| Function | Use |
| --- | --- |
| `build` | one list of rows, each with the number of its owner. It stops at a row that `fails` and at a name that two rows have |
| `Built.slot`, `Built.find` | the number of a row by its name |
| `Built.resolve` | change each row. The lookup of a name stops at the line of the row |
| `Built.acyclic` | stop when a row needs itself |
| `Table.fault(line, why)` | a check of the game inside of `resolve` |

A message has the line of its row, so `rocl check` and the IDE show it there. Make a built table a constant. The game reads it when a match begins and makes flat lists of numbers from it: a step reads those and no table. `examples/banners` has five tables and the numbers of each side (`Stats`). With `Live.table` of roc-boink a changed table reaches the running game with no build. A table of 200 rows checks in 0.5 s with 111 MB.

`Do.checked` stops at the line of an action that a check of the game does not accept.

## Rigs

A rig is a tree. The owner of a part carries it, and the joints of the part move it against its owner. `examples/crane` has a crane, a windmill and two doors.

```roc
Door : { open : F32 }

open : Game.Lens(Door, F32, b, c)
open = |s, b, f| {
	(a, c) = f(s.open, b)
	({ open: a }, c)
}

door : Rig.Built(Door)
door = Rig.new({}).parts([
	Part.box(0.1, 1.2, 0.1).on(0, 1.2, 0).parts([
		Part.box(0.7, 1.2, 0.05).hinge(Y, open).limits(0, 1.9).speed(1.5).centre(0.8, 0, 0),
	]),
]).build()
```

| Step | Code |
| --- | --- |
| The new world | `door: door.start(place, { open: 0 })`, `door_to: { open: 0 }` |
| Among the phases | `Rig.phase("door", door, moving, sim, \|w\| w.door_to)` |
| Open it | `g.edit(\|w\| { ..w, door_to: { open: 1.9 } })` |
| Draw it | `.models_with(w.door, \|models, m, alpha\| door.scenery(m, alpha, models, Models.one))` |
| Ask it | `door.arrived(m, state)`, `door.reached(m, state)`, `door.pose(m, name)`, `door.is_jammed(m, name)` |

`moving` and `sim` are lenses of the world. The pose of a part is `owner * on * joints * centre`, with the joints in the order of the source. `on` is measured from the centre of the owner.

| Joint | What the value of the state does |
| --- | --- |
| with `speed` | it is a target. The joint goes there at this speed, in radians or metres a second |
| with no `speed` | the joint has it at once, for a value that the game animates itself |
| with `limits` | the joint stays inside. The state keeps the value that the game wrote |
| a `hinge` with no limits | it turns the short way round |

### Many copies

One definition and one phase move all doors of a level. The world has a list of targets and a list of `Rig.Moving`, in the same order:

```roc
places : List(Phys.Pose)
places = List.repeat({}, 30).map_with_index(|_, i| { ..Phys.identity, x: 3 * i.to_f32() })

world = { doors: places.map(|at| door.start(at, { open: 0 })), doors_to: places.map(|_| { open: 0 }) }
```

`Rig.phase_all("doors", door, doors, sim, |w| w.doors_to)` moves them, and `door.scenery_all(all, alpha, models, Models.one)` draws them. To open door 7: `doors_to.set(7, { open: 1.9 }) ?? []`. A door with no target stands still.

### Bodies in the way

A part pushes each body that can move, whatever its mass, and carries what stands on it.

| A body between a part and a wall | Result |
| --- | --- |
| The joint has a `speed` | the joint goes back a little, waits half a second and tries again. The body goes a few centimetres into the wall or the floor before that |
| `.crushes()` after the joint | the part goes through the body, as a press does. Ask `is_jammed` and do the damage |
| The joint has no `speed` | the part goes through |

A rig goes through walls, so give the joints `limits`. Two rigs go through each other.

### Saves and changes

`Rig.Moving` has a codec: save it with `Save.value`, and the state too. With the state of the physics world in the save, the loaded game goes on with the same bits. Without it, the rig gets new bodies where it stood.

A `Rig.Moving` of an older form of the rig is adapted in the next step. A joint keeps its value when a joint of the same kind is in the part with the same name, or in the same place of the tree for a part with no name. A new joint starts at the value of the state. So name the parts whose place in the tree may change.

`tests/copies/cases/rig` has a crane, doors, a lift and a press, and what they do to crates and walkers. `examples/crane` is a yard in the browser.

## A level in a `.rocl` file

A `.rocl` file holds one Roc expression in each line, and an indented line belongs to the line above it. The plugin `plugins/rocl` of roc-boink reads the file and writes its Roc module, so an error shows at the line of the `.rocl` file. `Yard.rocl`:

```roc
import scene.Level
import scene.Thing

Kind := [Crate].{
	is_eq : _
	encoder_for : _
	parser_for : _
}

yard : Level(Kind)
yard = Level.new({})
	Thing.wall(6, 0.5, 6).at(0, -0.5, 0)
	Thing.wall(1, 0.5, 1).at(-3, 1, 0)
	Thing.prop(Box({ hx: 0.4, hy: 0.4, hz: 0.4 })).at(-3, 4, 0).is(Kind.Crate)

built : Level.Built(Kind)
built = yard.build()
```

The app imports `Yard` and takes `Yard.built`. Name the plugin in `Build.roc`, by a path to a roc-boink checkout, because no release bundle has it:

```roc
app [build] {
	pf: platform "../roc-boink/platforms/plugin/main.roc",
	plugin: "../roc-boink/packages/plugin/main.roc",
	rocl: "../roc-boink/plugins/rocl/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import rocl.Rocl

build : Build
build = Build.{ plugins: [BoinkPlugin.use(Rocl.plugin, {})] }
```

The program `rocl` checks, formats and compares such files: `rocl check FILE`, `rocl tree FILE`, `rocl diff OLD NEW`, `rocl fmt FILE` and `rocl eval FILE`. The [IDE](../../ide/README.md) shows the world of a level and moves its things. `tests/rocl/yard` of roc-boink is a whole app of this kind.

## Change a level while the game runs

In `boink dev` on the web, a changed value in a `.rocl` level is in the running game after under a second, with no build. A thing that did not change goes on from its state. A change of code or of a type needs a build, and the game goes on from its state. A game needs `Live.level` of the package `live` and the field `keep`: the [README of `rocco`](https://github.com/Karakatiza666/roc-boink/blob/master/packages/rocco/README.md) says how, and `tests/live/yard` of roc-boink is an example.

## Scripted actions

```roc
patrol : Do.Plan(Job)
patrol = Do.loop({}).steps([Do.act(Job.Walk(To)), Do.wait(2), Do.act(Job.Walk(From))]).build()
```

The entity keeps a `Do.Cursor`, and its step calls `patrol.run`. A save holds the cursor.

## Limits

| Limit | Value |
| --- | --- |
| Actions of one entity in one step | 8, then the plan goes on in the next step |
| Parallel actions | none. The cursor has room for 4 lanes, and one is used |
| Changed plan and an old save | the cursor holds a row number, so the entity can go on at another action |
| Owner | gives the place at the start. A dynamic prop does not carry what it owns |
| Look of a body with a hull or a mesh | none until the thing has a `look` |
| Physics bodies of a rig | one for each part with a shape. `phys-cpu` takes 4,096 bodies in all. When the world is full, the rig moves without bodies until there is room for all of them |
| Rays of a rig | up to 8 of the `asks_cap` of the world in a step, only while a part pushes a body |
| Rope | drawn only: straight when it is taut, 8 pieces when it hangs. It pulls nothing |
| Closed linkages, inverse kinematics | none |
| Row numbers in a save | they change when the level gets or loses a thing. A save that must outlive a change of the level holds the name of the thing |
| A level as bytes | save `Built.rows()` and read it with `Level.of_rows`, which checks numbers, owners and sizes. `k` needs a codec, and the package `save` takes at most 65,536 rows |
| Loaded geometry in saved rows | the handle is right only if the new world loads the same geometry in the same order |

## Determinism

Rows, plans and waits give the same result on every target: the turns and joints use `math`, and a wait is a whole number of steps.
