# cloth

A grid of cloth in GPU streams (XPBD).

## Limits

| Limit | Value |
| --- | --- |
| Grid | at most 128 by 128 vertices |
| Colliders | at most 16 per step (sphere, capsule, box); extra ones are left out |
| Not supported | self collision, tearing, speed or friction from a collider |
| Collision test | per vertex, not per triangle, so a small or sharp collider can pass between vertices |
| Game use | nothing is read back |

## Draw

`Streams.mesh` of `draw` draws the cloth from both sides.

```roc
# In a load task: `id` gives the handle of a buffer, `indices` is a buffer with `Cloth.indices(cfg)` and the usage `Index`
pair = cloth.buffers()
normals = cloth.normals()?.id
a = RoccoGpu.make!(gpu, Streams.mesh_groups(config, { positions: pair.a.id, normals }))?
b = RoccoGpu.make!(gpu, Streams.mesh_groups(config, { positions: pair.b.id, normals }))?

# Each frame that draws, after the step
s2 = Streams.mesh(s1, streams, handles, {
	groups: if (cloth.side() == A) groups_a else groups_b,
	positions: Cloth.layout,
	normals: Cloth.layout,
	indices: { buffer: indices, format: Index16, count: Cloth.index_count(cfg) },
	colour: 0xFF30_30D0,
	casts: Bool.True,
})
```

`groups_a` is `{ positions, normals }` from the two groups of `a`, in this order. `groups_b` is the same for `b`.

## Passes

A step of `s` substeps of `i` iterations is `s * (i + 1) + 1` dispatches: 33 with the default config (16 by 1). The params and colliders are written only when they change.

## Determinism

Cosmetic only. The CPU executor is the test oracle. Results on a GPU can differ between devices (the last bits).

## Measured capacity

The count that fits 2 ms of GPU compute time per step on one AMD RDNA3 integrated GPU. See "Measured capacity" in the root README for the method.

| Item | Count | Scene and settings |
| --- | --- | --- |
| Vertices | about 12,000 | 8 substeps of 1 iteration |
