# gltf

Models, images and sounds as asset packs. `Bake.pack` takes the files of a folder and gives the files of a pack in the format of the package [assets](../assets/README.md). The plugin [plugins/assets](../../plugins/assets/README.md) calls it in the build of an app.

The package has no effects and imports no platform. So a worker can bake a mod, and an editor can show a file before the build.

```roc
import gltf.Bake

input : Bake.Input
input = { name: "yard", folder: "art/yard", files: [{ path: "art/yard/crate.glb", bytes }], options: {} }
# `outputs` holds what the encoders wrote for `Bake.runs(input)`
baked = Bake.pack(input, outputs)
```

The second argument has the outputs of the encoders for `Bake.runs(input)`, in the same order. The asset plugin gets them from the tools `boink-pack` and `boink-sound`. With `[]` the pack works in the same way and its meshes and animations are about five times as large. A picture and a sound need their output. An empty output for a sound keeps its file.

| Result | Meaning |
| --- | --- |
| `Ok(packed)` | `entry` for `Bake.index`, `files` with their bytes, `names` with the values of the constants, and `warnings` |
| `Err(problems)` | Each broken file with its path and the reason |

## Files

| Extension | Asset |
| --- | --- |
| `.glb` | A model, its clips, markers, sockets and masks |
| `.png` | An image for sprites, at most 1,024 x 1,024 pixels (the option `page`) |
| `.wav`, `.flac`, `.mp3`, `.ogg` | A sound. Ogg has Vorbis or Opus. A sound longer than 10 seconds is played from its file |
| `.ttf`, `.otf`, `.woff2` | A font |
| `.json`, `.bin` | Data |

The name of an asset is the path of its file below the folder in small letters with `_`: `ui/Main Font.ttf` gives `ui_main_font`. A clip, a marker, a socket and a mask have the names that the file gives them. Two assets of a pack cannot have the same name. A marker is the exception: marks with one name in many clips are one marker.

## What a model file can have

Export one `.glb` file (glTF 2.0) without compression and with the pictures inside.

| Part | Rule |
| --- | --- |
| Clip | `Armature\|Walk` gives `walk`. A clip whose name ends with `_loop`, `-loop` or `.loop`, or that has the custom property `loop`, repeats |
| Marker | The custom property `markers` of an animation: `{ "step": [0.2, 0.7] }`, in seconds |
| Socket | A node with the name `socket_hand` or with the custom property `socket`, below a joint |
| Mask | A node with the custom property `mask`: its joint and all joints below it |
| Skeleton | At most 256 joints. A node that is animated and has a mesh is a joint too, so a door or a wheel needs no skin |
| Material | Base colour, normal map, roughness and metal, occlusion, emitted light with its texture |
| Transparent material | A model with only such materials is glass. In a model with other materials, they get holes instead |

`Gltf.Options` sets the same things for a file that you cannot change, and more:

| Option | Effect |
| --- | --- |
| `kit` | Each node at the top of the scene is a model with the name and the origin of the node. A kit has no clips |
| `scale` | Multiplies all sizes |
| `one_sided` | Draws no material from behind |
| `rate` | Poses for each second of a clip, 30 without it |
| `clips` | A new name (`call`), `loops`, `markers` and `pace` for a clip |
| `masks`, `sockets` | A name and the name of a node |

## The pace of a clip

A walk that stays in place has a speed at which its feet do not slide. The bake finds it for each clip that loops, from the vertices closest to the ground, and `Anim.play_paced` uses it. The bake finds none in these cases, and the clip then plays at its own speed:

- The file has no mesh. Give `pace` in the options.
- The clip moves the model itself, or nothing walks in it.

The speed of a foot on the ground is not even, so the pace is a middle value. The walk and the run of the knight in `examples/cove` have 0.9 m/s and 4.4 m/s.

## Precision

An encoder rounds meshes and animations by less than a player sees, so there is no option for it. A file with data (`.bin`, `.json`) keeps its exact bytes: take a collision mesh from there and not from a model.

