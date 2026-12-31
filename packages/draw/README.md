# draw

The drawing packages of a `Stage`: sprites and text (`Draw`, `Pen`), models (`Models`), draws from buffers of the GPU (`Streams`) and debug lines (`Gizmo`).

The design of the renderer, its textures and shaders is in [docs/renderer.md](../../docs/renderer.md). A change of this package that touches them updates it.

## Sprites and text

The images, fonts and texts come from a `Book` of the package `text`. One pipeline draws them all, so a drawing function can mix them, and each call of `batch` or `paint` is one draw.

```roc
# In a load task, with `built` from `Book.build`
made = RoccoGpu.make!(gpu, Draw.kit(config, built))?
art = Draw.handles(parts, built, made)
# Then upload the pixels: `built.pictures` and the sheets on `Pictures` to `art.pictures`, the sheets on `Fields` to `art.fields`. The README of `text` has the steps for images of packs

# An entity draws itself
Rock := { at : Store.Pose }.{
	pose = |r| r.at
	draw = |_, pen, at| pen.sprite({ image: rock, w: 2, h: 2, tint: 0xFFFF_FFFF }, at)
}

# Each turn that draws, between `begin` and `finish` of the stage
s2 = s1
	|> Draw.batch(art, Blend(0), w.rocks, alpha)
	|> Draw.paint(art, Screen, w.score, |pen, n| pen.count(gold, { value: n, decimals: 0, plus: Bool.False }, big, { x: 20, y: 40, z: 0 }))
```

- Sizes have the unit of the phase: a unit of the world, or a CSS pixel in `Screen`. The size of a text can be in CSS pixels in the world too, for names over heads.
- Colours are `U32`, sRGB with straight alpha, r in the low byte.
- Sprites and text do not write their depth. In a `Deep` view, things of the phase `Opaque` hide them.
- An icon and a glyph take the colour of the tint. A picture in a text and an emoji take only its alpha.
- Pass the values for `paint` as its argument. A function that captures values allocates.
- Pixel art (`Book.pixels`) and images of asset packs (`Book.packed`) go into the same batch as all others.
- `Draw.show_as` changes the picture of an image at run time, for example the button icons for another gamepad.
- `Draw.labels3` draws the `draw3` of a store as names over heads: far ones fade, at most a number of the nearest show, and a nearer one lies over a farther one. Each name is a draw of its own. `batch3` draws them all in one draw, in the order of the store.
- `Pen.faded` draws with a part of the strength of each colour.

### Formats

A record has 32 bytes. `Pen` writes them, and the head of `sprite.wgsl` has the table. The cells and inks of a book have 32 bytes each, and `sprite.wgsl` declares them as `Cell` and `Ink`. Bind group 1 has:

| Binding | Content |
| --- | --- |
| 0 | cells, storage |
| 1 | inks, storage |
| 2 | pictures, 2D array `Rgba8`, straight alpha: pictures, emoji and the fields of files |
| 3 | sampler |
| 4 | fields, 2D array `R8`: glyphs and icons, 128 on the outline |

The shader multiplies the texels of a picture by their alpha before it mixes them, so a page needs no premultiplied pixels.

## Models

`Models` draws the entities of any number of stores by their `Look`. It needs the pictures `Direct` or `Hdr` of `stage`. In `Flat` it draws nothing.

```roc
# In a load task, after `Stage.parts`
pose = gpu.pipeline!(Models.pose_kernel)?
handles = Models.handles(parts, RoccoGpu.make!(gpu, Models.kit(config, Library.defaults))?, pose.id)
library = Library.new(Library.defaults).builtin(Models.built_in({}))

# In one turn after that, between `turn` and `finish`
s1 = Models.fill(stage, handles)

# Each turn that draws
(models, s2) = m.models.begin(library, s1.eye_of()).batch(w.props, alpha).draw(s1, handles)
```

The loader makes the array textures of a job, then the groups of `Models.sheet_kit`, and stores them with `Models.with_sheets`. The sheets of a pack are in this order: a base colour sheet with an sRGB format, its normal map, its map of occlusion, roughness and metal. Both maps have a linear format, and both can be missing.

A sheet can start with its small levels (`first` is not 0). `Models.sheet_kit(stage, handles, sheets, 1)` gives groups that read no other level. When the large levels are there, groups with a `blur` from 1 down to 0, one in each frame, bring them in with no jump.

A model whose pack is not loaded is a box with the sizes of the look. `Models.absent` gives the id of such a model, `Troops.absent` that of a missing figure, and `Library.unwanted` tells whether the game forgot to ask for the pack. A model of the kind `Blend` has one draw for each instance, sorted by distance.

One draw shows all instances of a level of detail. It starts with the near ones, in 32 steps of distance, so the GPU lights fewer surfaces that a nearer instance covers. Shadows keep the order of the calls.

### Formats

All numbers are little endian. Colours are bytes r, g, b, a, so r is the low byte of a `U32`.

