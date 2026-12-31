# stage

The frame of a game: render passes, camera, lights, one buffer for the data of a frame, and a WGSL prelude for the shaders of other packages. The package imports no platform. Drawing packages import `stage` and not each other.

The design of the renderer, its textures and shaders is in [docs/renderer.md](../../docs/renderer.md). A change of this package that touches them updates it.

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
- A small `range` makes the picture faster, because each pixel visits only the lamps of its cluster: a column, a row and a slice in depth of the view.
- A picture has 256 lamps. The stage leaves out lamps that light nothing in the picture and does not count them. After the 256th it drops lamps and counts them in `stats().dropped`, so add the important ones first. It also drops a lamp for which the frame buffer has no room.
- Lamps cost bytes only in a frame that has them: 464 for the first 32 lamps together, 328 more for each 32 after them, and 48 for each lamp.
- Lamps cast no shadow and light the back of a wall too.

## Shadows

| `shadows` | For | The cascades |
| --- | --- | --- |
| `Cascades({ count, size, far })` | a camera near the ground | from the eye to `far`, the first ones small |
| `Ground({ count, size, far, low, high })` | a camera above the land: strategy, city building | around the land in the picture, between the heights `low` and `high` |

From above, the first of `Cascades` have nothing in them, and each caster is drawn once for each cascade. `Ground` follows the height and the zoom of the camera, so one cascade is enough, and its casters are only those around the picture. Give `low` and `high` of the land with what stands on it: what is outside of them can lose its shadow at the edge of the picture. When the camera sees the horizon, the cascade reaches to `far` and its shadows are coarse: use `Cascades` there.

`Stage.above` is the config for such a camera:

```roc
picture = { ..Stage.above, shadows: Ground({ count: 1, size: 2048, far: 400, low: -4, high: 30 }) }
```

It draws with 1 sample into a picture of 1.4 times the width and height of the target, and blends 4 places for each pixel. Thousands of small figures have edges in almost every pixel, where 4 samples cost more than twice the pixels do. A scene with few and large models is faster with 4 samples at scale 1, as in `solid`. The README of [troops](../troops/README.md) has the times.

On a phone, use `Stage.light_above`. It has no bloom, 4 samples at scale 1 and a shadow map of 1536. The GPU of a phone keeps the samples in its own memory, so they cost less there than a larger picture.

The cascades of the sun move in whole texels, so the edges of shadows do not flicker when the camera moves or turns. The last tenth of each cascade blends into the next one, and that of the last cascade fades out. A caster of `Cascades` has a shadow if its distance toward the sun is less than the reach `far`. The size of a cascade of `Ground` changes in steps of 19%, so a small move of the camera keeps the texels.

## Veil

The veil darkens the ground, and all that stands on it, in cells: what a player of a strategy game does not see, or the shadows of clouds.

```roc
config = Stage.fit({ ..Stage.solid, veil: Stage.veil_over({ x: 0, z: 0, cell: 2, width: 256, height: 256 }) }, caps)

# In a turn, when the cells change: a byte for each, rows of x one after the other in z.
stage2 = stage.turn().veil(shown)
```

`light_surface` multiplies the light of a surface with the veil over its x and z: 0 is dark, 255 full light. The GPU blends the cells that are beside each other. So the land of `terrain`, the models of `draw` and the figures of `troops` are dark in the same places. `navgrid.Sight` gives such bytes.

The veil does not darken what has no `light_surface`: sprites, text, particles, water, marks, the glow of a material and the sky. A game leaves out or dims these itself. A config with no veil has the same shaders and kit as a stage without this part.

## Haze

`haze: Stage.haze_over({ near, far, colour })` lets all that has `light_surface` take a colour with the distance from the eye, from `near` metres on, and `colour` alone from `far` on. Give it the colour of `clear` (sRGB, r in the low byte), and a `far` below the end of the land: then the player sees no edge of the world, and the land and the figures on it fade alike.

```roc
picture = { ..Stage.solid, clear: { r: 0.62, g: 0.76, b: 0.88, a: 1 }, haze: Stage.haze_over({ near: 150, far: 1450, colour: 0xFFE0_C29E }) }
```

The haze does not cover what the veil does not darken either. A config with no haze has the same shaders as a stage without this part.

## Reflections of the sky

`shine: Stage.sky_shine` gives smooth and metal surfaces a reflection: the `up` or the `down` of `Ambient` by the direction of the reflection, with a sharp horizon on a mirror and a soft one on a rough surface. At a flat angle, surfaces reflect more.

```roc
picture = { ..Stage.solid, shine: Stage.sky_shine }
```

It needs no texture and no pass. `shine: Stage.sky_map` takes the light of a real sky in its place, for matte surfaces and for reflections. Put a panorama (`.hdr`) into the folder of a pack and give its bytes to `sky` in each turn, which writes them only when they change:

```roc
picture = { ..Stage.solid, shine: Stage.sky_map }
white = { x: 1, y: 1, z: 1 }
lit = |stage, library| match library.data(Art.evening) {
	Ok(map) => stage.sky(map).light(Ambient({ up: white, down: white }))
	Err(NotReady) => stage
}
```

The colours of `Ambient` scale the map, so a game can make it darker toward the night. A white map gives the picture of `sky_shine`. Without `shine` a reflection has the light of a matte surface, so metal looks flat. A config with no `shine` has none of its code.

## Light through surfaces

`through: Stage.light_through` lets light through the leaves, the wax and the skin of a pack, from the sun and from lamps. The materials say how, with `scatter` in the options of the package [gltf](../gltf/README.md). A leaf with the sun behind it glows, and skin has no hard line between light and shadow.

A shader of your own sets `through` before it calls `light_surface` (`through.wgsl`). A config without it has the same shaders as a stage without this part, and the same materials are solid.