| Value | Step |
| --- | --- |
| Position | A power of two, 1/4,096 to 1/8,192 of the size of the model, and at most 1/512 m for a model below 64 m. So parts of a kit whose edges are at multiples of a power of two meet exactly |
| Normal | 10 bits for each of its two numbers |
| Texture coordinate | A quarter of a texel of the largest map, or 1/65,536 of the rectangle that the material uses |
| Joint, colour, weight | Exact |
| Pose | As coarse as the vertices allow: none of them moves by more than 1/4,096 of the size of the model, plus the rounding of the keys. A loop ends in the pose in which it starts |

The encoder sorts the vertices and triangles of a model. Those of glass keep their order.

The textures of models lose what a player does not see. The device then makes the blocks of its GPU from them, so a texture needs 1 byte of GPU memory for each texel and not 4.

| Picture | What it keeps |
| --- | --- |
| Base colour, emitted light | Colour with alpha. Dark and flat parts keep more than parts with much detail |
| Normal map | Red and green. The shader makes blue from them, so blue in the file does not matter |
| Occlusion, roughness, metal | Each channel for itself |
| Image for sprites (`.png`) | Each pixel, with no loss |

A photo is large as an image for sprites. Put it on a model instead.

## Sounds

The encoder makes an Opus sound from each file. For each sound it looks for the smallest size at which the difference to the file is below a limit, so you choose no bit rate. A sound that is smaller without Opus, as a click, stays without it. The option `sounds` sets the quality of a single sound:

| Quality | For |
| --- | --- |
| `Low` | Sounds in the background |
| `Normal` | Everything else, also without the option |
| `High` | Music that is the point of the game |
| `Exact` | A sound that must not change by one sample |

Keep the source as WAV or FLAC. An Ogg file with Opus goes into the pack as it is. An MP3 or Ogg Vorbis file loses quality when it is encoded again, so the bake keeps it when this saves little, and it warns when it does encode one.

A game in the browser gets no decoder for Opus, because the browser has one. A desktop or phone app gets a decoder with its first Opus sound: 120 KB on Android, and 120 to 190 KB on a desktop. An app with less than about 140 KB of WAV files (215 KB on Windows) is smaller without it. That is 3 seconds at 22 kHz in mono. For such an app, give each sound the quality `Exact`. Then no sound is Opus, and the app has no decoder.

The length stays exact to the sample. A loop repeats the part that the file names, in the chunk `smpl` of a WAV file or in the comments `LOOPSTART` and `LOOPLENGTH` of a FLAC or Ogg file. Without these it repeats the whole sound.

## Limits

A file that needs one of these is refused, and the message says what to do: compressed meshes, sparse accessors, data in other files, `.gltf` files, a scale that differs along the axes of a joint.

These parts are left out with a warning: blend shapes, more than 4 joints for a vertex, a second set of texture coordinates in one material, points and lines.

- A clip plays only on models with the same joints in the same order. Keep the clips of a character in the file of its mesh.
- Each model has one level of detail.
- The textures of a model with one role get the size of the largest one.
- The bake puts occlusion into the red channel of the roughness map. Save it there yourself for a shorter bake.
- A texture for emitted light takes one more layer of the base colour sheet. It gets the size of the base colours.

| Limit of one file | Value |
| --- | --- |
| Vertices, with all copies of a mesh | 8,388,608 |
| Parts of a model | 16,384 |
| Materials of a model, clips | 1,024 |
| Joints | 256 |
| Keys: poses times joints of all clips | 2,097,152 |
| Length of a clip | 1 hour |
| Side of a texture | 8,192 pixels |

A file over a limit gives a message, so a small broken file cannot take all memory.

## Determinism

The same files and options give the same bytes. The order of the files does not matter, and there is no clock and no random number. The names of the pack files have a hash of their content, so a pack that did not change keeps its names.

## Speed

Measured on one x64 machine with `--opt=speed`: a 20 MB mesh with 360,000 vertices takes 0.2 to 0.35 s. The times of the encoders come on top: 0.2 to 0.3 s for a texture of 1024 x 1024, and 0.05 to 0.1 s in `boink dev`.
