# strait: men, ships and hovercraft on one map

Two lands, a strait and an island on one `navmesh`. The example shows how units that go on land, on water or on both share a map, and what an order over the shore does. The picture of `app.roc` is an SVG, because it is about the ways. `sea/app.roc` shows the same land and units in 3D, with the water of `terrain`.

| Class | Goes on | Radius |
| --- | --- | --- |
| Men | land, and ice, the pier and the bridge | 0.3 m |
| Ships | water | 8 m |
| Hovercraft | both, slower on land | 1.2 m |

| Control | What it does |
| --- | --- |
| Men, Ships, Hovercraft | choose who gets the next order |
| A click on the map | the order. Two red points show where a ship lies and where men step ashore (`Ground.landing`) |
| Bridge, Pier | build it, or take it away |
| Ice | freeze or thaw the water around the island (`Ground.lay_on`, `Ground.only`) |

## Run it

It needs the same as `examples/rocks` (see its README): the roc-boink checkout at `.tmp/roc-boink` with its tools and its web hosts built.

```sh
.tmp/roc-boink/zig-out/bin/boink dev --roc=tools/roc/roc examples/strait/app.roc
.tmp/roc-boink/zig-out/bin/boink dev --roc=tools/roc/roc -j1 examples/strait/sea/app.roc
```

## Try

- Ships to the south: they go east of the island. The strait to the west of it is 12 m wide, too narrow for them.
- Ships onto the land: they lie at the shore, at the place nearest to the point.
- Men to the island: they stay and turn pale, because no way leads there. Build the bridge, and they go.

## The files

| File | What it has |
| --- | --- |
| `coast/Coast.roc` | the map, the ground of the three classes, and a step of the units |
| `app.roc` | the page |
| `sea/Sea.roc` | the game in 3D: heights of the ground from the outlines of the lands, and one list with the level of the sea for the picture and the ships |
| `sea/app.roc` | its page |

`tests/strait` runs the same scene without a page.
