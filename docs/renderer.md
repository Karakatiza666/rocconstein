# The renderer: textures, materials, shaders and passes

This document describes how rocconstein draws a frame, and how pictures of the author become texture maps. It has the parts that exist and the parts that are planned.

| Mark | Meaning |
| --- | --- |
| exists | in the packages today |
| partly | some of it is in the packages, the text says which part |
| planned | designed here, not written. Names in Roc examples of planned parts can change |

A change of the renderer, of a shader, of a material or of the texture bake updates this document in the same commit.

Times are GPU times of a probe scene at 1904 x 1071 pixels: 720 balls on a ground, with the light code of `stage`. "Laptop" is an AMD Radeon 890M in the browser. "Pixel" is a Pixel 8 Pro (Mali-G715) with wgpu-native and no window. Both had a varying clock, so differences below 0.3 ms on the laptop and 0.5 ms on the Pixel are noise. The section [Budgets](#10-budgets) lists what has no measurement.

## 1. Goals

| Goal | Rule that follows |
| --- | --- |
| A light renderer that goes far | one forward pass, few pipelines, one colour target |
| A game pays for what it uses | an optional part brings its shader code, bindings and targets with it. `haze_over` and `veil_over` work this way today |
| Textures come from baked sets | no picture of one object is loaded alone at run time |
| Work that rarely changes leaves the frame | see section 7 |
| Phones are first-class | the main pass stays inside the tile memory of the GPU |

## 2. A frame

```
 CPU                       GPU
 lamps in masks,           1  bake        ground tiles that changed            partly
 instances, poses    ->    2  shadows     cascades of the sun                  exists
                           3  skin light  light of hero heads, then 2 blurs    planned, only with a near hero
                           4  main        opaque, cutout, ground, blended      exists
                           5  bloom       7 small passes                       exists, `Hdr` only
                           6  display     tone curve, text and panels          exists
```

| Property | Value today | Where |
| --- | --- | --- |
| Kind of renderer | forward, lamps in clusters: masks for 32 columns, 18 rows and 32 slices in depth, a bit for each lamp | `packages/stage/Lamps.roc`, `light_lamps` in `packages/stage/light.wgsl` |
| Colour target | `Direct`: the screen format with the tone curve in the shader. `Hdr`: `Rg11b10Float`, or `Rgba16Float` on a device without it | `packages/stage/Stage.roc` |
| Depth | `Depth32`, reversed, infinite far plane | `packages/stage/Stage.roc` |
| Samples | 1 or 4. The targets with 4 samples are transient: they stay in tile memory where the device can | `packages/stage/Stage.roc` |
| Lights | 1 sun, sky light from above and below, 256 lamps (points and spots) | `packages/stage/light.wgsl` |
| Shadows | sun only, 1 to 4 cascades, 3 x 3 filter | `sun_shadow` in `packages/stage/light.wgsl` |

### 2.1 Decisions about the passes

| Question | Decision | Reason |
| --- | --- | --- |
| Forward+ or deferred | Forward+ | one target, MSAA works, few bytes for each pixel in tile memory |
| Lamps | clusters for all games, with masks from the CPU and no kernel | one way to maintain, no pass, fewer bytes in a frame, see 2.4 |
| Depth pass before the main pass | none | near to far without it is the fastest on both, see 2.3 |
| Order of opaque draws | near to far in 32 steps of distance inside each mesh (`Buckets.step_of` in `packages/draw/Buckets.roc`). The ground comes last (`Ground` in `packages/stage/Stage.roc`) | 1.5 ms on the laptop and 1.9 ms on the Pixel, against far to near |
| Colour targets in the main pass | one | on the laptop two targets need 2.3 times as long |
| Compatibility mode of WebGPU | not supported | the vertex shaders read storage buffers |

| Main pass, ms | Laptop | Pixel |
| --- | --- | --- |
| `rgba8`, tone curve in the shader, 1 sample | 2.6 | 3.0 |
| `rgba8`, tone curve in the shader, 4 samples | 5.3 | 3.2 |
| `rg11b10ufloat`, 4 samples | 5.1 | 2.8 |
| `rgba16float`, 4 samples | 7.7 | 3.4 |
| 2 x `rgba16float`, 4 samples | 12.0 | 3.7 |
| near to far | 5.3 | 3.5 |
| far to near | 6.9 | 5.4 |
| far to near, with a depth pass before | 8.5 | 5.2 |

4 samples are nearly free on the Pixel, so phones keep them.

Bits for one pixel in tile memory, colour only, 4 samples. Arm gives 256 bits for Mali-G715:

| Form | Bits | |
| --- | --- | --- |
| `Direct`, `rgba8` | 128 | inside |
| `Hdr`, `rg11b10ufloat` | 128 | inside |
| `Hdr`, `rgba16float` | 256 | at the limit |
| 2 x `rgba16float` | 512 | over the limit. The GPU can take smaller tiles |

### 2.2 Weak devices

A preset of `Stage` is the choice of the game.

| Step | What goes | State |
| --- | --- | --- |
| 1 | `Hdr` to `Direct`: no bloom, no display pass | exists, `Stage.light_solid`, `Stage.light_above` |
| 2 | `scale` below 1, or 1 sample | exists |
| 3 | no `hero` in the config: hero skin becomes plain skin | planned |
| 4 | sets without their largest level | planned |

### 2.3 Left out on purpose

| Left out | Reason | What would change the choice |
| --- | --- | --- |
| Depth pass before the main pass | It needs all vertices twice. Behind it far to near takes 8.5 ms on the laptop and 5.2 ms on the Pixel. Near to far without it takes 5.3 and 3.5 ms | an effect that reads the depth before the main pass, such as ambient occlusion of the screen. Or a game whose fragments stay the largest cost after sorting |
| Lookup texture for skin | The formula in the shader costs no measurable time on both devices. A texture needs a binding in each pipeline, a file or a bake, and one more read for each pixel | a skin profile that the formula cannot give, or a device where the formula shows in the measurement |

### 2.4 Lamps

```
 CPU: a mask for each part of the view, a bit for each lamp         pixel: 3 reads and 2 "and"

 32 columns  | 32 slices in depth, 4 for each doubling              column  0110...
 18 rows     | lamps in the order of their depth               ->   row     0101...   ->  lamp 1
                                                                    slice   1100...
```

A lamp has its bit in a mask when its sphere reaches into that part of the view. So a pixel visits only the lamps whose box on the screen and in depth holds it. The order by depth keeps the bits of a slice in few words, and the frame tells the first and the last of them (`packages/stage/Lamps.roc`, `light_lamps` in `packages/stage/light.wgsl`).

| Main pass, ms | Laptop | Pixel |
| --- | --- | --- |
| 0 lamps: 16 x 9 tiles, masks | 3.4, 3.4 | 4.5, 4.7 |
| 1 lamp: tiles, masks | 3.4, 3.4 | 4.9, 5.0 |
| 8 lamps: tiles, masks | 3.3, 3.4 | 5.7, 5.0 |
| 32 lamps: tiles, masks | 3.4, 3.4 | 7.4, 6.4 |
| 256 lamps in a field: kernel, masks | 4.7, 4.6 | 7.8, 6.1 |
| 256 in two rows along a street: kernel, masks | 9.0, 9.3 | 19.6, 19.3 |
| 256 in 8 rows across the view: kernel, masks | 5.1, 4.7 | 9.4, 7.6 |
| 256 at many depths behind one part of the screen: kernel, masks | 5.8, 5.8 | 9.7, 8.8 |
| 256 that reach 16 m each: kernel, masks | 13.4, 14.3 | 30.3, 33.8 |

"Kernel" is a compute pass that tests each lamp against each of 16 x 9 x 24 clusters. It wins clearly only in the last row, by 7 to 20 % on the laptop and 12 % on the Pixel. Differences below 0.5 ms are noise. There the corners of the boxes, which the lamp does not reach, count. In such a scene both forms are too slow for a phone, so give lamps a small `range`.

| Lamps that move | 0 | 8 | 32 | 256 |
| --- | --- | --- | --- | --- |
| CPU time of a frame on the Pixel, native | 0.001 ms | 0.003 ms | 0.006 ms | 0.03 ms |
| CPU time of a frame on the laptop, wasm32 | 0.002 ms | 0.007 ms | 0.014 ms | 0.08 ms |
| Allocations in a frame | 0 | 0 | 0 | 0 |
| Bytes of the frame buffer with the lit block | 352 | 1,200 | 2,352 | 15,392 |

A picture has 256 lamps. The stage leaves out lamps outside of the picture first. It then drops those after the 256th call, and those for which the frame buffer has no room. `stats().dropped` counts them, and `boink dev` tells it once in `fault`.
| Refraction in water | It reads the picture behind the water, so the main pass has to stop and copy its target. A phone then leaves tile memory twice. The cover by depth already shows the bed | a game with a camera close to clear water |
| Planar reflection | It draws the scene a second time for each level of water. The sky of `light_surface` gives most of the look | still water that must show a building or a ship |
| Waves that move the vertices of water | The samples of far tiles are metres apart, and the line of the shore would move with the level of detail | a sea with high waves near the camera, on a grid of its own |

## 3. Sets of texture maps

### 3.1 What a set is

A set is a small group of array textures that share their UV coordinates. Each layer of the array is a page. All maps of a set have the same pages with the same places. The build bakes sets, and a draw binds one set.

```
 set "village", kind Pbr
             page 0                     page 1            page 2
 colour   [ barrel | crate | sign ]   [ stone wall ]   [ planks ]
 normal   [ barrel | crate | sign ]   [ stone wall ]   [ planks ]
 surface  [ barrel | crate | sign ]   [ stone wall ]   [ planks ]
             several materials          a tiling material has a whole page
```

Exists (`packages/gltf/Sheets.roc`):

| | |
| --- | --- |
| Unit | a set for each kind and pack. A model with a texture that repeats has pages of the size of its largest texture, so models with other sizes are in another set |
| Place of a material | a rectangle in a page, or a whole page |
| A map that no material of a set has | not there, or 1 texel |
| A map that one material of a set lacks | its place in the page is empty |
| Limit | 256 pages. A model with more stops the build with its name |

### 3.2 Atlas or array

Both. A page is an atlas and the pages are an array.

| Case | Form | Reason |
| --- | --- | --- |
| UV stays in 0 to 1, small texture | rectangle in a page | many materials for one binding, few unused texels |
| UV leaves 0 to 1 (walls, planks) | whole page, sampler `Repeat` | an atlas is an anti-pattern here. The shader must wrap by hand, and wide filters read the neighbour |
| Trim sheet | whole page | it repeats in one direction |
| Texture as large as a page | whole page | the same cost |
| Ground | tiles around the camera, see 3.8 | the map is larger than any page |
| One texture for each material, chosen in the shader (bindless) | not used | not in the core of WebGPU. Browsers have it as an experiment |

The build reads the UV coordinates of the meshes and finds the first two cases (exists). The author can ask for a whole page with `tile: True`.

### 3.3 Kinds

The kind of a set says which maps exist. A set has no map that its kind does not use.

| Kind | Maps | Bytes for a texel in blocks | For | State |
| --- | --- | --- | --- | --- |
| `Colour` | colour | 1 | plain props, foliage without relief | exists (`packages/gltf/Sheets.roc`) |
| `Pbr` | colour, normal, surface | 3 | materials with relief, a map of roughness or a map of scatter weight | exists. A map that no material of the set has is 1 texel |
| `Pixels` | colour, no smaller levels | 4 | sprites and pictures of text | exists (`packages/gltf/Atlas.roc`, `packages/text`) |
| `Field` | one channel | 1 | glyphs of text | exists (`packages/text`) |

Materials with subsurface scattering (SSS) need no kind of their own. They have the same three maps as `Pbr`, and the weight has a place in the surface map that costs no memory (see 4.2). So skin, a cape and armour can share one `Pbr` set.

Both kinds of models use the same pipelines. A bit in the row of the material says which maps to read. A `Colour` set binds a texture of 1 texel for the other maps. So a kind adds no pipeline and no shader variant.

Sets decide how many draws can be one. A mesh has one draw for all its instances, and a binding holds one set. A material number in each vertex selects the row of the material, so one draw can have many materials of one set (exists, `packages/draw/model.wgsl`).

| A creature with skin and armour, ms | Laptop | Pixel |
| --- | --- | --- |
| 2,000 far: 1 set, 1 draw | 4.2 | 8.5 |
| 2,000 far: 2 draws | 5.1 | 8.6 |
| 100 near: 1 set, 1 draw | 4.1 | 5.0 |
| 100 near: 2 draws | 4.4 | 5.2 |

The laptop column of this table is wgpu-native. In the browser 2,000 far need 5.7 and 5.8 ms. Rule: all materials of one model go into one set.

### 3.4 How a material finds its set

```
 materials of one model in the .glb
   | the maps they have together
   v
 no map ------------------------------------> no set: constants in the row of the material
 colour only -------------------------------> Colour
 normal, surface or a map of weight --------> Pbr, for all materials of the model
   | the author named a set?
   v
 same kind      -> goes in
 poorer kind    -> goes in. The build prints the bytes that it wastes
 richer kind    -> the build stops with a message. It drops no map silently
```

The message of the last case: `art/props/kit.glb: the material "Wood" has a normal map, and the set "signs" is of the kind Colour. Give it a set of the kind Pbr, or remove the map.`

A map with one value everywhere counts as no map (exists, `folded` in `packages/gltf/Coat.roc`). The build puts the value into the row of the material:

| Map | Goes into | Stays a map when |
| --- | --- | --- |
| colour | the base colour | |
| roughness and metal | the two numbers | |
| normal | nothing, because it is flat | it leans |
| occlusion | nothing, because it is white | it is darker than white |
| glow | the emitted light | |

The build looks only at PNG files whose size is small for their pixels. It does not look into a JPEG.

All of the picture exists (`rule_of` and `kind_for` in `packages/gltf/Sheets.roc`). A file names its set, and not a single material, because all materials of a model are in one set.

Default: one set for each kind in each pack. A set with a name and no `kind` is `Pbr` when one of its models needs that. A set belongs to one pack, so it loads and leaves with the pack. Other packs use it with `needs`.

### 3.5 Objects without a texture

The author gives a colour and nothing else: the base colour of the material, a colour for each vertex, or the colour of the instance in the game.

```roc
Look.ball(1, 0xFF30_80E0)
```

No UV, picture or set is necessary. The colour is a constant in the row of the material, in the vertices or in the instance. A swatch in a map was the alternative.

| | Constant (the design) | Swatch in a map |
| --- | --- | --- |
| The author writes | a colour | a colour |
| Cases in the shader | none more. The product of the three colours exists for textured objects too, and a bit of the row skips the maps | none more. But the bit must stay, because a `Colour` set has no normal and surface map |
| Cases in the build | none: a material without maps goes into no set | a page of swatches, UV coordinates for meshes that have none, and a rule for the smaller levels |
| Colours that the game chooses | the same way, in the instance | a second way, because a map is made in the build |
| Built-in shapes, with no pack | work | need a map that is always loaded |
| Change of a colour in development | a new row | a new page |
| GPU time, laptop and Pixel | 4.4, 2.7 ms | 4.3, 2.3 ms, which is noise |

So the constant has fewer cases for the same line of the author. `banners`, `muster`, `drove` and `herd` have models without textures and load no set for them.

### 3.6 Sprites, text, particles, crowds

| Object | Surface from | State |
| --- | --- | --- |
| Sprites, images of a panel | `Pixels` pages of a pack | exists |
| Text | `Field` pages, and a page of pictures only when a book has one | exists |
| Particles | a constant colour | exists |
| Particles with a picture | a rectangle of a `Colour` set | planned |
| `troops` | the materials and sets of `draw` | exists |

### 3.7 Size, padding and levels

Exists. `room_of` and `laid` in `packages/gltf/Sheets.roc` place the rectangles, `files.zig` in `hostlib/pack` of roc-boink fills them, and `less_of` in `packages/draw/model.wgsl` limits the filter.

| Property | Value |
| --- | --- |
| Side of a page | 1024 by default, the option `page` of the plugin. If all is in one page of rectangles, the page is cut to them |
| Different sizes in one set | as rectangles. A model with one map of 1024 and eight of 256 needs 2.8 MB for each role. With all of them at 1024 it needed 12.6 MB |
| Place of a rectangle | sides and corners are multiples of 64 texels, so a block of 4 x 4 has one material down to level 4 |
| Padding | 8 texels on each side, filled from the edge of the material. They take room from the texture: 256 texels become 240 |
| A texture with a side below 64 texels | is often a list of colours. It keeps each texel, and the padding lies outside of it |
| Order of the rectangles | by size, then by the order in the files. Another picture of the same size moves nothing |
| Emitted light | below its base colour in the same page. For a whole page it is the next page |
| Levels | in a rectangle the shader makes the step between two pixels 8 texels at most, so no filter leaves the padding (`tests/sets/filter.sh`). Whole pages use all levels |
| Price of that limit | a texture of 256 texels in a rectangle that is less than 32 pixels wide on the screen can flicker |
| Filter | linear, anisotropy 4 (`packages/draw/Models.roc`) |

### 3.8 The ground

The ground does not fit a page, so its set is an atlas of tiles around the camera. The colour part is in `packages/terrain/Baked.roc`. The surface part is planned (R9).

| Property | Value |
| --- | --- |
| Level | 8 x 8 tiles of 128 texels, each level with half the texel size of the next |
| Tile | a border for the filter. A table says which tile is where |
| Work in a frame | at most 24 tiles. A coarser tile shows until a finer one is ready |
| Redraw | when the camera needs a new tile, or when the map changes. `repaint_in` draws only the tiles of the changed boxes again |
| Colour tile | paint in linear light, and the weight of the material below it |
| Surface tile, planned | normal x, normal z, roughness, occlusion. Same table, same budget |
| Memory of one `Rgba8` atlas | 32 MB for levels of 1024 (2048 x 4096 texels), 8 MB for levels of 512 |

| Ground of `banners`, 1920 x 1080, laptop | Main pass, ms |
| --- | --- |
| no paint | 2.2 |
| paint computed for each pixel | 4.9 |
| paint from the atlas | 4.1 |

The atlas saves 0.8 ms here. Its cost is the search of the level and the tile (0.65), the colour (0.6) and the roughness (0.45). The longest frame of all passes while the camera moves and tiles are drawn is 8.1 ms. The times are from before the draws went near to far.

Painted layers of ground, such as grass or gravel, are whole pages of a `Pbr` set (planned). The bake of a tile reads them. The main pass reads only the tiles.

### 3.9 What the kinds save

Computed memory on the GPU in block formats, all levels. BC and ASTC 4x4 have equal sizes, so the web on a desktop and the Pixel 8 Pro need the same. A device without block formats needs 4 times as much.

| Assets | One mixed set | Sets by kind | Saved |
| --- | --- | --- | --- |
| `cove`: 1 plain material of 1024, 4 full ones of 256, 1 glow | 6.6 MB | 2.7 MB | 59 % |
| A level: 10 plain and 30 full materials of 1024 | 167.8 MB | 139.8 MB | 17 % |
| 60 plain props of 512, 10 full materials of 1024 | 104.9 MB | 62.9 MB | 40 % |

| Fill of the maps | colour | normal | surface |
| --- | --- | --- | --- |
| `cove`, one mixed set | 84 % | 16 % | 16 % |
| `cove`, `Colour` set | 100 % | no map | no map |
| `cove`, `Pbr` set | 100 % | 80 % | 80 % |

## 4. Maps and channels

### 4.1 Layout

| Map | R | G | B | A | BC | ASTC devices | No blocks |
| --- | --- | --- | --- | --- | --- | --- | --- |
| colour | red, sRGB | green | blue | only with a cutout or blending | BC7 sRGB | 4x4 sRGB | `rgba8` sRGB |
| normal | x | y | none | none | BC5 | EAC RG11 | `rgba8` |
| surface | occlusion | roughness | metal, or the weight of SSS | none, or 255 - weight | BC7 | 4x4 | `rgba8` |

The formats and the channels exist (`packages/assets/Pack.roc`, `light_of` in `packages/draw/model.wgsl`, `weight_of` in `packages/stage/through.wgsl`).

| Extra input | Place |
| --- | --- |
| Glow in colour | one more place in the colour map of the same set. In a `Pbr` set the other two maps are empty there. Today: the layer after the base colour |
| Height | not for models. Ground layers can have it in alpha of `surface`, to mix layers in the bake (planned) |
| z of the normal | computed in the shader |

### 4.2 The place of the SSS weight

| Maps of the material | Place of the weight |
| --- | --- |
| a weight, no map of metal (skin, wax, leaves) | the channel of metal. The row has metal 0 |
| a weight and a map of metal (skin and armour painted in one material) | alpha of surface, stored as 255 - weight |
| a weight that is equal everywhere | the row of the material, no channel |

The build chooses (exists, `set_of` in `packages/gltf/Sheets.roc`): the number `metallicFactor` 0 says that there is no metal. Two bits in the row of the material tell the shader. There is one shader and one pipeline for all three, and they mix in one page.

Block formats of the engine have 1 byte for a texel, with 2, 3 or 4 channels. So folding saves no memory in blocks. It only moves the error. WebGPU has no 8-bit format with three channels.

| Place of the weight | Memory of 3 maps, blocks / none | Mean error of the normal | occlusion | roughness | weight |
| --- | --- | --- | --- | --- | --- |
| no weight | 3 / 12 bytes | 1.2, 1.4 degrees | 43.5, 41.4 dB | 41.2, 39.8 dB | |
| third channel of the normal | 3 / 12 | 2.3, 2.7 | 43.5, 41.4 | 41.2, 39.8 | 41.9, 39.6 dB |
| alpha of surface | 3 / 12 | 1.2, 1.4 | 40.7, 39.6 | 36.2, 36.0 | 42.5, 42.3 |
| channel of metal | 3 / 12 | 1.2, 1.4 | 43.6, 41.2 | 41.2, 39.5 | 43.3, 41.5 |

The first number is for BC and the second for ASTC devices. More dB is better. The third channel makes the normal worse because the map must leave BC5 and EAC RG11. Those formats keep each channel in its own half of the block.

Skin and armour in one material. The error on the armour, where the weight is 0:

| Alpha holds | occlusion | roughness | metal |
| --- | --- | --- | --- |
| nothing | 43.7, 41.4 dB | 41.2, 39.8 dB | 49.2, 52.7 dB |
| the weight, 0 on armour | 40.8, 39.9 | 36.2, 36.1 | 73.1, 78.2 |
| 255 - weight, 255 on armour | 43.7, 41.4 | 41.2, 39.8 | 49.2, 52.7 |

Each block chooses its own mode. So with 255 on armour only blocks with skin pay for the fourth channel.

Time of a frame with creatures, half skin and half armour:

| ms | 1 near | 100 near | 100 far | 2,000 far |
| --- | --- | --- | --- | --- |
| Laptop (browser): no SSS | 1.8 | 4.7 | 1.7 | 5.6 |
| 1 material, weight in alpha, 1 draw | 1.8 | 4.7 | 1.7 | 5.6 |
| 2 materials, 2 draws, 2 pipelines | 1.8 | 4.9 | 1.8 | 5.8 |
| 2 materials, 1 draw | 1.9 | 4.8 | 1.6 | 5.7 |
| Pixel: no SSS | 0.7 | 4.9 | 0.7 | 8.3 |
| 1 material, weight in alpha, 1 draw | 0.8 | 5.0 | 0.8 | 8.5 |
| 2 materials, 2 draws, 2 pipelines | 0.8 | 5.2 | 0.8 | 8.6 |
| 2 materials, 1 draw | 0.8 | 5.0 | 0.8 | 8.5 |

So alpha brings no speed against two materials in one draw. It brings a free border between skin and metal inside a triangle.

### 4.3 Alpha of the colour map

The build takes alpha from the picture only for a material with a cutout or blending (exists, `seen` in `packages/gltf/Sheets.roc`). For all others alpha is 255, which costs no quality. The author does not choose.

| Format | Alpha costs memory | Alpha costs quality |
| --- | --- | --- |
| BC7, ASTC 4x4 (used) | no, 1 byte for a texel in both cases | yes: a cutout costs 2 to 6 dB, a soft alpha 1 to 5 dB |
| `rgba8` (used without blocks) | no | no |
| BC1, ETC2 RGB (not used) | yes: 0.5 bytes without alpha, 1 byte with it (BC3, ETC2 RGBA) | the 0.5 byte formats are worse for all materials |

### 4.4 The vertex

Exists: `packages/assets/Vertex.roc`, `packages/draw/model.wgsl`, and `hostlib/pack/row.zig` of roc-boink. A vertex has 20 bytes, and 28 with a skeleton.

The types exist, but hero skin still looks as skin. The movement of wind is planned: it is only in the pack.

| Byte | Format | Content |
| --- | --- | --- |
| 0 | 3 x snorm16 | position / `extent` of the model |
| 6 | 2 x u8 | the high 8 bits of the two numbers of the normal, octahedral |
| 8 | 2 x unorm16 | texture coordinates in the rectangle of the material |
| 12 | 4 x u8 | colour, sRGB. Alpha: opacity and type, see below |
| 16 | u32 | extra word, see below |
| 20 | 8 bytes, only with a skeleton | joints and weights |

Alpha of the colour, `a`:

| Value | Surface | Values of opacity |
| --- | --- | --- |
| 0 | opaque, no SSS | none |
| 1 to 63 | `Leaf` | 63 |
| 64 to 127 | `Solid`: wax, jade, ice | 64 |
| 128 to 191 | `Skin` | 64 |
| 192 to 255 | hero skin, see 6.1 | 64 |

Bits 6 and 7 are the type, and the opacity is `f32(a & 63) / 63`. A leaf has at least 1 of 63. The type goes to the fragment shader flat, in the high half of the word with the material number. The opacity is interpolated and multiplied with that of the instance.

The extra word:

| Bits | Content | Without a value in the file | To the fragment shader |
| --- | --- | --- | --- |
| 0 to 11 | material, counted from the first one of the model | 0 | flat, as the number of the row |
| 12 to 15 | the low 2 bits of the two numbers of the normal | | no. The vertex shader makes the normal |
| 16 to 23 | team share: the part of the surface that takes the colour of the instance or team | 255 | no. The vertex shader multiplies the colours |
| 24 to 31 | wind or occlusion. Two bits in the row of the material say which one | 255 | occlusion interpolated. Wind stays in the vertex shader |

No bit is spare. The material number has 12 bits, 4,096 materials for a model, and more stop the build. A later feature may take more of these bits.

| Decision | Reason |
| --- | --- |
| Hero skin is a type | one material and one draw can have a hero face, plain hands, armour and a cape. The same head is plain skin while it is small in the picture, see 6.1 |
| A surface without SSS has no opacity in its vertices | glass and fades take it from the material, the colour map or the instance. A transparent material with an alpha below 1 in `COLOR_0` gives a warning that names the file |
| 0 is opaque, not 255 | 255 is hero skin. A writer of vertices calls `Vertex.alpha(Opaque)` |
| 63 steps of opacity | the error is at most 0.8 %. The GPU interpolates between vertices without steps, so no bands appear. Fine alpha belongs in the colour map |
| Normal in 2 x 10 bits, best of the 4 nearest values | 2 x 8 bits show in a reflection, see below. 2 x 16 bits need 24 bytes, which is 20 % more to read for each vertex of `muster` |
| Material in 12 bits | the normal needs 4 bits of the word. The limit was 1,024 materials before |

The check of the normal: a metal ball, a car body, a blade and skin in a slow turn, on the laptop GPU. The error of the picture is that of the car body, of 255.

| Normal | Bytes of a vertex | Error, mean and most | A highlight is off by at most | Error of the picture | Seen |
| --- | --- | --- | --- | --- | --- |
| 2 x 8 bits | 20 | 0.31, 0.62 degrees | 2.7 pixels | 19 | waves in the reflection of the car body, a lumpy highlight on the ball |
| 2 x 10 bits | 20 | 0.07, 0.14 degrees | 0.4 pixels | 7 | nothing |
| 2 x 16 bits | 24 | 0.001, 0.002 degrees | 0.01 pixels | 1 | nothing |

The build writes the type and the material number, so an author does not see them. Three attributes of the `.glb` file give the rest. Their names begin with `_`, as glTF demands for attributes of an application, and Blender exports them.

| Attribute | Value | Content |
| --- | --- | --- |
| `_TEAM` | 0 to 1 | team share |
| `_WIND` | 0 to 1 | how far the wind moves the vertex. The movement is planned |
| `_OCCLUSION` | 0 to 1 | light of the sky that reaches the vertex. A material with `_WIND` and `_OCCLUSION` stops the build |

All vertices of a triangle have the same type and material. A flat value needs its own vertices at a border of two materials. This adds nothing: each material in a glTF file is a primitive with its own vertices.

### 4.5 The row of a material

Exists: 64 bytes. Without a type, bytes 48 to 63 and bits 21 and 22 of `maps` are 0. The numbers of a type are here, so one type can have many tints. 1,000 materials need 16 KB more than with 48 bytes.

| Byte | Format | Content |
| --- | --- | --- |
| 0 to 27 | | emitted light, base colour, roughness, metal, cutoff (`packages/draw/README.md`) |
| 28 | u32 | `maps`, see below |
| 32 | 4 x f32 | rectangle in the page: corner and size |
| 48 | 4 x unorm8 | tint of the SSS, sRGB. Alpha: the weight, if it is equal everywhere |
| 52 | f32 | `reach` in metres |
| 56 | f32 | `power` |
| 60 | f32 | `bend` |

| Bits of `maps` | Content |
| --- | --- |
| 0 to 15 | page |
| 16 to 20 | there is a base map, a normal map, a surface map, occlusion in its red, a map of emitted light |
| 21 to 22 | place of the weight: 0 the row, 1 blue of surface (the row then has metal 0), 2 alpha of surface as 255 - weight |
| 23 | bits 24 to 31 of the vertex are wind |
| 24 | bits 24 to 31 of the vertex are occlusion |
| 25 | the maps are in a rectangle, so the step between two pixels has a limit (3.7) |
| 26 to 31 | how far the emitted light lies below the base colour in the page, in 64 texels |

A type in ranges of one byte of a texture (1 to 85 a leaf, 86 to 170 wax, and so on) is not possible, because filters and blocks mix neighbours. The share of samples that show a type which no texel below them has:

| Level of the map | 0 | 1 | 2 | 3 | 4 | 5 |
| --- | --- | --- | --- | --- | --- | --- |
| BC7, five types | 5.3 % | 5.1 % | 6.6 % | 8.3 % | 4.9 % | 1.6 % |
| ASTC, five types | 0 % | 0.8 % | 2.6 % | 5.0 % | 3.2 % | 0.9 % |
| `rgba8`, none beside hero | 1.6 % | 4.9 % | 11.3 % | 22.6 % | 41.8 % | 67.8 % |

## 5. Light on a surface

| Part | Method | State |
| --- | --- | --- |
| Direct light | GGX, Smith, Schlick, metal and roughness (`light_from` in `packages/stage/light.wgsl`) | exists |
| Normal map | tangents from derivatives, no tangent in the vertex | exists |
| Diffuse light of the sky | a mix of two colours by the normal | exists |
| Reflection of the sky, no part | `f0` times the diffuse light (`packages/stage/sky.wgsl`). Metal looks flat | exists |
| Reflection, step 1, `shine: Stage.sky_shine` | the same two colours by the reflected direction, with the environment curve of Karis (`packages/stage/shine.wgsl`). No texture. A game without it has 12 bytes more | exists |
| Light of a real sky, `shine: Stage.sky_map` | an octahedral map of 128 x 128 with 4 levels for the roughness 0, 1/4, 1/2 and 1, and 9 colours for diffuse light (`packages/stage/sky_map.wgsl`). The build bakes it from a `.hdr` panorama (`packages/gltf/Sky.roc`). `Ambient` scales it, and a white map gives the picture of step 1. Over step 1 it adds 0.2 ms in `muster` on the laptop, below the noise of a loaded machine. A probe on the Pixel gave 0.4 ms, also noise | exists |
| Highlights that do not glitter | roughness grows with the change of the normal in a pixel | planned |
| Shadows of lamps | up to 4 spots in the shadow atlas | planned |
| Height, clear coat, cloth, anisotropy | none | not planned |

The map of the sky is a 2D texture because the GPU package of the host has no cube textures. It takes 174 KB. A border of 1/32 at each side repeats what is over the edge, so the filter shows no seam. The bake sums the whole sky with the weight of GGX for each texel and takes no random samples. It limits the sun to 16 times the mean light, because `Sun` is a light of its own.

Blended surfaces use the same light in the main pass, after the opaque ones. Refraction is not planned, because it needs a copy of the picture in the middle of the main pass.

### 5.1 Water

Lakes, rivers and the sea are an optional part of `terrain` (`packages/terrain/Water.roc`, `water.wgsl`). The water is the tiles of the ground once more, flat at the level of the water.

```
 vertices of a tile ----> ground:  y = height
        |
        +---------------> water:   y = level,  depth = level - height
                                   |
     depth: colour, cover, soft edge, foam     ripples: normal ---> light_surface: sky, sun, shadow, lamps, veil, haze
```

So the shader knows the depth with no copy of the depth buffer, and the main pass stays in tile memory on a phone. The line of the shore is where the drawn ground meets the level, at each level of detail. Only tiles in the picture with ground below the level are drawn, in the phase `Blend`, before all else that blends.

| Question | Decision | Reason |
| --- | --- | --- |
| Depth | from the vertices of the ground | no pass, no texture. A bed that is no part of `terrain`, such as a model of a pool, has no depth |
| Light | `light_surface` with a low roughness, with `sky_shine` also in a game without it | one formula for all surfaces |
| Ripples | two reads of one map of 128 x 128 texels, which move apart | as fast as a formula on the laptop, 0.6 ms faster on the Pixel |
| The map | made at the load, 87 KB on the GPU | no file, no bytes in the wasm |
| Skirts of the tiles | not drawn | the water is flat, so two levels of detail leave no gap |
| Edge of an area | the cover goes to 0 | `discard` was not faster |
| Bodies | at most a few. Their areas must not overlap | where two overlap, the water blends twice |

Time of water on 38 % of a picture of 1920 x 1080, more than the ground alone. The probe drew one large lake on a ground of 256 m with 3 cascades:

| ms | Laptop, 4 samples | Laptop, 1 sample | Pixel, 4 samples | Pixel, 1 sample |
| --- | --- | --- | --- | --- |
| the ground alone | 2.88 | 0.70 | 2.37 | 1.8 |
| one blended colour, no shader | +0.63 | +0.24 | +0.16 | +0.2 |
| flat water with light | +0.57 | | +0.3 to 0.6 | |
| and 4 sine waves | +0.72 | | +1.16 | |
| and 2 layers of noise | +0.68 | +0.29 | +1.39 | +1.2 |
| and 3 layers of noise | +0.68 | | +2.00 | |
| and 2 reads of a map (the choice) | +0.68 | | +0.77 | |

On the laptop nearly all of the time is the blending of 4 samples and not the shader. Only the area of the water counts, not its vertices.

The real page `examples/strait/sea`, 55 % water, 4 samples, on the laptop: the main pass takes 3.0 ms with the water and 1.85 ms without it. That is 0.7 ms for a third of the picture. The goal was 0.5 ms. With 1 sample the probe reaches it, with 4 samples no shader can.

Not built: deep water drawn before the ground, without blending. The probe drew the tiles of the water twice: first opaque where the water hides all of the ground, so that the ground there is not shaded, then blended at the shore. The picture has no line where the two meet. It brings nothing:

| Main pass of `examples/strait/sea`, 4 samples, ms | Laptop | Pixel at its low clock |
| --- | --- | --- |
| no water | 1.9 | 4.5 |
| all water blended (the choice) | 2.9 | 8.6 |
| deep water opaque, before the ground | 3.2 | 8.5 |

The shader of the water costs more than the ground that it hides, and the `discard` of the shallow part takes away the early depth test of those draws. Compare times of the Pixel only at one clock: the pass of the sun shadow takes 1.0 ms at the low one and 0.8 ms at the high one.

#### One place for the height of the water

| Who | Needs | From |
| --- | --- | --- |
| Picture | level, area, look | the list `Water.Body` |
| Ship, swimmer, camera | the height at a point | `Water.level_at` with the same list |
| Rule such as "too deep to walk" | the depth at a point | `Water.depth_at` with the same list and the height of the ground |
| `navgrid`, `navmesh` | no height: the kind of ground, and which class goes there | the kinds of `areas` |

A game keeps one constant list of bodies beside its map. The line of the shore is in two places: the outline of the area for ways, and the height of the ground for the picture. They agree when the heights come from the outline (`Built.edge`), as in `examples/strait/sea`.

## 6. Light through a surface

The first three rows exist: `Config.through` of `packages/stage/Stage.roc` and `packages/stage/through.wgsl`. Hero skin (R10) is planned. The weight is a map or a constant. The type is in the vertex (4.4).

| Form | For | Method | Cost, on all pixels of the scene |
| --- | --- | --- | --- |
| `Leaf` | foliage, cloth | light from behind, `(pow(saturate(dot(V, -L)), power) + 0.25 * saturate(-dot(N, L))) * weight`. The second part lets a leaf glow from each side | noise on both |
| `Solid` | wax, jade, ice | light through the body, direction `normalize(L + N * bend)`. The weight says how thin the body is | +0.3 ms, noise |
| `Skin` | people | spherical Gaussians for red, green and blue, wider where the surface curves. No lookup texture | noise on both |
| `Hero`, hero skin | a head in a dialog | light first, then a blur, see below. The weight says how thin the ear is, for a term like `Solid` | +0.6 ms laptop, +0.9 ms Pixel, for a head of 400 pixels |

- `Leaf` and `Solid` need the shadow of the sun on faces that look away from it. `sun_through` reads it at a place `reach` metres nearer to the sun, so a body that is thinner does not shade itself.
- The type is in the vertex (4.4). Its numbers are in the row of the material (4.5): `power`, `bend`, `tint` and `reach` in metres.
- A game that does not set `Config.through` has none of this code (`tests/stage-parts/run.py`). There is no target and no pass for the three types.

### 6.1 Hero skin

The author gives the material of the head `hero: True`, and the build writes the type `Hero` into its vertices.

The build puts the triangles of this type at the end of the indices of each level of detail, and the pack has their count. The light pass draws only this range. A mesh with the count 0 is not in that pass and costs nothing.

```
 skin light      hero triangles only, 1 sample, own depth, rg11b10ufloat:
                 diffuse light without the base colour
      |
 blur across     width from the depth and `reach`, only in the rectangle of the heads
 blur down
      |
 main pass       draws the head like any mesh:
                 blurred light x base colour + sharp highlight
```

The blur has an effect only when `reach` covers more than about a pixel. So the size on the screen decides, and not the distance:

| `reach` on the screen | Form | Cost |
| --- | --- | --- |
| below 1 pixel | plain skin | no light pass and no blur for this head |
| 1 to 2 pixels | both, mixed by the size. At 1 pixel all of the light is that of plain skin, so nothing jumps | light pass and blur |
| above 2 pixels | hero skin | light pass and blur |

With a `reach` of 1.5 mm, 1 pixel is a head about 160 pixels high. The author changes the 1 in the config of `Stage`: `hero: Stage.hero_over({ from: 1 })`. The mix ends at twice that value. The CPU leaves the heads below it out of the light pass. The shader computes the mix from the depth and `reach`.

So a crowd can share the mesh of a hero: its far heads are plain skin with no light pass.

The blur ends where the hero triangles end. At a border with plain skin, the two forms can differ by a visible line. The author ends the hero skin at a collar or at the line of the hair, or gives the whole neck the same type.

| | This design | A second target, a stencil and a blur after the main pass |
| --- | --- | --- |
| More time than plain skin, laptop | 0.6 ms | 6.6 ms |
| More time than plain skin, Pixel | 0.9 ms | 0.5 ms |
| Cost with no hero in view | none | the second target on each pixel, unless there are two forms of each pipeline |
| Base colour after the blur | in the main pass | needs a third target |
| Stencil | none | WGSL has no stencil output, so the hero needs draws of its own anyway |
| Add in place by a kernel | not needed | core WebGPU has no read and write access to `rgba16float` |
| Armour of the hero | its triangles do not enter the light pass, by their type. The depth there is 0 and the blur skips it | the stencil has one value for a draw. The alpha of the second target must be the mask |
| Edges with 4 samples | from the main pass, sharp | from the resolved picture |

With the weight in alpha, the light pass discards the texels of weight 0.

## 7. Work that rarely changes

| Work | Changes when | Decision |
| --- | --- | --- |
| Paint of the ground | the map changes, the camera moves on | baked in tiles |
| Blocks and levels of textures | the file changes | made once at load, exists |
| Environment map and its 9 numbers | the weather or the hour changes | baked in the build. `Stage.sky` writes it only when it is another map |
| Shadows of far things that stand still | the sun moves, a house is built | planned: the last cascade is redrawn when its content changes |
| Masks of lamps | each frame | no cache. The CPU needs 0.03 to 0.08 ms for 256 lamps |
| Shadows near the camera | each frame, because things move | no cache |
| Light of the sun on a surface | each frame with the view | no cache. The texture costs memory on a phone and the light is cheap |

A cache pays when three things are true. Its content stays for many frames, the work is larger than one texture read, and the memory fits a phone.

## 8. Development mode

`boink dev` bakes a changed file again and the game takes the new packs while it runs.

| Step | Today | Planned |
| --- | --- | --- |
| 1 Save | the watcher sees the file | the same |
| 2 Bake | only the layers with a changed picture, with the quick effort of the encoder. The others come from a cache by their content | only the pages with a changed material |
| 3 Send | the new index, then the files of the changed pack | then only the changed set |
| 4 Load | the old pack stays in the picture until the new one is complete on the GPU (`packages/assets/README.md`). Both take room for that time | the same for a set |
| 5 Swap | the rows of the new pack, with its sheets, take the place of the old ones between two frames, then the old textures go | the same |

The old pack goes first, and boxes show, in two cases: the new one has other assets, or the room of `library` is too small for both.

The build keeps the layout of the last build for rectangles of the same size. So a changed picture changes one page.

Measured with `boink dev` and `examples/cove` in the browser (`tests/cove/dev.sh`), at a load of 11 on 24 threads (the numbers before R3 at a load of 25 to 29). Times are from the save.

| Change | Bake done | New picture complete | Frames with boxes | Before R3 |
| --- | --- | --- | --- | --- |
| one map of 256 | 58 ms | 184 ms | 0 | 307 to 378 ms, 5 to 7 frames |
| one map to 1024 | 230 ms | 440 ms | 0 | 2,119 ms, 16 frames |
| the file is whole again after a fault | 63 ms | 205 ms | 0 | a build of 9 s and a page load |

A texture that gets larger makes the other layers of its sheet larger too, so 3 layers are encoded in the second row.

| Fault in a file | Behaviour |
| --- | --- |
| Half-written file | The page shows the report, such as `The file is cut: it has 241038 of 482076 bytes`. The game runs on with the old packs |
| The next good save after such a fault | As any other save: no build and no page load. The report goes |
| Material of a richer kind | the message of 3.4, and the old packs stay |
| Pack that does not fit the game | the old packs stay and `fault` says why (`reload!` in the adapter) |

| Host | A saved texture in `boink dev` |
| --- | --- |
| Web, DVUI, Android, iOS simulator | as above, in the running game. A device gets only the files that changed, and a report on its screen names a pack file that it does not have |
| Blitz, macOS | a build, and the app starts again |

## 9. For the author

A prop. The maps of the `.glb` make the kind, so the build file needs no word about it:

```roc
{ file: "art/props/kit.glb", how: { kit: True } }
```

Sets with a name, for a level that loads alone:

```roc
{
	sets: [{ name: "village", kind: Pbr, page: 2048 }],
	files: [
		{ file: "art/village/houses.glb", how: { kit: True, set: "village" } },
		{ file: "art/village/signs.glb", how: { kit: True, set: "village" } },
	],
}
```

Foliage. The type is a tag with its numbers, and the weight is a picture or a number. A tint has r in the low byte, as all colours of the packages:

```roc
{
	file: "art/trees/birch.glb",
	how: { materials: [{ name: "Leaves", scatter: Leaf({ power: 4, tint: 0x60_D0A8, weight: Map("art/trees/leaf_thin.png") }) }] },
}
```

A creature in armour. The skin, the cape and the armour are three materials of one mesh, one set and one draw. Armour needs no word:

```roc
{
	file: "art/people/guard.glb",
	how: {
		materials: [
			{ name: "Skin", scatter: Skin({ reach: 0.0015, weight: Same(1), hero: True }) },
			{ name: "Cape", scatter: Leaf({ power: 3, tint: 0x20_2080, weight: Same(0.5) }) },
		],
	},
}
```

Skin and metal painted in one material use the same words. `weight: Map(..)` is then the picture that says where the skin is.

The code of the game does not name sets or maps. It shows a model by its handle, as today. A game with hero skin has the part `hero_over` in the config of `Stage`.

A `.rocl` file has values that change while the game runs, such as the light of the sky, `reach` or `tint`. It has no sets, because a set is work of the build.

## 10. Budgets

| Subject | Limit | Measured |
| --- | --- | --- |
| `muster` on the laptop GPU | not slower than now | 5.2 to 5.5 ms |
| Phone, GPU time of a frame | 10 ms | `banners` 9.4 to 11 ms at the 90th percentile |
| Phone, memory of the app | 250 MB | about 254 MB, `banners` |
| Sets of a phone game | 64 MB | none |
| Parts that a game does not use | no shader code, no texture, no pass | checked for the veil by `tests/stage-parts/run.py` |
| Shader text of sections 5 and 6 together | 6 KB | none |
| wasm of a game that uses no new part | not larger | none |
| Water on a third of 1920 x 1080, laptop | 0.5 ms | 0.7 ms with 4 samples in `examples/strait/sea`, 0.3 ms with 1 in a probe (section 5.1) |

Not measured: a complete frame of a game on the phone with these parts, power use, the CPU time of draws and bindings, Safari, Firefox, and GPUs of other makers. The probe on the Pixel used uncompressed maps, and its creatures had no joints.

## 11. Plan

Rows of one step can go in parallel. Each row has a test that fails without it.

| Step | Row | Work | Packages | Test |
| --- | --- | --- | --- | --- |
| 1 | R1, done | reflection of the sky by direction, with the environment curve | `stage` | twin of the curve in Roc, picture of a metal ball, time of `muster` |
| 1 | R2, done | vertex and row of 4.4 and 4.5, kinds, one set for a model, constants out of maps, alpha only when used | `gltf`, `plugins/assets`, `draw` | `cove` needs at most 3 MB, each map of a set has a reader, each field of the vertex comes back from its bits, time of `muster` |
| 1 | R3, done | the old pack stays until the new one is there. A mended file is one new pack | `assets`, `boink dev` | `tests/cove/dev.sh`: no frame with a box after a save, no page load after a broken file. `scripts/dev-dvui-assets.sh` of roc-boink |
| 1 | R4, done | opaque draws near to far | `stage`, `draw`, `troops`, `terrain` | order of the instances, time of a dense scene |
| 1 | R11, done | clusters in place of tiles | `stage` | the picture of 32 lamps equals that of tiles, time and bytes of 0 to 8 lamps on both devices |
| 1 | WA1, done | water on the ground of `terrain` (section 5.1) | `terrain` | shader check, expects of `Water.roc`, no code of it in a game without it (`tests/rocco/parts.py` of roc-boink) |
| 2 | R5, done | rectangles in pages, padding, limit of levels, stable layout | `gltf`, `draw` | no texel of a neighbour at any allowed level |
| 2 | R6, done | types `Leaf`, `Solid`, `Skin`, place of the weight | `stage`, `draw`, `troops`, `gltf` | twin for each type, one draw for skin with cape and armour, no code of them in a game without them |
| 2 | R7, done | names of sets, materials in `Build.roc`, messages | `gltf`, `plugins/assets` | a case for each row of 3.4 |
| 2 | R8, done | map of a real sky with 9 colours for diffuse light | `stage`, `gltf` | a white map gives the picture of `sky_shine`, twin of the shader in Roc, no code in a game without it |
| 3 | R9 | normal, roughness and occlusion in the tiles of the ground | `terrain`, `areas` | picture, time of `banners` |
| 3 | R10 | hero skin with the backlight of the ears | `stage`, `draw` | no target without a hero, pictures at each size with no jump between the forms |
| 3 | R12 | highlights that do not glitter, shadows of 4 spots | `stage` | picture in motion, bounds of the atlas |

R2 changes the format of the pack and the row of the material, so R5, R6 and R7 start after it. R1 and R8 both change `surface.wgsl`, so R8 starts after R1.

## 12. Sources

| Subject | Source |
| --- | --- |
| Limits of WebGPU (256 layers, 16 sampled textures, 4 groups) | [WebGPU](https://www.w3.org/TR/webgpu/) |
| Outputs of a fragment: depth and sample mask, no stencil | [WGSL](https://www.w3.org/TR/WGSL/) |
| Formats with read and write access | [format table of the WebGPU test suite](https://github.com/gpuweb/cts/blob/main/src/webgpu/format_info.ts) |
| Bindless as an experiment | [Chrome 155 and 156](https://developer.chrome.com/blog/new-in-webgpu-155-156) |
| Tile memory of Mali-G715 | [Arm GPU data sheet, 2024](https://documentation-service.arm.com/static/6659a973876c8d213b7870b5) |
| Masks of lamps for tiles and slices in depth | [Drobot, SIGGRAPH 2017](https://advances.realtimerendering.com/s2017/) |
| Light through a body | [Barre-Brisebois and Bouchard, GDC 2011](https://www.ea.com/frostbite/news/approximating-translucency-for-a-fast-cheap-and-convincing-subsurface-scattering-look) |
| Skin with spherical Gaussians | [Pettineo, 2020](https://therealmjp.github.io/posts/sss-sg/) |
| Separable blur of skin | [Jimenez and others, 2015](https://graphics.unizar.es/papers/Separable-Subsurface-Scattering.pdf) |
| Tangents from derivatives | Mikkelsen, 2020 |
| Colours of the matte light of a sky | Ramamoorthi and Hanrahan, "An Efficient Representation for Irradiance Environment Maps", 2001 |
| Environment curve | Karis, "Physically Based Shading on Mobile", 2014 |
| Roughness from the change of the normal | Tokuyoshi and Kaplanyan, 2019 |
