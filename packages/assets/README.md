# assets

Handles of packed assets, what an entity looks like, and the residency of asset packs. The package imports no host. The engine adapter runs its load jobs.

The design of the renderer, its textures and shaders is in [docs/renderer.md](../../docs/renderer.md). A change of this package that touches them updates it.

| Module | Content |
| --- | --- |
| `Handle` | Constants that the bake writes: `Pack`, `Model`, `Image`, `Sound`, `Font`, `Data`, `Clip`, `Marker`, `Socket`, `Mask` |
| `Look` | Model, colour and three scales of an entity |
| `Library` | Which packs are wanted and loaded, the ranges of the GPU buffers, and the load jobs |
| `Pack` | Reader and writer of the pack index |

## Use

```roc
library = Library.new({ ..Library.defaults, packs: [Props.pack] })
    .want({ owner: 1, pack: Props.pack, priority: 1 })

# When the index file has arrived. It can also arrive again with changes.
library2 = library.indexed(bytes)?

# Per frame
row = library2.row_of(look.model)        # 0, a box, while the pack is not loaded
```

A handle id is `pack * 65536 + index`, where `index` counts the assets of one kind in the pack. Pack 0 is built into the engine and has the models 0 to 4. Packs of the app are numbered from 1 in the order of their sorted names.

A simulation step must not read a `Library`, because load times differ between machines. For that reason, `Handle.Clip` holds the length and the loop flag of a clip, and `Handle.Marker` the times of a marker.

### Loaders

A loader repeats these calls. Several loaders can run at once.

1. `next` gives a `Job`, or `Nothing`. `Nothing` costs no allocation.
2. `begin` takes the room of the job. No other change of the library can happen between `next` and `begin`.
3. The loader destroys the clips and textures of `job.free`, before its first await.
4. It creates `job.sheets`, opens `job.files`, runs `job.uploads`, loads `job.sounds`, registers `job.fonts` and reads `job.keep`.
5. `finish` takes the clip ids in the order of `sounds`, the byte lists in the order of `keep` and the textures in the order of `sheets`, or an error text. After an error the loader itself destroys what it made.

A job can have only `free`, and its `pack` is then 0.

### Large levels

A job loads only the small levels of a sheet that has them, and `sheet.first` is the finest level that it fills. So a game starts early, and a second loop brings the rest:

1. `next_detail(at_once)` gives a `Detail`, or `Nothing` while `at_once` sets load. A set is a colour sheet and the maps behind it. The pack with the highest priority comes first.
2. `begin_detail`, then the loader runs `job.uploads` into the textures of `job.sheets`.
3. `finish_detail(job, Loaded)`, or `Failed`: the pack stays ready with its small levels, and `retry_detail` gives the set again.

Before the loader shows the levels it asks `holds(job.pack, job.ticket)`, because the pack can be evicted during the load. `sharp` tells whether all wanted packs that are loaded have all levels.

### Residency

- A pack loads when an owner wants it, or wants a pack that needs it. The highest priority loads first.
- A pack with no owner stays loaded until a wanted pack needs its room. The pack that lost its last owner first is evicted first.
- A wanted pack that does not fit is `Failed("no room: ...")`. A `release` or a failed load tries it again.
- A load that ended with an error is `Failed` until no owner wants the pack.
- `indexed` with a changed index loads each pack whose record changed again. The old pack stays in the picture until the new one is complete, and both take room for that time.
- The old pack goes first, and its models show boxes until the new one is there, when the new record has other ids or other counts of models, sounds, images or clips, or when the config has no room for both.
- A new pack that fails to load leaves the old one in place, and the adapter tells the error.
- `indexed` gives `Stale` when a `Handle.Pack` of the config is not in the index, or when the index has fewer packs than before.

The buffers have the fixed capacities of `Library.Config` and do not grow. `builtin` sets the rows of the models 0 to 4 and reserves the start of the vertex and index buffers. Call it before `indexed`.

## Limits

