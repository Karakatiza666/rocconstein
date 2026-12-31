# troops

Crowds: thousands of animated figures, and the bodies of those who fell. An entity has a `Troop`, a plain value with its figure, its clip and the time when the clip started. The GPU finds the pose from the time, so a step writes nothing for a man who walks on.

The design of the renderer, its textures and shaders is in [docs/renderer.md](../../docs/renderer.md). A change of this package that touches them updates it.

```roc
import troops.Troop
import troops.Fallen

Man := { x : F32, z : F32, troop : Troop }.{
	pose3 = |m| { x: m.x, y: 0, z: m.z, qx: 0, qy: 0, qz: 0, qw: 1 }
	troop = |m| m.troop
}

# When he comes into the world
troop: Troop.start(Foot.musketeer, Foot.stand, now).team(0xFFD0_5020)

# In his step. `now` is c.tick.to_f32() * c.dt
troop = if (speed > 0.1) man.troop.play_paced(Foot.walk, { speed, now, fade: 0.2 }) else man.troop.play(Foot.aim, { now, fade: 0.2 })

# In the spec of `Kit`
models: Kit.draw_models,
packs: Kit.packs([Foot.pack]),
troops: Kit.troops({ figures: 10000, fallen: 16384 }),

# In `show`
s.troops(w.men).fallen(w.fallen)
```

`Models.actors` of `draw` is for a few near heroes: it has overlays, sockets, markers and any number of joints for a vertex. `troops` has none of them, and draws ten times as many figures. Both draw the same models with the same light, shadows and materials.

## Figures

The asset plugin makes them from a `.glb` file with the option `crowd` ([gltf](../gltf/README.md#figures-of-a-crowd)): all figures of the file share a skeleton and its clips. A figure with another weapon is another model. Give each figure two coarser levels. `examples/banners/make` has a script that writes such a file.

| Level | Joints for a vertex | Poses |
| --- | --- | --- |
| 0 and 1 | 2 | between two poses of the clip, with the fade from the clip before |
| 2 and 3 | 1 | the nearest pose, no fade |
| Shadow | 1 | the nearest pose. It is one level coarser than the picture |

A level is drawn when its error is less than 1.5 pixels. A body on the ground may have 2 pixels, and its square of 16 m has one level. Many small triangles are the main cost of a crowd, so give a true `error` to each level.

## The fallen

A step adds a dead man to `Fallen` and removes his entity. No step reads the list again.

```roc
fallen = w.fallen.add(man.troop.play(Foot.fall, { now, fade: 0.1 }), man.pose3())
```

The clip of the fall must not loop: the body keeps its last pose. The GPU gets 32 bytes for each body once, in the first frame after the fall. The picture reads only the squares of 16 m that it shows, and draws them with coarser levels. When the list is full, a new body takes the place of the oldest, and `oldest` says beforehand where that one lies, for a game that counts the bodies of an area.

`Fallen` is a part of the world, so a save has the bodies, and they are equal on all machines. After a load the GPU gets the list again.

## Without `Kit`

| Call | When |
| --- | --- |
| `Troops.new`, `Troops.kit`, `install` | once, and `kit` and `install` again after a loss of the device |
| `begin(now)` | each frame. `now` is the time of the picture |
| `batch`, `one`, `fallen` | for the figures of a store, a single one, the bodies |
| `draw` | once, after all of them |

## Cost

`examples/muster` on a Radeon 890M at 1904 x 1071, with other work on the machine (load 31 to 41 on 24 threads). Median times of the GPU for all passes of a frame, with shadows. The camera is that of a strategy game, 81 m above the ground, where the picture has 7,800 of the 10,000 men.

| Config of `stage` | No men | 5,000 men | 10,000 men | 10,000 men and 6,000 bodies |
| --- | --- | --- | --- | --- |
| `above` | 3.3 ms | 5.3 ms | 5.9 ms | 8.4 ms |
| `solid` | not measured | 7.1 ms | 8.7 ms | 12.3 ms |

| `above` with 10,000 men | Shadows | Main pass | Bloom and display | All |
| --- | --- | --- | --- | --- |
| Camera 30 m above the ground | 0.9 ms | 3.8 ms | 1.7 ms | 6.5 ms |
| The same with `solid` | 3.1 ms | 6.8 ms | 1.1 ms | 11.2 ms |
| Camera 85 m above the ground, all armies in the picture | 0.6 ms | 3.2 ms | 1.4 ms | 5.3 ms |

The figures are small triangles with edges in almost every pixel, so the 4 samples of `solid` cost more than the 1.96 times as many pixels of `above`. Its 3 cascades draw most figures two or three times. The CPU needs 4 to 5 ms for the frame with 10,000 men.

## Limits

| Limit | Value |
| --- | --- |
| Clips in a frame | 255. A figure with a further clip stands in its rest pose |
| Length of a fade | 2.55 s, in steps of 1/100 s |
| Time of a clip at which a fade can start | 64 s |
| Speeds of `play_paced` | 255, in steps of 1/32 of the own speed of the clip |
| Shadows | as far as those of the `stage`, and half as far for a body on the ground |
| Joints for a vertex | 2 |
| Time of a game | an `F32`: after 9 hours its step is 1/500 s |

A `Troop` has no sockets, markers and overlays. `passed` tells a step when a shot falls.

## Determinism

`Troop` and `Fallen` use only sums, products and comparisons of `F32`, so they are equal on all targets. `Troops` is for the picture only.
