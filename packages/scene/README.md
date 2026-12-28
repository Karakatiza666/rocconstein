# scene

The things of a level, prefabs and scripted actions as constants. A `.rocl` file lowers to these types.

| Module | Use |
| --- | --- |
| `Level` | the things of a level, and `Level.build`, which makes one list of rows |
| `Thing` | a wall, a prop, a mover, a spawn, or a group of things |
| `Ref` | the name of a thing |
| `Do` | what an entity does over time |

## A level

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
| Make the level a top-level constant | a wrong name or size is then a compile error |
| Start a prefab with `Thing.new({})` | `at` replaces the place of the outer thing |
| Use `resolve` when a kind holds a `Ref` | the game then does not search for names |

Messages name a thing by its name, or else by the numbers of its `at`.

The game reads the rows with `enter_all`, or with `enter` in parts. A row with a kind becomes an entity. Let the entity keep `row.number`, and let its method `spec` return `yard.spec(number)`. `yard.add_plain(sim)` adds the bodies of all other things.

`tests/copies/cases/scene` has a level of 42 things and its game.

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
| Row numbers in a save | they change when the level gets or loses a thing. A save that must outlive a change of the level holds the name of the thing |
| Codec of a level | none, because `Phys.Geometry` has none |

## Determinism

Rows, plans and waits give the same result on every target: the turns use `math`, and a wait is a whole number of steps.