| Limit | Value |
| --- | --- |
| Index file | 16 MiB |
| Packs of an app | 65,535 |
| Assets of one kind in a pack | 65,536 |
| Files of a pack | 64, each below 4 GiB |
| Sheets of a pack | 64, each at most 8192 x 8192 with 256 layers and 14 levels |
| Levels of detail of a model | 4 |
| Sheets of one pack | need neighbouring slots of `Config.sheets` |
| GPU buffers | the fixed capacities of `Library.Config`. `Library.defaults` takes 16 MB, and 3 MB more for the poses of figures. A game for phones gives about what its packs need, with `library` in the spec of `rocco`. A pack with no room fails with the number that it needs |

## Determinism

A `Library` differs between machines while packs load, so a simulation step must not read one. The pack numbers, the handles and `Library.hash` of the same index are equal on all machines.

## Files of an app

Paths are relative to the assets folder of the app.

| Path | Content | Caching |
| --- | --- | --- |
| `packs.index` | The pack index | Revalidated at each start |
| `packs.names` | The ids and the names of all models, one in each line. Only `boink dev` reads it, for its messages | Revalidated |
| `<pack>.<hash>.<extension>` | The bytes of the sections of a pack. `<hash>` is a hash of the content | Can be cached for ever |

The index refuses a path that is empty, has more than 1024 bytes, has a byte below 32, a backslash or a colon, or has an empty part, `.` or `..` between `/`.

A host does not need to read the index. It opens files by the paths that a job names, and reads the ranges and codecs of the slices.

## Pack index format, version 2

All numbers are little-endian. The types are:

| Type | Bytes |
| --- | --- |
| `u32` | 4 |
| `u64` | 8, low word first |
| `f32` | 4, IEEE 754 |
| `flag` | a `u32` that is 0 or 1 |
| `string` | a `u32` length in bytes, at most 1024, then that many bytes of UTF-8, then zeros up to a multiple of 4 |
| `list` | a `u32` count, then the items |

The file has no padding and no bytes after the last pack.

### Header, 16 bytes

| Field | Type | Value |
| --- | --- | --- |
| magic | `u32` | `0x4B415052`, the bytes `RPAK` |
| version | `u32` | 2 |
| length | `u32` | Bytes of the whole file, at most 16 MiB (16,777,216) |
| packs | `u32` | Number of pack records, at most 65,535 |

A reader refuses any other version.

### Pack record

Record `i`, counted from 0, is pack number `i + 1`. The fields come in this order.

| Field | Type | Meaning | Limit |
| --- | --- | --- | --- |
| name | `string` | Name of the pack, for messages | |
| ids | `u32` | Hash of the asset names, see below | |
| needs | list of `u32` | Numbers of the packs that load with this one | 256, each exists and is not this pack |
| files | list of File | | 64 |
| blocks | list of Block | Data of the GPU buffers | one per pool |
| sheets | list of Sheet | Texture arrays | 64 |
| models | list of Model | | 65,536 |
| images | list of Image | | 65,536 |
| sounds | list of Sound | | 65,536 |
| fonts | list of Section | A font file each | 65,536 |
| clips | list of Clip | Animation clips | 65,536 |
| data | list of Section | Bytes that Roc keeps: levels, collision meshes, metrics | 65,536 |

The position of an asset in its list is the `index` of its handle id.

`ids` is FNV-1a 32 (offset `0x811C9DC5`, prime `0x01000193`) over the UTF-8 bytes of each asset name in index order, with a 0 byte after each name. `Pack.ids_hash` computes it. The bake writes it into the record and into the `Handle.Pack` constant.

The order of the kinds in the hash is models, images, sounds, fonts, clips, data. The names of the sockets of a model come after the name of the model. After the names, the bake adds one string for each value of a constant that is not an id: the length and the loop flag of each clip, the time of each mark of a marker, and the bits of each mask. So an app that was built with other values gets `Stale`. Only the bake reads these strings, and their form is free.

### File, 16 bytes or more

