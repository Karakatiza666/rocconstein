# cull

Frustum culling and distance LOD of instances on the GPU, with indirect draw arguments.

## Draw

`Streams.listed` of `draw` draws each LOD. The app has one buffer of 48-byte records (`Models.record`, usage `Storage`), where record i belongs to bound i.

```roc
# In a load task: `id` gives the handle of a buffer
culled = Cull.new!(device, cull_config, id)?
group = RoccoGpu.make!(gpu, Streams.listed_group(config, records.id))?

# When the model is loaded. Keep the list in the model: a new one each frame allocates
meshes = [Streams.mesh_of(library, look.model, 0), Streams.mesh_of(library, look.model, 1), Streams.mesh_of(library, look.model, 2)]

# Each frame that draws
view = Cull.view_of(camera, aspect, { count, lod1: 30, lod2: 70, meshes })
# ... `Cull.params` and the step of the store into the encoder, then for each LOD
s2 = Streams.listed(s1, handles, library, {
	model: look.model,
	group,
	slots: { buffer: id(list), offset: Cull.list_at },
	args: { buffer: id(args), offset: Cull.draw_at(lod) },
	casts: Bool.False,
})
```

- All instances of a store have one model.
- With `casts` only the instances in the picture have shadows. For all shadows, cull a second time with the view of the sun, or draw the casters with `Streams.stream`.

## Limits

| Limit | Value |
| --- | --- |
| LODs | 3 |
| Instances | tested to 262,144; a store has at least 16 slots |
| Test | bounding spheres against the six planes; no occlusion test |
| Counts | read back one step late with `counts`; the draw does not need them |

## Determinism

The CPU executor and the `Cull.cull` oracle give the reference. A sphere near a plane can fall on the other side on another device.

## Measured capacity

The count that fits 2 ms of GPU compute time per step on one AMD RDNA3 integrated GPU. See "Measured capacity" in the root README for the method.

| Item | Count | Scene and settings |
| --- | --- | --- |
| Instances | 262,144 (the limit) | 3 levels of detail |
