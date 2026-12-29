# stage

The frame of a game: render passes, camera, lights, one buffer for the data of a frame, and a WGSL prelude for the shaders of other packages. The package imports no platform. Drawing packages import `stage` and not each other.

## Use

```roc
# In a load task. `RoccoGpu.make!` of roc-boink makes the objects of a kit.
config = Stage.fit(Stage.light_solid, render.caps!()?)
made = RoccoGpu.make!(gpu, Stage.kit(config))?
parts = Stage.parts(config, surface.id, made)

# In the model, at run time
stage = Stage.new(config)

# When the task is done
stage2 = stage.install(parts)

# Each turn that draws
s = stage2.turn()
    .begin(Deep(camera), { width, height, scale })
    .light(Sun({ toward, colour, casts: Bool.True }))
    .light(Ambient({ up, down }))
# ... the drawing packages
s2 = s.records(encoder.bytes()).finish()
s2.commands()
```

A turn that draws nothing leaves out `begin`. Its list has the side writes and the records only.

## Pictures

| `picture` | Passes, in order | World phases store |
| --- | --- | --- |
| `Flat` | main | encoded colour, no depth |
| `Direct` | shadows, main | encoded colour, tone mapped in the shader. Blending happens after tone mapping |
| `Hdr` | shadows, main, bloom, display | linear light in `Rg11b10Float`, or in `Rgba16Float` if the device lacks `rg11b10` |

`Flat` ignores the lights, the lamps and the shadows. The shadow pass runs when the config has cascades, the eye is `Deep`, and the sun has `casts`.

Bloom has 7 passes. It spreads only the light that is brighter than white, so a scene with no such light looks the same in `Direct` and `Hdr`. Without `bloom` in the config, these passes and their 4 textures do not exist.

The main pass has `samples` samples and resolves into its target. With 1 sample it draws straight into the target.

### The format of the target

| `target` | Handle for `parts` | Format of the pipelines | Format of the multisampled texture of `Direct` |
| --- | --- | --- | --- |
| `Surface` | the surface | `Screen` | `Screen`, with the size `Follow(1)`. The host takes the format of the surface |
| `Image({ width, height })` | a texture of the app with the format `Rgba8` and the usage `Target` | `Rgba8` | `Rgba8`, with the size of the image |

Always take the format from `Stage.fit_of`. The target holds encoded colour, so an `Rgba8Srgb` texture would encode it twice. When the size of an image changes, make the kit again. Pipelines that differ in the size only are equal, and the host has them in its cache.

## Lights

| `light` | Fields |
| --- | --- |
| `Sun` | `toward` points to the sun. With `casts` it has shadows |
| `Ambient` | the light from above and from below |
| `Point` | a lamp that shines in all directions, up to `range` |
| `Spot` | a lamp that shines along `toward`. `inner` and `outer` are angles from there in radians: full light up to `inner`, none from `outer` on. `inner` is smaller than `outer` |

- Set the lights after `begin`, in each frame.
- At distance 1, a lamp gives the light of a sun of the same `colour`. The light falls with the square of the distance and is 0 at `range`.
- A small `range` makes the picture faster, because each pixel visits only the lamps of its tile.
- A picture has 32 lamps. The stage leaves out lamps that light nothing in the picture and does not count them. After the 32nd it drops lamps and counts them in `stats().dropped`, so add the important ones first.
- Lamps cast no shadow and light the back of a wall too.

The cascades of the sun move in whole texels, so the edges of shadows do not flicker when the camera moves or turns. The last tenth of each cascade blends into the next one, and that of the last cascade fades out. A caster has a shadow if its distance toward the sun is less than the reach `far`.

## Phases

| Phase | Space | Depth test | Order |
| --- | --- | --- | --- |
| `Casters` | world, once for each cascade | `LessEqual`, writes | calls |
| `Opaque` | world | `GreaterEqual`, writes | calls |
| `Sky` | world | `GreaterEqual` | calls |
| `Blend(distance)` | world | `GreaterEqual` | far first, then calls |
| `Debug` | world | `GreaterEqual` | calls |
| `Over` | world | none | calls |
| `Screen` | CSS pixels from the top left | none | calls |

The depth of the world is 1 at the near plane and 0 at infinity. There is no far plane. A sky at infinity has the clip depth 0. The depth of a cascade is 0 at the side of the sun and 1 at the far side.

`Flat` tests no depth. It draws the phases in the order of the table, without `Casters`.

## A package that draws

