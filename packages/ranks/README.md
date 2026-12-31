# ranks

Formations of units that walk on the ground of a `navgrid` grid: the places of a block and of a square, the pose of a squad along a flow field, each unit toward its place around walls, and which unit takes which place. For strategy games, games with a party that walks in order, and marching crowds. It has no orders, no combat and no morale: those are rules of a game.

```roc
shape = Block({ files: 24, ranks: 3, file: 0.9, rank: 1.2 })

# In each step, for a squad ...
way = if (grid.open(at, goal)) Near else flows.way(grid, route, at)
pose2 = Ranks.march(pose, { way, to: goal, speed: Ranks.pace(3, behind, count), turn: 2, dt })

# ... and for each of its units, with the others from `Near.within`.
to = Ranks.fit(grid, pose2, Ranks.slot(shape, unit.number, pose2))
push = near.push3({ x: unit.x, z: unit.z, r: 1, marks: Near.all_marks, self: id })
at2 = Ranks.steer(grid, { at: unit_at, to, push, way: flows.way(grid, route, unit_at), speed: 4.5, dt })
```

A unit that walks to a goal of its own, not to a place in a squad, takes `way` from `Flows.lead`, which asks for a field when the goal is behind a corner.

| Function | Use |
| --- | --- |
| `slot`, `facing`, `size` | the place of a number, the way it faces, the number of places |
| `march`, `pace` | the pose of the squad, and its speed while units are behind |
| `under` | the pace of the ground under a squad |
| `shift` | the pose of a squad that goes to the side or back and keeps its look |
| `fit`, `steer` | a place that is in a wall, and one step of a unit |
| `Desk` | the numbers for units that take up a shape |
| `close`, `free` | the numbers after losses, and those for new units |
| `step_up` | `close` for one unit that fell, in place in a list of the units by their numbers |
| `square_for` | the smallest hollow square with room for a number of units. Its corners are free, so 8 files and 2 ranks hold 64 units |

`tests/ranks/app.roc` is a whole program: 400 soldiers in 16 ranks march through a gate of 2 cells and form again.

- The squad goes along the field, and its units go to their places. A unit that has no free line to its place follows the field of the squad. So a squad passes a gate as a stream.
- Units do not collide. `push` spreads them, and a unit always goes a quarter of its step toward its place, so no group of units can block another for ever.
- A wide block crowds before a narrow gate. In the scene above, one unit in ten has its neighbor at less than 0.3 m at the worst moment, with ranks of 1 m. A column of 6 files that marches through the same gate keeps 0.7 m. A game changes to a column before the gate:

```roc
column = Block({ files: 6, ranks: 67, file: 1, rank: 1 })
desk1 = units.fold(desk.clear(), |d, u| d.stand({ x: u.x, z: u.z })).assign(column, pose)
number = desk1.number(i)                    # of the unit i, and `slot` reads `column`
```
- In a battle of two sides, let the squads that face each other think in the same step. A game that spreads the squads over the steps by their number (`(number + tick) % 8 == 0`) gives the squads of one side the lower numbers, and that side sees, turns and shoots first in every round. In `examples/banners` one side then won 13 of 14 equal battles. Spread by the number in the side: with sides 0 and 1 in turn, `(number // 2 + tick) % 8 == 0`.
- `speed` of a unit should be above that of its squad, so that it can catch up.
- On ground with a pace (`Grid.pace`), march the squad at its speed times `Ranks.under` and give each unit its own pace with speed in reserve. `under` is the mean pace of the ground under the squad, but at most `reserve` times the slowest of its 9 places, so that the units there keep up: a squad with one wing in mud slows as a whole and stays a line. With the mean alone a line of 72 with one wing on ground of half the pace left 9 units up to 8 m behind, when they were 1.6 times as fast as the squad. With `reserve` 1.2 and such units it keeps its ranks.

## Limits

| Limit | Value |
| --- | --- |
| Shapes | a block and a hollow square. A line and a column are blocks |
| `Desk` | `assign` sorts, so call it when the shape or the facing changes. It allocates nothing while the units fit into the room of `new`. It does not find the shortest paths |
| `close`, `free` | allocate. Call them after losses. `step_up` does not |
| `steer` | tests walls only, not costs, and knows no size of a unit: a unit can stand beside a wall |
| A wall between a unit and its place | the unit follows the field toward the goal of the squad. A place behind a wall that the field does not lead to is not reached until the squad moves on |

## Determinism

Positions come from `+`, `-`, `*`, `/` and `sqrt` of `F32`, so they have the same bits on every target (`tests/ranks`, x64 and wasm32).