## Phases

| Phase | Space | Depth test | Order |
| --- | --- | --- | --- |
| `Casters` | world, once for each cascade | `LessEqual`, writes | calls |
| `Opaque` | world | `GreaterEqual`, writes | calls |
| `Ground` | world | `Greater`, writes | calls |
| `Sky` | world | `GreaterEqual` | calls |
| `Blend(distance)` | world | `GreaterEqual` | far first, then calls |
| `Debug` | world | `GreaterEqual` | calls |
| `Over` | world | none | calls |
| `Screen` | CSS pixels from the top left | none | calls |

The depth of the world is 1 at the near plane and 0 at infinity. There is no far plane. A sky at infinity has the clip depth 0. The depth of a cascade is 0 at the side of the sun and 1 at the far side.

`Ground` is for the land under all solid things. The GPU then lights only the land that they do not cover. `terrain` uses it. In `Flat`, draw a ground in `Opaque` before the things on it.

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

`write_texture` writes a rectangle of a texture of the app before all passes, also on a turn that draws nothing.

The alignment of a room is the size of its record, so `instance_index * (size / 16)` is the place of a record in `records`. A pipeline with no group 1 has an empty list there, `[]`.

`Stage.no_parts` with `install` gives a stage that writes its whole list, for tests with no GPU.

## Bind groups

| Group | Binding | Content | Stages |
| --- | --- | --- | --- |
| 0, view: `Flat`, `Casters`, and `Over` and `Screen` of `Hdr` | 0 | `view`, uniform of 256 bytes, dynamic offset | both |
| 0, lit: the main pass of `Direct` and `Hdr` | 0 | `view`, as above | both |
| | 1 | `lit`, uniform of 352 bytes, dynamic offset | fragment |
| | 2 | the shadow atlas, a depth texture | fragment |
| | 3 | comparison sampler, `LessEqual` | fragment |
| | 4 | `lamp_words`, the frame buffer as read-only storage with a stride of 16 bytes | fragment |
| | 5 | with a veil: its texture, `R8` | fragment |
| | 6 | with a veil: a linear sampler | fragment |
| | 8 | with `sky_map`: the map, `Rgba16Float`, 128 x 128 with 4 levels | fragment |
| | 9 | with `sky_map`: a linear sampler | fragment |
| | 10 | with `sky_map`: the 9 colours of the matte light, uniform of 144 bytes | fragment |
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
| the next multiple of 256 | lit block, not in `Flat` | 352 |
| after it | masks and lamps, in a frame with lamps | see below |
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

### The lit block, 352 bytes

| Offset | Field in WGSL | Content |
| --- | --- | --- |
| 0 | `sun` | unit direction to the sun, the number of cascades |
| 16 | `sun_colour` | linear colour, the side of a cascade in texels |
| 32 | `sky_up` | linear light from above, 0 |
| 48 | `sky_down` | linear light from below, 0 |
| 64 | `splits` | where each cascade ends, as distances along the view |
| 80 | `lamp_count`, `tan_x`, `tan_y`, `lamps_at` | lamps (`u32`), half the picture at distance 1, the place of the masks in the frame buffer / 16 (`u32`) |
| 96 | `cascades` | 4 matrices like `to_clip` |

`lamp_words` is the frame buffer. From `lamps_at` on it has these parts, in a frame with lamps:

| Content | Size |
| --- | --- |
| masks with a bit for each lamp: 32 columns from the left, 18 rows from the top, 32 slices in depth. A lamp counts for a pixel when it has its bit in all three | a word for each 32 lamps in each mask |
| the first word with a bit for each slice, and in the high half the last one | 32 words, filled up to 16 bytes |
| lamps in the order of their depth: position relative to the eye and range, colour and cosine of the outer angle (-2 for a point lamp), direction and cosine of the inner angle | 48 bytes each |

Each doubling of the distance along the view has four slices. The first one ends at 1.25, and the last one starts at 224.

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
| `light_surface(s) -> vec3<f32>` | the light of the sky, the lamps and the sun on a surface, with the shadow of the sun, the veil and the haze |
| `light_lamps(s, to_eye) -> vec3<f32>` | the light of the lamps on a surface |
| `sky_light(s, to_eye) -> vec3<f32>` | the light of the sky on a surface, with reflections if the config has `shine` |
| `light_from(s, to_eye, to_light, colour) -> vec3<f32>` | the light of one source |
| `sun_shadow(at, normal) -> f32` | the part of the sunlight that arrives. `normal` has length 1 |
| `cascade_shadow(i, from_eye, normal) -> f32` | the same from cascade `i`, for `sun_shadow` |
| `struct Lit`, `lit`, `lamp_words`, `shadow_atlas`, `shadow_sampler` | the bindings of the lit group |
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
| Rooms of `Direct` and `Hdr` | `frame_bytes` less 1,888 bytes for the views, the lit block and the cascades, and less the bytes of the lamps. `Flat` has 512 bytes less |
| Items of a frame | 65,536 calls of `draw`. More are dropped and counted |
| Lamps | 256 in a picture. More are dropped and counted |
| Cascades | 4. `fit` lowers their size so that the atlas is not wider than `texture_2d` of the device |
| Samples | 1 or 4 |
| Veil | one, of at most `texture_2d` cells a side. `veil` writes all of its cells. None in `Flat` |
| Views of a frame | one camera and `Screen` |
| Storage buffers | the vertex stage must read them. The compatibility mode of WebGPU is not supported |
| Bind groups | 4, of which a package has 1 to 3 |
| World size | positions are `F32`. At 8 km from the origin their spacing is 0.5 mm |

## Determinism

Drawing is output only. No game state may read a `Stage`, because `room` and `stats` depend on the size of the frame buffer.