1. Make each pipeline from `Stage.fit_of(config, phase, blend)`. Put `fit.prelude` before the WGSL source, use `fit.group0` as group 0 and `fit.records` as group 2. Copy `depth`, `color_targets`, `samples` and `bias`.
2. Set `fragment` to `""` when `color_targets` is empty. One source can serve `Casters` and `Opaque`.
3. Each frame, write the records with `room`. Stop when `bytes` is 0.
4. Add the draws with `draw`. Set the pipeline, the groups 1 to 3 and the buffers in each call. The state of earlier draws is not known.

```roc
fit = Stage.fit_of(config, Opaque, Replace)
shape = {
    contract: 1, source: Str.concat(fit.prelude, source), vertex: "vertex", fragment: "fragment",
    buffers: [], groups: [fit.group0, sheet_slots, fit.records], topology: Triangles, cull: Back,
    depth: fit.depth, color_targets: fit.color_targets, samples: fit.samples, bias: fit.bias,
}

(s1, room) = stage.room(32, |b| things.fold(b, put_thing))
if room.bytes == 0 {
    s1
} else {
    first = (room.offset // 32).to_u32_wrap()
    count = (room.bytes // 32).to_u32_wrap()
    s1.draw(Opaque, |d| d.pipeline(p).group(1, sheet).group(2, parts.records).draw({ vertices: 6, instances: count, first_vertex: 0, first_instance: first }))
}
```

The alignment of a room is the size of its record, so `instance_index * (size / 16)` is the place of a record in `records`. A pipeline with no group 1 has an empty list there, `[]`.

`Stage.no_parts` with `install` gives a stage that writes its whole list, for tests with no GPU.

## Bind groups

| Group | Binding | Content | Stages |
| --- | --- | --- | --- |
| 0, view: `Flat`, `Casters`, and `Over` and `Screen` of `Hdr` | 0 | `view`, uniform of 256 bytes, dynamic offset | both |
| 0, lit: the main pass of `Direct` and `Hdr` | 0 | `view`, as above | both |
| | 1 | `lit`, uniform of 2,464 bytes, dynamic offset | fragment |
| | 2 | the shadow atlas, a depth texture | fragment |
| | 3 | comparison sampler, `LessEqual` | fragment |
| 1 | any | the material of the package | any |
| 2 | 0 | `records`, read-only storage with a stride of 16 bytes | vertex |
| 3 | any | other data of the package, such as the joint matrices of `Models` | any |

The stage sets group 0. `Parts.records` is the group 2 for records in the frame buffer. A package with records in its own buffer makes its own group 2 with the same slot. If a pipeline has more slots in group 2 than `fit.records`, the package makes that group too, with `OldBuf(parts.frame)` at binding 0.

## Buffers

### The frame buffer

One record of the command list writes it. Its usages are `Uniform`, `Storage`, `Vertex`, `Index` and `CopyDst`.

| Offset | Content | Bytes |
| --- | --- | --- |
| 0 | view of the world | 256 |
| 256 | view of `Screen` | 256 |
| 512 | rooms, in the order of the calls, each at its alignment | the data of the game |
| the next multiple of 256 | lit block, not in `Flat` | 2,464 |
| the next multiple of 256 | a view for each cascade | 256 each |

### The view, 256 bytes

| Offset | Field in WGSL | Content |
| --- | --- | --- |
| 0 | `to_clip` | matrix from a position relative to the eye to clip space, by columns |
| 64 | `eye` | the eye in the world, 0 |
| 80 | `size` | width and height of the target in device pixels, device pixels of a CSS pixel, device pixels of a unit (at distance 1 in a perspective view) |
| 96 | `right` | unit axis, the near distance in `w` |
| 112 | `up` | unit axis, the far distance in `w` |
| 128 | `forward` | unit axis, 1 in `w` for a perspective view, else 0 |
| 144 | `free` | 112 bytes |

In a flat view and in `Screen`, `right` is x, `up` is -y and `forward` is z. In a cascade, `to_clip` is the view of the sun and `size` is the cascade. The eye and the axes are those of the camera.

`size` is the target also when `Hdr` has a `scale` other than 1. Do not compare it with the pixel position of a fragment in the main pass.

### The lit block, 2,464 bytes

| Offset | Field in WGSL | Content |
| --- | --- | --- |
| 0 | `sun` | unit direction to the sun, the number of cascades |
| 16 | `sun_colour` | linear colour, the side of a cascade in texels |
| 32 | `sky_up` | linear light from above, 0 |
| 48 | `sky_down` | linear light from below, 0 |
| 64 | `splits` | where each cascade ends, as distances along the view |
| 80 | `lamp_count`, `tan_x`, `tan_y`, `free` | lamps (`u32`), half the picture at distance 1, 0 |
| 96 | `cascades` | 4 matrices like `to_clip` |
| 352 | `tiles` | 144 masks of lamps, 16 x 9 tiles from the top left |
| 928 | `lamps` | 32 lamps of 48 bytes: position relative to the eye and range, colour and cosine of the outer angle (-2 for a point lamp), direction and cosine of the inner angle |