| Field | Type | Meaning |
| --- | --- | --- |
| variant | `u32` | 0 `Any`, 1 `Plain`, 2 `Bc`, 3 `Astc` |
| path | `string` | See "Files of an app" |
| size | `u64` | Bytes of the file, below 4 GiB |

A device loads the files of `Any` and of one texture variant. A sheet with no layers for that variant uses `Plain`, and without that one `Any`.

### Section, 32 bytes

| Field | Type | Meaning |
| --- | --- | --- |
| file | `u32` | Position in the files of the pack |
| at | `u64` | First byte in the file |
| len | `u64` | Stored bytes. `at + len` is at most the file size |
| size | `u64` | Bytes after decoding, below 4 GiB |
| codec | `u32` | 0 `Raw` (`len` equals `size`), 1 `Deflate` (a raw DEFLATE stream), 2 `Picture` (PNG, JPEG, or WebP for the web), 3 `Packed` (a codec of the engine, see below) |

Only a plain sheet layer can be a `Picture`. A section of a file of another variant than `Any` can only be a sheet layer of that variant.

A `Packed` section starts with one byte for the kind of the coder and one byte for the version of that kind. The rest is for the decoder. A host refuses a pair that it does not know. A coder that changes gets a new version, and the hosts keep the decoder of the old one, so the version of the index does not change with a coder.

| Kind | Content |
| --- | --- |
| 1 | any bytes |
| 2 | tiles of a picture with loss: colour, normals, masks |
| 3 | a picture without loss |
| 4 | vertices and indices |
| 5 | joints and keys |
| 6 | not used: a sound is an audio file, see below |
| 7 | heights of a terrain |

The sections of kind 4 for `Vertices`, `Skinned` and `Indices` of a pack overlap: each vertex block needs the triangles, so it lies around the section of the indices, and the file has the triangles once. Each section still decodes without the others.

### Block, 40 bytes

| Field | Type | Meaning |
| --- | --- | --- |
| pool | `u32` | See the table |
| count | `u32` | Elements |
| section | Section | `size` is `count` times the stride |

| Pool | Code | Stride | Element |
| --- | --- | --- | --- |
| `Vertices` | 0 | 20 | a vertex, see `Vertex` and the README of `draw` |
| `Skinned` | 1 | 28 | a vertex, then joints 4 x U8 and weights 4 x unorm8 |
| `Indices` | 2 | 4 | U32, counted from the first vertex of the model |
| `Materials` | 3 | 64 | a material row. `draw` defines the fields |
| `Joints` | 4 | 64 | a joint of a skeleton. The README of `anim` has the fields |
| `Keys` | 5 | 16 | one joint of one pose. The README of `anim` has the fields |

The package reads only the stride of an element.

### Sheet, 16 bytes or more

| Field | Type | Meaning |
| --- | --- | --- |
| width | `u32` | 1 to 8192 |
| height | `u32` | 1 to 8192 |
| layers | `u32` | 1 to 256 |
| variants | list of SheetVariant | 1 to 3 |

SheetVariant:

| Field | Type | Meaning |
| --- | --- | --- |
| variant | `u32` | 0 `Any`, 1 `Plain`, 2 `Bc`, 3 `Astc` |
| format | `u32` | 0 `Rgba8`, 1 `Rgba8Srgb` (both `Plain`), 2 `Bc5`, 3 `Bc7`, 4 `Bc7Srgb` (`Bc`), 5 `Astc4x4`, 6 `Astc4x4Srgb` (`Astc`), 7 `Colour`, 8 `Normal`, 9 `Mask`, 10 `Pixels` (roles, `Any`) |
| levels | `u32` | Mip levels, 1 to 14 |
| layers | list of Section | One per layer. For a role also two, see below |

A layer section holds all levels, the largest first, with no padding between rows. A `Picture` holds level 0, and the host makes the other levels.

A role says what the texels are, and the device chooses the format of the texture. The bake writes one `Any` variant for all devices.

