# anim

The animation state of an entity, and the kernel that turns it into the joints of a skeleton. `Models.actors` of the package `draw` runs the kernel and draws the entities.

```roc
import anim.Anim

Fighter := { x : F32, speed : F32, anim : Anim }.{
	anim = |f| f.anim
}

# When it spawns
anim: Anim.start(Hero.idle)

# In its step
next = if (f.speed > 4) f.anim.play_paced(Hero.run, { speed: f.speed, fade: 0.2 }) else if (f.speed > 0.1) f.anim.play_paced(Hero.walk, { speed: f.speed, fade: 0.2 }) else f.anim.play(Hero.idle, 0.3)
anim = (if (fires) next.overlay(Hero.shoot, { mask: Hero.upper_body, fade: 0.1 }) else next).advance(c.dt)
sounds = if (anim.passed(Hero.footstep)) sounds.play(..) else sounds
```

The handles `Hero.idle`, `Hero.upper_body` and `Hero.footstep` are constants that the asset tool writes (`Handle.Clip`, `Handle.Mask` and `Handle.Marker` of `assets`).

| Function | Effect |
| --- | --- |
| `start` | plays a clip |
| `play` | fades to a clip. It does nothing while the clip plays |
| `play_synced` | the same, and the new clip starts at the same part of its length |
| `play_paced` | the same, at the speed that keeps the feet on the ground. `speed` is the speed of the entity, divided by the scale of its model |
| `restart` | fades to the start of a clip, also of the current one |
| `at_speed` | speed of the current clip, less than 0 backwards |
| `overlay`, `end_overlay` | a clip for the joints of a mask, over the other clips |
| `advance` | the state one step later. Call it once in each step |
| `passed` | whether the last `advance` passed a marker |
| `ended`, `has_overlay`, `time` | the state of the clips |
| `shown` | what to draw between two steps |

An `Anim` is a value without lists. It has the lengths of its clips, so a step does not read what is loaded. The game goes on in the same way on a machine where the pack is not there yet.

## Markers

A marker is a named moment of one or more clips, such as a footstep. `passed` is true in one step for each time that the clip goes past it, also over the end of a loop, backwards, and with an `advance` longer than the loop. More than one pass in one step counts as one. The clip that fades out does not count.

## Pace

The bake measures how fast the feet of a clip go over the ground and writes it into the constant as `pace`. `play_paced` divides the speed of the entity by it. Only clips that loop have a pace. The speed is limited by nothing, so change from the walk to the run at the speed where both look right. For a clip without feet in its file, give `pace` in the options of the bake.

## Formats

The asset tool writes these rows into the sections `Joints` and `Keys` of a pack. `Pose.joint_of` and `Pose.key_of` compute them, and `PoseGpu.joint_put` and `PoseGpu.key_put` give their bytes. All numbers are little endian.

A joint has 64 bytes.

| Byte | Format | Content |
| --- | --- | --- |
| 0 | u32 | groups: one bit for each mask that has the joint |
| 4 | u32 | parent, a number in the same skeleton, or 0xFFFFFFFF for a root |
| 8 | 4 x f32 | rotation w, x, y, z of the inverse of the rest pose |
| 24 | f32 | its scale |
| 28 | 3 x f32 | its position |
| 40 | 6 x u32 | 0 |

A key has 16 bytes. It is the place of a joint relative to its parent, and relative to the model for a root.

| Byte | Format | Content |
| --- | --- | --- |
| 0 | 4 x snorm16 | rotation x, y, z, w |
| 8 | 3 x snorm16 | position / `extent` of the clip |
| 14 | u16 | scale x 8,192 |

Rules for the asset tool:

- A parent has a smaller number than its children. A joint that breaks this rule counts as a root.
- The transforms above the skeleton go into the keys of the root and into the rest pose.
- The scale is the same along all three axes.
- A clip has the keys of all joints for its first moment, then for the next one: joint `j` of sample `k` is key `first_key + k * joints + j`.
- Sample `k` is at `k / keys_per_second` seconds, and the last one at the end of the clip. So `keys_per_second` is `(samples - 1) / seconds`, or 0 for one sample. In a loop the last sample is equal to the first one.

## Kernel

`Pose.pose` is the kernel as a Roc function, and `PoseGpu.pose` has its WGSL and its CPU form. After a change of `Pose.roc` run `scripts/kernels.sh anim`. The kernel has one item for each joint of each actor, and each item goes up to the root. So its time grows with the depth of the skeleton.

## Limits

| Limit | Value |
| --- | --- |
| Joints of a skeleton | 256 |
| Masks | 32 bits, and one mask at a time for an entity |
| Overlays | one for an entity |
| Fades | two clips. A change during a fade drops the clip with the smaller weight |
| Scale of a key | less than 8 |
| Position of a key | steps of `extent` / 32,767 |
| Places of joints on the CPU | none: a game cannot read where a hand is. `Models.attach` draws things there |

## Determinism

`Anim` uses only the operations +, -, x and / on `F32`, so all machines have the same state. The kernel is output only.
