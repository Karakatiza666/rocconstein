# cove: a 3D game on `Kit`

A knight walks a yard by the sea, jumps, rides a raft, takes coins, and hits crates and lamps with
a sword. The example shows how a 3D game fits together: a baked and animated model, physics with a
raft and ropes that break, a camera that walls do not hide, sounds, a level of `scene` and a save.

| Action | Keyboard and mouse | Gamepad |
| --- | --- | --- |
| Run | W, A, S and D | left stick |
| Look | the mouse, after a click on the picture | right stick |
| Walk | hold Shift | |
| Jump | Space | the lower button |
| Sword | F, or the first mouse button | the left button |

A touch screen has areas for the same actions.

## The files

| File | What it has |
| --- | --- |
| `app.roc` | the page: the canvas, the status line and the count of coins |
| `Cove.roc` | the spec: the phases of a step and what a frame shows |
| `World.roc`, `Signals.roc` | the state, the keys, the events and the sounds |
| `Arena.roc`, `Pieces.roc`, `Player.roc` | the yard, the things that move, and the knight |
| `Build.roc`, `art/` | the art and how `boink` packs it |
| `CoveSave.roc`, `saves.roc` | what a save holds, and a test of loads |
| `town/` | a second app: a guard with a plan and 200 names over the heads of people |
| `checks.roc` | steps of the game with no host |

## Run it

The game needs a checkout of roc-boink at `.tmp/roc-boink`, as [rocks](../rocks/README.md) explains,
and its adapter: `scripts/rocco-adapter.sh`. Then, in this folder:

```sh
../../.tmp/roc-boink/zig-out/bin/boink dev --roc=../../tools/roc/roc
```

`tests/cove/run.sh` runs the steps of `checks.roc` and then the game in a headless browser.