A vertex has 20 bytes. A vertex of a model with a skeleton has 28: the 8 bytes for its joints and weights come last.

| Byte | Format | Content |
| --- | --- | --- |
| 0 | 3 x snorm16 | position / `extent` of the model |
| 6 | 2 x u8 | the high 8 bits of the two numbers of the normal, octahedral |
| 8 | 2 x unorm16 | texture coordinates in the rectangle of the material |
| 12 | 4 x u8 | colour, sRGB. Alpha 0 is an opaque surface. Light goes through the others: bits 6 and 7 are the type (0 leaf, 1 solid, 2 skin, 3 hero skin) and bits 0 to 5 the opacity in parts of 63 |
| 16 | u32 | the extra word |

| Bits of the extra word | Content |
| --- | --- |
| 0 to 11 | material, 0 to 4,095, which counts from the first material of the model |
| 12 to 13, 14 to 15 | the low 2 bits of the two numbers of the normal. Number n stands for (n - 511) / 511 |
| 16 to 23 | how much of the colour of the instance or team the vertex takes, 255 for all of it |
| 24 to 31 | wind or light of the sky, see `maps` of the material. 255 without one |

`Vertex` of `assets` writes and reads a vertex.

A material has 64 bytes.

| Byte | Format | Content |
| --- | --- | --- |
| 0 | 3 x f32 | emitted light, linear. Its map is multiplied with it |
| 12 | 4 x unorm8 | base colour, sRGB |
| 16 | f32 | roughness |
| 20 | f32 | metal |
| 24 | f32 | a cutout pixel with less alpha is not drawn |
| 28 | u32 | layer of the sheet, plus 0x10000 with a base map, 0x20000 with a normal map, 0x40000 with a map of occlusion, roughness and metal, 0x80000 if red of that map is occlusion, 0x100000 if the base colour of the next layer is a map of emitted light, 0x800000 if the last byte of its vertices is wind, 0x1000000 if it is the light of the sky that reaches them. 0x2000000 if the maps are in a rectangle of the page: then the map of emitted light is in the same layer, and the bits above count the 64 texels down to it |
| 32 | 4 x f32 | rectangle in the layer: corner u, v and size u, v |
| 48 | 4 x unorm8, 3 x f32 | 0, kept for the light through the surface |

An instance record has 48 bytes. `Models.record` writes it.

| Byte | Format | Content |
| --- | --- | --- |
| 0 | 3 x f32 | position |
| 12 | 4 x unorm8 | colour, sRGB |
| 16 | 4 x f32 | rotation: quaternion x, y, z, w |
| 32 | 3 x f32 | scale x `extent`. For the built-in capsule: radius, half length, radius |
| 44 | u32 | low half: first material, 0xFFFF for none. High half: 1 for the built-in capsule, the number of a matrix for an actor or an attached model, else 0 |

A slot is the `U32` that a draw reads for each instance: 1 + the place of a record in its buffer / 16. In a buffer that has only records, record `i` has slot `1 + 3 * i`. Slot 0 stands for no record. A list for a draw must not have it.

### Models with a skeleton

`Models.actors` draws a store whose entities have an `Anim` of the package `anim`. A compute kernel, `Models.pose_kernel`, computes the joints on the GPU before the passes of the stage. `batch` draws the same models in their rest pose.

```roc
(models, s2) = m.models.begin(library, s1.eye_of())
	.batch(w.props, alpha)
	.actors_with(w.heroes, alpha, |now, hero, actor| now.attach(actor, Hero.right_hand, hero.weapon()))
	.draw(s1, handles)
```

- An actor needs a clip with as many joints as its model. While no such clip is loaded, it stands in its rest pose. In a fade to a clip that is not loaded, the old clip goes on.
- `attach` draws a model at a socket of the actor. The model has no skeleton of its own. A built-in capsule on a joint has ends that are not round when it is long.
- An actor that is not in the picture and casts no shadow costs no work on the GPU.
- Two draws in a turn may use the same handles, such as one for each view. Their actors keep their own poses. Read `Stage.eye_of` for the second `begin` from the stage that the first draw gives, or before that draw: a later read of the old stage copies it.
- The joints of all actors in a turn fit into 8,190 blocks of 8, and the blocks of a draw are rounded up to an even number. The actors after that stand in their rest pose. `Models.unposed` counts them, after a draw also those of the draws before it in the turn.
- With `Library.Config.joints` 0 there is no room for joints on the GPU. Then the packs have no skeletons.

The 8 last bytes of a vertex:

| Byte | Format | Content |
| --- | --- | --- |
| 20 | 4 x uint8 | joints |
| 24 | 4 x unorm8 | their weights, with the sum 255 |

`Handles.joints` and `Handles.keys` have the rows of the pools `Joints` and `Keys`, which the README of `anim` defines. `Handles.poses` has the matrices of a frame: three rows of 4 x f32 for each joint, for positions that are parts of `extent`. The first 16 matrices are identities that `Models.fill` writes. All pipelines of `Models` read this buffer as group 3, binding 0.

