# solid

Lit meshes in 3D with `stage` and `draw`, in a game that `Kit` runs. The entities are in 3D
stores of `core` (`Store.with_capacity3`, `Game.store3`), and each frame draws them at the 3D pose
between the last two fixed steps (`Show.models`).

| Store | Entities |
| --- | --- |
| `probe` | a green cube in front of a larger magenta cube, on the line of the camera |
| `props` | the floor (a plane), a ball, a capsule, a cylinder and a box that turn |
| `ring` | 240 small cubes that turn and go round |

Besides the stores, the frame draws:

| Draw | Content |
| --- | --- |
| `Streams.stream` | 4 yellow balls from a GPU buffer of 32-byte records |
| `Streams.mesh` | a cyan flag from position and normal buffers, seen from its back |
| `Gizmo.line` | a red line |
| `Pen.disc` | a red disc in the screen layer, over the 3D picture |

The camera stands still at (0, 1, 10) and looks at (0, 1, 0). The light is a sun and an ambient
light, with no shadows. A second task makes the buffers and bind groups of the stream and the
flag, and writes them into the world.

## What it needs

The same as `examples/rocks` (see its README): the roc-boink checkout at `.tmp/roc-boink` with
its tools and its web hosts built.

```sh
.tmp/roc-boink/zig-out/bin/boink dev --roc=tools/roc/roc examples/solid/app.roc
```

## The checks

`tests/solid/run.sh [checkout] [frames]` builds the example with `--opt=speed` on the check host
of the checkout and runs `tests/solid/solid_web.mjs` in headless Chromium with WebGPU
(SwiftShader). Frames: 2000.

| Check | Bar |
| --- | --- |
| Depth test | the middle pixel is green: the near cube hides the far cube, which the frame draws after it |
| Picture | the far cube shows around the near one; the sky shows in a corner |
| Other draws | the yellow sphere, the flag lit from its back, the red line and the sprite show |
| Draws | 7 indexed draws and 2 other draws in each drawing turn |
| Allocations | the check asks for at most 2 in each turn (the model box and the reports list of the check host). A turn of `Kit` allocates 2 times more, so this check fails |
| Command list | it keeps its data pointer and capacity (frame counters `moved` 0, `shared` 0) |
| Resize | a narrower page gives a narrower target and a new depth texture; the depth test holds there too |
| Errors | no page error |
