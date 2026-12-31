# muster

Two armies with 10,000 animated figures of [troops](../../packages/troops/README.md) fire at each other, and the field keeps up to 16,384 bodies.

| Item | Content |
| --- | --- |
| Figures | pikemen, musketeers, officers, drummers and riders, from `make/figures.py` of the example `banners` |
| Men | a musketeer aims, fires and loads. A man who falls becomes a body, and a recruit walks to his place |
| Bodies | `Fallen`: 6,000 at the start. No step reads them again |
| 1, 2, 3 | the camera: near, middle, far |
| Flags | the number of the men, of the bodies, and the camera (`near`, `middle`, `far`, `above`), as in "10000 6000 far". `solid` and `light` take these configs of `stage` in place of `above` |

## Run it

It needs the same as `examples/rocks` (see its README): the roc-boink checkout at `.tmp/roc-boink` with its tools and its web hosts built. The first line makes the figures.

```sh
python3 -I examples/banners/make/figures.py examples/muster/art
.tmp/roc-boink/zig-out/bin/boink dev --roc=tools/roc/roc examples/muster/app.roc
```

## The checks

`tests/muster/run.sh [checkout]` builds the example and looks at its picture in headless Chromium with WebGPU (SwiftShader). `GPU=hw tests/muster/run.sh` takes the graphics card and prints the time of each pass.