An attached model has a second record of 48 bytes behind its own: the three rows of the matrix from its mesh to the rest pose of the actor. It has the position, rotation and scale of the actor in its first record.

## Streams

`Streams` draws from buffers that a compute kernel writes. A package with kernels imports `gpu` and not `draw`. The app connects the two:

1. The package makes its buffers with the usage `Storage`, and states in its README the stride and the byte of each field of a record.
2. A load task of the app makes `Streams.kit(config)` once and passes the result to `Streams.handles`. Then it makes one group for each buffer to draw, with the handles of the buffers: `Streams.stream_group`, `Streams.mesh_groups` or `Streams.listed_group`.
3. In a turn the app puts the commands of the kernels before those of the stage. The draws then read what the kernels wrote in this turn.
4. Between `begin` and `finish` the app calls `Streams.stream`, `Streams.mesh` or `Streams.listed`.

```roc
# Bodies of 76 bytes. The word at byte 28 is less than 5 for a body that exists
s3 = Streams.stream(s2, streams, handles, library, {
	group: m.bodies_group,
	offset: 0,
	count: 4096,
	layout: { stride: 76, position: Xyz(0), rotation: Quat(12), only: Below({ offset: 28, limit: 5 }) },
	look: Look.ball(0.5, 0xFF40_80FF),
	casts: Bool.True,
})
```

- `position` is `Xyz` for three floats, `Xy` for two in the plane z = 0, or `Xz` for two on the ground y = 0.
- `origin` moves all records, for a simulation in the coordinates of its own box. Without `origin`, the records have positions in the world.
- `only` leaves out records, such as those of removed bodies.

For `listed` the kernel also writes a list of slots (usage `Vertex`) and the arguments of the draw (usage `Indirect`). The 5 words of the arguments are: number of indices, number of instances, first index, base vertex, 0. `Streams.mesh_of` gives the numbers of the mesh for each level of detail. With `casts` the shadows get the same list, so a list that was culled for the picture lacks the shadows of things outside of it.

The vertex stage reads the buffers as storage buffers: one for `stream` and `listed`, two for `mesh`. A device whose limit for that stage is 0 cannot draw them, and cannot draw `Models` either.

## Gizmo

`Gizmo` draws debug lines over the picture in the phase `Debug`: lines, arrows, axes, boxes, balls and capsules. Models hide the lines behind them. It works in all pictures.

## Limits

| Limit | Value |
| --- | --- |
| Sprites and glyphs | the room in the frame buffer, 32 bytes each. `Pen` leaves out what does not fit, a text or a number as a whole. `Stage.stats` does not count it |
| Images and glyphs of a book | 65,535 cells in one page array for pictures and one for fields |
| Inks | 255 |
| Place on a line of text | 127 em to each side of the anchor |
| Pictures | no mip levels: below half of their size they flicker |
| Sprites in 3D | they face the camera and do not turn |
| Rotation of a sprite | in steps of 1 / 65,536 of a turn |
| Actors in a frame | 65,520 joints, in whole blocks of 8 for each actor |
| `Models` | 32,767 materials in a model, and `Library.Config.materials` below 65,535 |
| Fields of `Streams.Layout` | multiples of 4, less than 1,020 bytes |
| Blended models | one draw each, no order between their own triangles |
| Built-in models | box, ball, capsule, plane and cylinder. Others come from packs |
| Objects on the GPU | made by a task. `no_handles` of `Draw`, `Marks`, `Canvas`, `Gizmo` and `Streams` draws nothing until then, and so do `Models` with an empty `Handles.kinds` |

## Marks on the ground

`Marks` draws flat pictures on the ground: rings and discs under selected things, the frame of the ground that a building takes, pictures of a book. `marks!` in `Kit.objects` makes the objects, or `Marks.kit` and `Marks.handles` in a game with no `Kit`. Keep a `Marks` of the view, and in each frame `clear` it, add the marks and `Marks.draw` it. It is drawn under all other draws with blending. A mark is flat on a plane with a normal (`Marks.slope` gives that of the land). A large mark follows the land with `draped`. With no marks there is no draw. The lists keep their memory.

Not in it: a picture that is projected on models.

## A picture that the game writes

`Canvas` is a texture that the game writes and shows in a rectangle of the screen, such as a minimap. `canvas!` in `Kit.objects` makes it. `Canvas.write` writes the RGBA bytes of a rectangle of it, and `Canvas.draw` shows it in the phase `Screen`. Write only what changes: a write uploads its bytes.

`Floor` draws a rectangle of a 2D world whose colour a paint function gives in the fragment shader, such as the areas of a map with exact edges (`Areas.Built.picture`). `Floor.kit(config, layer)` makes its objects, `gpu.make!` in `Kit.objects` does that, `Floor.draw` puts it under all that comes after the phase `Opaque`, and `Floor.write` writes a part of the data again. `examples/depot` uses it.

## Determinism

Drawing is output only. No game state reads it.
