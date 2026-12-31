# particles

Cosmetic particle populations in GPU streams, in 3D or in a plane, drawn on a `Stage`.

The design of the renderer, its textures and shaders is in [docs/renderer.md](../../docs/renderer.md). A change of this package that touches them updates it.

## Use

```roc
styles = [
	{ ..Particles.style, young: { size: 0.1, colour: 0xFF60_D0FF }, old: { size: 0.02, colour: 0x0020_40FF }, adds: Bool.True, light: 4, stretch: 0.03 },
]
config = { ..Particles.config(4096, styles), walls: Walls({ low, high }) }

# In a load task. With `Kit`, `particles!(config)` in `Kit.objects` gives both
fx = Particles.new!(gpu, compiler, config, |b| b.id)?
art = Particles.handles(parts, RoccoGpu.make!(gpu, Particles.kit(stage_config, config, fx.ids()))?)

# In a fixed step. `pen` is a `core.Encoder`
(fx1, pen1) = fx.emit(pen, { at, toward: { x: 0, y: 1, z: 0 }, spread: 0.4, speed: { min: 3, max: 6 }, life: { min: 0.5, max: 1 }, style: 0, count: 60, seed: tick })
(fx2, pen2) = fx1.clear_mirrors().mirror(sim, hero, 0.5).step(pen1, 1 / 60)

# In a turn that draws
stage2 = Particles.draw(stage1, art, fx2, Blend(0)).records(pen2.bytes())
```

- A style with `Picture(cell)` shows a picture of a `Book`. Give the group of `Draw.handles` to `Particles.with_pages`. Without it, the picture is a white box.
- For a 2D game, set `space: Flat`, and gravity and walls in the units of the field. The field has y down, so gravity has a positive y.
- A `light` above 1 makes sparks brighter. `Direct` and `Flat` stop at white. In `Hdr` with bloom, light above white also spreads.

## Kernels

`Steps.roc` has the step as Roc functions. `step.wgsl`, `keys.wgsl`, `push.wgsl` and `StepsGpu.roc` are generated from it: run `scripts/kernels.sh particles` after a change. See "Kernels from Roc" in the README of `gpu`.

A particle has 32 bytes, in the order of the names: `life`, `look`, `vx`, `vy`, `vz`, `x`, `y`, `z`. `life` is the seconds left, and a particle with 0 or less is dead. `look` has the style in the low 8 bits, then the whole life in milliseconds.

## Limits

| Limit | Value |
| --- | --- |
| Capacity | the slots of the ring. A full ring overwrites the oldest |
| Burst | at most `capacity` particles |
| Styles | 16 in a population |
| Life | at most 16,777 seconds |
| Mirrors | at most `mirrors` in a step, never more than `capacity`. Others are left out |
| Contacts | in `Flat` only. Each particle tests at most 32 particles in each of 9 cells. The grid has at most 1,024 cells in a row or column |
| Order | the particles of a population are not sorted by distance. With `adds` the order does not show |
| Vertex stage | 4 storage buffers |
| Game use | nothing is read back |

## Determinism

The particles are for the picture. Do not let the game state depend on them.

| Compared | What holds |
| --- | --- |
| Two runs on one GPU and driver | the same bits |
| Two different GPUs | not the same bits. The last bits differ, and with contacts the difference grows quickly |
| A GPU and the CPU executor | the same as for two GPUs. The bits are equal on SwiftShader, which rounds as the CPU does |

The sign of a zero is free on every GPU: WGSL lets a kernel give -0 for 0.

The CPU executor runs the Roc functions that the kernels come from. In `tests/gpu`, the mean speed of the cloud on an AMD RDNA 3 GPU stays within 0.01 of the CPU, and its energy within 1 percent. A single particle with contacts can be elsewhere.

## Measured capacity

The count that fits 2 ms of GPU compute time per step on one AMD RDNA3 integrated GPU. See "Measured capacity" in the root README for the method.

| Item | Count | Scene and settings |
| --- | --- | --- |
| Particles | about 700,000 | radius 3, bounds that grow with the count |
| Particles with contacts | about 40,000 | the same |