Cascade `i` has the texels from `i * size` to `(i + 1) * size` in x of the atlas.

## The prelude

`fit.prelude` is WGSL text with these names. The source of a package must not declare them again.

| Name | Use |
| --- | --- |
| `struct View`, `view` | the camera |
| `records` | group 2, `array<vec4<u32>>`. A package can declare another variable for the same binding and use that one |
| `clip_of(at) -> vec4<f32>` | clip position of a point in the world, or in CSS pixels in `Screen` |
| `to_linear(rgb)`, `to_srgb(rgb)` | the sRGB curve |
| `linear_of(colour : u32) -> vec4<f32>` | a colour of the API in linear light, straight alpha |
| `paint_of(colour : u32) -> vec4<f32>` | a colour of the API as encoded colour, premultiplied alpha |
| `turned(q, v)` | a vector turned by a quaternion |
| `tone(rgb)` | the curve of `Config.tone`: `KeepHue` (default), which rolls off bright light and takes the reflection of 0.04 from dark colours with no change of hue, or `Clamp`, which does nothing. `show_light` and `show_paint` call it where needed |
| `struct Surface { at, normal, base, metal, rough, occlusion }` | the input of the light. `at` in the world, `normal` of length 1, `base` linear |
| `light_surface(s) -> vec3<f32>` | the light of the sky, the lamps and the sun on a surface, with the shadow of the sun |
| `light_lamps(s, to_eye) -> vec3<f32>` | the light of the lamps on a surface |
| `light_from(s, to_eye, to_light, colour) -> vec3<f32>` | the light of one source |
| `sun_shadow(at, normal) -> f32` | the part of the sunlight that arrives. `normal` has length 1 |
| `cascade_shadow(i, from_eye, normal) -> f32` | the same from cascade `i`, for `sun_shadow` |
| `struct Lit`, `lit`, `struct Lamp`, `shadow_atlas`, `shadow_sampler` | the bindings of the lit group |
| `show_light(rgb, alpha) -> vec4<f32>` | the output of a fragment from linear light, straight alpha |
| `show_paint(paint) -> vec4<f32>` | the output of a fragment from encoded colour, premultiplied alpha |

- End each fragment shader with `show_light` or `show_paint`. They fit the target of the phase, so a shader needs no variant for each picture.
- Use `lit`, `light_surface`, `light_lamps` and `sun_shadow` only in fragment stages of the world phases `Opaque`, `Sky`, `Blend` and `Debug` of `Direct` and `Hdr`. Other pipelines do not have their bindings.
- The outputs have premultiplied alpha. Use the blend `Premultiplied`, or `Replace` for opaque draws. A paint with colour above its alpha adds light.

### Colours

| Place | Rule |
| --- | --- |
| Colours in records (`U32`, r in the low byte) | sRGB, straight alpha, as in CSS |
| `Config.clear` | sRGB. `Hdr` maps its tone |
| Colours of lights | linear. A sun of colour 1 straight onto a white matte face gives 1 |
| Base colour textures | `*Srgb` formats |
| Normal and material textures | plain formats |
| Pictures of sprites | `Rgba8`, encoded, straight alpha, as `Asset.upload!` writes them. Multiply each texel by its alpha before you mix texels, then call `show_paint` |

## Limits

| Limit | Value |
| --- | --- |
| Frame buffer | `frame_bytes`: 8 KiB to 128 MiB, 4 MiB in the presets. It does not grow |
| Data that does not fit | `room` drops the whole room. `stats().dropped` counts it |
| Rooms of `Direct` and `Hdr` | `frame_bytes` less 4,352 bytes: 512 for the views and 3,840 for the lit block and the cascades. `Flat` has 512 bytes less |
| Items of a frame | 65,536 calls of `draw`. More are dropped and counted |
| Lamps | 32 in a picture, in 16 x 9 tiles. More are dropped and counted |
| Cascades | 4. `fit` lowers their size so that the atlas is not wider than `texture_2d` of the device |
| Samples | 1 or 4 |
| Views of a frame | one camera and `Screen` |
| Storage buffers | the vertex stage must read them. The compatibility mode of WebGPU is not supported |
| Bind groups | 4, of which a package has 1 to 3 |
| World size | positions are `F32`. At 8 km from the origin their spacing is 0.5 mm |

## Determinism

Drawing is output only. No game state may read a `Stage`, because `room` and `stats` depend on the size of the frame buffer.
