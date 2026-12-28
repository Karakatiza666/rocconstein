# fluid

`Sph`: particle fluids. `Smoke`: a 2D grid fluid with dye. Both in GPU streams.

## Limits

| Limit | Value |
| --- | --- |
| `Sph` capacity | the slots of the ring; a full ring overwrites the oldest |
| `Sph` neighbours | at most 64 per cell; at most 262,144 cells |
| `Sph` colliders | at most `colliders` per step (default 16), spheres and boxes |
| `Smoke` splats | at most 8 per step |
| Game use | nothing is read back |

## Draw

`Streams.stream` of `draw` draws the particles of `Sph` as balls. Make a group (`Streams.stream_group`) for each of the two `buffers`.

```roc
s2 = Streams.stream(s1, streams, handles, library, {
	group: if (water.side() == A) group_a else group_b,
	offset: 0,
	count: water.filled(),
	layout: Sph.layout,
	look: Look.ball(0.026, 0xFFFF_9020),
	casts: Bool.True,
	origin: cfg.origin,
})
```

`Dye` draws the dye of `Smoke` as a rectangle in the world or on the screen, in every picture of `stage`.

```roc
# In a load task: `ids` are the handles of `smoke.buffers()`
dye = Dye.handles(parts, RoccoGpu.make!(gpu, Dye.kit(config, ids))?)

# Each frame that draws, after the step
s2 = Dye.draw(s1, dye, smoke, Blend(3), {
	at: { x: -2, y: 3, z: 0 },
	right: { x: 4, y: 0, z: 0 },
	down: { x: 0, y: -3, z: 0 },
	gain: 1,
	cover: 1,
})
```

With `cover` 0 the dye adds its light to what is behind it, like fire. With a larger `cover` it also hides what is behind it, like ink. Draw a rectangle of your own behind it for a background.

## Passes

| Fluid | Dispatches per step | Default config |
| --- | --- | --- |
| `Sph` | `1 + substeps * (grid passes + 2)`; 8 grid passes for up to 4,095 cells | 51 |
| `Smoke` | advect, diffusion turns, divergence, `iterations` pressure turns, project, dye | 44 |

The params and colliders are written only when they change.

## Determinism

The fluid is for the picture. Do not let the game state depend on it.

| Compared | What holds |
| --- | --- |
| Two runs on one GPU and driver | the same bits |
| Two different GPUs | not the same bits. A dispatch differs in the last bits, and the difference grows with the steps |
| A GPU and the CPU executor | the same as for two GPUs. The bits are equal on SwiftShader, which rounds as the CPU does |

On every GPU, the particles of `Sph` stay in the box and below `max_speed`. In `tests/gpu`, the mean speed of the particles on an AMD RDNA 3 GPU stays within 0.01 of the CPU, and their energy within 2 percent.

## Measured capacity

The count that fits 2 ms of GPU compute time per step on one AMD RDNA3 integrated GPU. See "Measured capacity" in the root README for the method.

| Item | Count | Scene and settings |
| --- | --- | --- |
| `Sph` particles | about 5,000 | the dam break of `examples/fluid` in a larger tank |
| `Smoke` cells | about 90,000 | 30 pressure iterations |
