# trek: a walk over endless land

Two workers make the cells of the land while the player walks. The simulation loads the ground of
the near cells. The picture shows all cells, at five levels of detail. The game drops the cells
behind the player. The example shows how `stream`, `terrain` and `phys` fit together in a game on
`Kit`.

| Action | Keyboard and mouse | Gamepad |
| --- | --- | --- |
| Run | W, A, S and D | left stick |
| Look | the mouse, after a click on the picture | right stick |
| Walk | hold Shift | |
| Jump | Space | the lower button |

## The files

| File | What it has |
| --- | --- |
| `app.roc` | the page: the canvas, the way in metres, and the workers of the cells |
| `Trek.roc` | the game: its cells, the phases of a step, and what a frame shows |
| `Hills.roc` | the land: height and material of each sample, from the seed |
| `Things.roc` | the walker and the crates |
| `World.roc`, `Signals.roc` | the state, the keys and the events |
| `checks.roc` | steps with cells that come at once, late and not at all |

## What it shows

- A step runs only when the cells that it needs are there. So the world is the same with fast and
  with slow workers. When loads fail for more than a second, the picture shows a message.
- The haze ends before the last cells, so the player sees no edge of the land.
- Crates belong to the cell that brought them, and leave with it. When the cell comes back, its
  crates stand at their first places, also those that the player moved.

## Run it

The game needs a checkout of roc-boink at `.tmp/roc-boink`, as [rocks](../rocks/README.md) explains,
and its adapter: `scripts/rocco-adapter.sh`. Then, in this folder:

```sh
../../.tmp/roc-boink/zig-out/bin/boink dev --roc=../../tools/roc/roc
```

`tests/trek/run.sh` walks 2 km in a headless browser. With `GPU=hw` it takes the GPU of the machine
and also checks the time of each frame. The part `land` of this test walks 2 km over the same hills
from files: `tests/trek/land` has the bake of a height picture and the field `stream` for it.
