# crane: rigs in a yard

A crane, a windmill and two doors, made of `scene.Rig`. A walker steps on the platform of the crane, rides up over a tower and steps off on its roof. The doors open for the walker and stop when something is in their way.

| Action | Keys |
| --- | --- |
| Walk, jump | W, A, S and D, Space |
| Look | a click holds the mouse, Escape gives it back |
| Turn the crane | left and right arrow |
| Tip the boom | up and down arrow |
| Platform up and down | E and Q |

## The files

| File | What it has |
| --- | --- |
| `Machines.roc` | the three rigs, and a lens for each joint |
| `Yard.roc` | the world, the keys, the phases that move the rigs, and what a frame shows |
| `app.roc` | the page |

## Run it

The game needs a checkout of roc-boink at `.tmp/roc-boink`, as [rocks](../rocks/README.md) explains,
and its adapter: `scripts/rocco-adapter.sh`. Then, in this folder:

```sh
../../.tmp/roc-boink/zig-out/bin/boink dev --roc=../../tools/roc/roc
```

`tests/crane/run.sh` rides to the tower in a browser and looks at the pictures.