| Role | Channels | Format on a device with BC | with ASTC | with neither |
| --- | --- | --- | --- | --- |
| `Colour` | sRGB colour, with or without alpha | `Bc7Srgb` | `Astc4x4Srgb` | `Rgba8Srgb` |
| `Normal` | x and y of the normal in red and green | `Bc5` | `EacRg11` | `Rgba8` |
| `Mask` | linear values | `Bc7` | `Astc4x4` | `Rgba8` |
| `Pixels` | pixel art, sRGB with alpha, exact | `Rgba8Srgb` | `Rgba8Srgb` | `Rgba8Srgb` |

- Each layer of a role is `Packed`, and `size` is 4 bytes for each texel of its levels.
- The list can have two sections per layer. The first half has one section for each layer with the small levels: from the first level whose sides have at most 64 texels to the last. The second half has all levels. So a loader can show each texture early. The bake puts the small levels into the file of the meshes, so a game starts without the file of the large ones.
- The formats round in different ways, so the texels of a texture differ a little between devices. No rule of a game may depend on a texel that is read back from the GPU.

### Model, 60 bytes plus 12 per level of detail and 32 per socket

| Field | Type | Meaning |
| --- | --- | --- |
| cx, cy, cz | 3 x `f32` | Centre of the bounding sphere, for game code |
| radius | `f32` | Radius for culling, around the origin of the model |
| extent | `f32` | Scale of the snorm16 positions |
| kind | `u32` | Material kind of `draw` |
| sheet | `u32` | Position in the sheets of the pack, or `0xFFFFFFFF` |
| first_vertex | `u32` | In the `Skinned` block when `skinned`, else in `Vertices` |
| skinned | `flag` | |
| casts | `flag` | Casts a shadow |
| first_material | `u32` | In the `Materials` block. A vertex slot counts from it |
| first_joint | `u32` | In the `Joints` block |
| joints | `u32` | Joints of the skeleton, 0 without one, at most 256 |
| lods | list of Lod | 1 to 4, the finest first |
| sockets | list of Socket | At most 64 |

Lod is `first_index` (`u32`, in the `Indices` block), `index_count` (`u32`), `error` (`f32`, the size of the largest detail that the level removes) and `hero_count` (`u32`, how many of its last indices are triangles of hero skin).

### Image, 24 bytes

`sheet`, `layer`, `x`, `y`, `width`, `height`, each a `u32`. The rectangle lies inside the sheet.

### Sound, 44 bytes

| Field | Type | Meaning |
| --- | --- | --- |
| section | Section | A WAV, MP3 or Ogg Vorbis file, or an Opus sound in the form of `hostlib/opus/slice.zig` of roc-boink |
| ns | `u64` | Length in nanoseconds |
| streamed | `flag` | 0: decoded into memory, 1: streamed |

### Clip, 32 bytes or more

| Field | Type | Meaning |
| --- | --- | --- |
| seconds | `f32` | Length |
| loops | `flag` | |
| joints | `u32` | Joints per pose |
| keys_per_second | `f32` | |
| first_key | `u32` | In the `Keys` block |
| samples | `u32` | Poses, at least 1. `samples * joints` keys from `first_key` lie in the block |
| extent | `f32` | Scale of the snorm16 translations of the keys |
| markers | list of Marker | At most 256, in the order of their times |

Marker is `name` (`string`) and `at` (`f32`, seconds from 0 to the length of the clip). Two markers can have one name, such as the steps of both feet.

The app gets the same times from its `Handle.Marker` constants, one for each name in a pack. The list in the index is for tools, and it puts the markers into `Library.hash`.

### Socket, 32 bytes

A socket is a place on a joint where a game attaches another model, such as a hand.

| Field | Type | Meaning |
| --- | --- | --- |
| joint | `u32` | Joint in the skeleton of the model |
| x, y, z | 3 x `f32` | Position in the space of the model, in its rest pose |
| qx, qy, qz, qw | 4 x `f32` | Rotation in the space of the model, in its rest pose. Unit length |

Another model with the same skeleton can use the socket too, because only the number of the joint and the place count.

## Not in this version

- The motion of the root of a clip as a track for the simulation.
- Buffers that grow.
