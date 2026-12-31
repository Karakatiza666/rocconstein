# areas

A map as areas of free shape in layers: the outline of a wood, a road as a line with a width, a circle. Each area has a kind, which is a tag of your game. `areas` answers which kind is at a point, where the next outline is, and gives the outlines as polygons. It knows nothing of what a kind means, so a game of any sort can use it. `examples/depot` is a small one.

The design of the renderer, its textures and shaders is in [docs/renderer.md](../../docs/renderer.md). A change of this package that touches them updates it.

## The author writes

A `.rocl` file, which the plugin `plugins/rocl` of roc-boink reads, or the same in Roc:

```rocl
import areas.Areas
import Zone

depot : Areas(Zone)
depot = Areas.new({ side: 48, below: Zone.Floor })
	Areas.outline(Zone.Mud, [(6, 30), (15, 27), (19, 36), (9, 41)]).round(2)
	hall = Areas.line(Zone.Wall, 0.5, [(4, 20), (22, 20), (30, 26), (44, 26)])
		gate = Areas.line(Zone.Door, 0.5, [(10, 20), (13, 20)])
	for i in 0.U64..<5
		Areas.circle(Zone.Wall, 24 + 4 * i.to_f32(), 36, 0.6)

built : Areas.Built(Zone)
built = depot.build()
```

`x` and `z` are metres in a square from 0 to `side`, which is at most 8192.

| Form | Meaning |
| --- | --- |
| `outline(kind, points)` | what is inside of a closed outline of at least 3 points that does not cross itself |
| `line(kind, width, points)` | a line with round ends and joins. It is closed when the last point is the first one |
| `circle(kind, x, z, radius)` | a circle |
| `.round(r)` | corners as curves with this radius |
| `.soft(w)` | the width over which a picture mixes the kind with the one around it. It changes no answer |
| `.named(ref)`, or `name = ...` in a `.rocl` file | a name for `find` and `set` |
| `.level(..)`, `.flat(..)`, `.cut(..)`, `.raise(..)` | what the area does to the height of the ground: see Heights |
| owned areas (indented) | lie on their owner and only inside of it: a clearing in a wood, a door in a wall |

A later area lies on the earlier ones. Make the built areas a constant, so that a wrong area is a compile error with its line:

| Message | Cause |
| --- | --- |
| an outline has at least 3 points, the outline crosses itself | a wrong outline |
| a line has at least 2 points | a wrong line |
| the width of a line is from 0.125 m to the side of the map | |
| the radius of a circle is from 0.125 m to the side of the map | |
| the area is outside of the map | no part of it is in the square |
| `flat` is for a line. For another area use `level` | |
| a height and a bank are at most the side of the map, and a bank is 0 or more | |
| the name `x` is used twice | |

## Ask

| Call | Answer |
| --- | --- |
| `at({ x, z })` | the kind of the top area, or `below` |
| `number_at(p)` | the number of the top area, or `Below` |
| `each_at(p, state, f)` | all areas at the point, from the top. For a second map with tags of rules |
| `edge(p, reach)` | the nearest outline within `reach`: its area, the distance (below 0 inside) and the direction to it |
| `place(number)` | the middle and the box of an area |
| `scatter({ seed, most, clear }, per_100_m2)` | places for trees: so many of each kind on 100 m², away from outlines |
| `outlines(simplify)` | polygons for a mesh or a picture |

Points are taken to 1/16 m and all tests of them use integers, so each machine gives the same answers. Curves differ by at most 1/16 m from the true curve.

## Heights

One outline makes the picture, the water, the slope and the ways of a place.

```rocl
	# A pond, whose water has the level 1.3. A river that follows the land. A road. A plateau.
	Areas.circle(Soil.Water, 158, 246, 13).level({ at: 1.3, bank: 6 }).cut({ depth: 1.6, bank: 6 })
	Areas.line(Soil.Water, 9, [(0, 40), (60, 52), (128, 40)]).flat({ by: -0.7, bank: 4 }).cut({ depth: 2, bank: 3 })
	Areas.line(Soil.Road, 6.4, [(30, 0), (44, 128)]).flat({ by: 0, bank: 2 })
	Areas.outline(Soil.Rock, [(70, 70), (110, 74), (96, 118)]).level({ at: 12, bank: 6 })
```

| Call | Inside of the outline | Outside, over `bank` metres |
| --- | --- | --- |
| `level({ at, bank })` | the height `at` | from `at` to the ground |
| `flat({ by, bank })`, for a line | the ground at the middle of the line plus `by`, flat across | from there to the ground |
| `cut({ depth, bank })` | down by `depth`, over the first `bank` metres | as it is |
| `raise({ height, bank })` | up by `height`, over the first `bank` metres | as it is |

An area can have `level` or `flat`, and then `cut` or `raise`. Areas act in their order, and an owned area only inside of its owner. After `level` or `flat` the inside starts with the slope of the outside, so a shore in the picture is at most about 0.1 m from the outline. For this, the ground outside must rise from the water: take `at` below the land around, or a `by` below 0.

```roc
heights = Heath.built.heights()                      # a constant. `is_none` with no such call in the map
height = |x, z| heights.at(hills, x, z)              # `hills(x, z)`: the ground below the areas
stream: Kit.made_land({ .., height, water: Kit.water })
```

`heights.at` serves the picture and the steps, with equal bits on each machine. After a change of the map, `old.heights().changed(new.heights())` gives the boxes in which the heights differ, and `Show.remake_ground` of roc-boink makes only the tiles there again.

## Change while the game runs

```roc
open = map.set(gate_name, Floor)                     # another kind for a named area
holed = map.lay(Areas.circle(Crater, x, z, 1.5))     # a new area on top
save = holed.saved()                                 # what changed, for a save
again = Depot.built.restore(save)?
# A section of the package `save` takes it:
#   Save.part("map", |w| w.map.saved(), |w, kept| Ok({ ..w, map: Depot.built.restore(kept)? }))
```

When the author changes the file while the game runs, `Live.areas` of the package `live` gives the game the new map:

| Call | Answer |
| --- | --- |
| `old.reshaped(forms)` | the map with other points for some areas, or the line of the fault |
| `old.renewed(fresh)` | the fresh map with the changes of the game (`set`, `lay`) |
| `old.changed(now)` | the boxes in metres outside of which the kinds and the picture are the same, for `Terrain.repaint_in`, `Grid.relayer` and the like |

## Picture

`map.picture({ look: look })` gives the bytes that a ground shader reads and the WGSL function that reads them. Each pixel then has the look of the top area at its place, with exact edges at any distance, and mixed over the `soft` width of an area. A soft width above 0.25 m also makes the edge ragged, by at most 0.45 of the width above that.

```roc
look = |kind| match kind {
	Meadow => Areas.keep                        # what is below: the tile of a terrain
	Road => { ..Areas.look(0xFF4E6C80), hold: 0.3 }
	Water => { ..Areas.look(0xFF58462A), rough: 0.25, vary: 0 }
}
layer = Heath.built.picture({ look: look })
```

| Field of a look | Meaning |
| --- | --- |
| `colour`, `rough` | sRGB with r in the low byte, and 0 for a mirror to 1 for matte |
| `vary` | how much the brightness varies in patches of 9 m and 2 m and in grain, so that a meadow is no flat colour. `Areas.look` has 0.1 |
| `hold` | the share of the amounts that shows on the kind |

| Who draws it | How |
| --- | --- |
| `terrain` | `Terrain.painted(kit, layer)`, or `ground: Kit.painted_ground(layer)` in `Kit.made_land` |
| `draw.Floor` | a rectangle of a 2D world (`examples/depot`) |

The shader reads a grid of cells of `cell` metres (2 by default). Each lists the areas that reach the cell and their sides near it. A map of 512 m with cells of 2 m has 65,536 cells. After `set` or `lay`, make the picture again and write it (`Floor.write`, `Terrain.repaint`, `Show.repaint_ground`). The buffer has the size that it had first.

### Amounts

A layer from amounts, such as snow, lies over the areas. `amounts: { wide: 256, cell: 2, colour, rough }` adds `wide * wide` bytes at `amounts_at`, 0 for none and 255 for full, row by row. `wide` is a multiple of 4. The game writes whole rows when they change: `repaint(.., layer.amounts_at + row * wide, bytes)`. The picture mixes between the cells, gives the edge of the layer a ragged form, and shows less of it on steep ground and by the `hold` of a kind. No step may read the picture: the step keeps its own amounts.

## Speed

`at` looks at all areas whose box holds the point. `indexed(2)` adds a grid of cells of 2 m: `at` then looks only at the outlines in one cell, with the same answers. `set` and `lay` keep the grid. Use it for a map with many areas. A game that takes its ways and speed from a navigation mesh needs no grid.

## Limits

| Limit | Value |
| --- | --- |
| Side of a map | 8192 m |
| Cells of `indexed` on each side | 4096 |
| Not in the package | floors above each other, areas in 3D, holes other than an owned area |
