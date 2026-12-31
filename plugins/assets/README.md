# plugins/assets

The asset plugin of roc-boink. A release of roc-boink has it as the bundle `plugin-assets`, and `header-build.roc` of the release names it by its URL as `packs`. With a checkout, name it by its path. It bakes the folders of `art/` into packs and writes a Roc module for each pack, so an app names an asset without a string.

The design of the renderer, its textures and shaders is in [docs/renderer.md](../../docs/renderer.md). A change of this package that touches them updates it.

```roc
app [build] {
	pf: platform "../roc-boink/platforms/plugin/main.roc",
	plugin: "../roc-boink/packages/plugin/main.roc",
	packs: "../rocconstein/plugins/assets/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import packs.Assets

build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(Assets.plugin, {
			files: [{ file: "art/hero/hero.glb", how: { scale: 0.01, sockets: [{ name: "hand", node: "RightHand" }] } }],
			needs: [{ pack: "castle", needs: ["hero"] }],
		}),
	],
}
```

| File | In the app |
| --- | --- |
| `art/hero/hero.glb` | `Hero.hero`, and `Hero.walk` for its clip `Walk` |
| `art/castle/walls/brick.glb` | `Castle.walls_brick` |
| `art/coin.png` | `Art.coin`: the files beside the folders are the pack `art` |

Import the module (`import Hero`) and give `Hero.pack` to `Library`. The module needs the package `assets` in the header of the app.

| Option | Meaning |
| --- | --- |
| `folder` | The folder with the packs, `art` without it |
| `files` | How to read single files: `Gltf.Options` of the package [gltf](../../packages/gltf/README.md), which also lists what a file can have |
| `sounds` | The quality of single sounds, as `{ file: "art/music.flac", quality: High }`: `Low`, `Normal`, `High` or `Exact`. `Normal` without it |
| `lands` | The grounds of large worlds, from height pictures: see below |
| `page` | The largest side of a page for sprites and textures, 1,024 without it |
| `sets` | Sets of textures with a name: see below |
| `needs` | Packs that load together with another one |
| `shorthand` | The name of the package `assets` in the header of the app, `assets` without it |

## Sets of textures

All textures of a pack are in two sets: one for models with only colours, and one for models that also have a normal map or a map of roughness. All materials of a model are in one set. Give a set a name to say more about it:

```roc
sets: [{ name: "signs", kind: Colour, page: 2048 }],
files: [{ file: "art/village/signs.glb", how: { set: "signs" } }],
```

| Field | Meaning |
| --- | --- |
| `kind` | `Colour` or `Pbr`. Without it the models decide |
| `page` | The side of its pages in texels, the option `page` without it |

| Model | Set | Result |
| --- | --- | --- |
| only colours | `Colour` | goes in |
| only colours | `Pbr` | goes in, and the build says how many KB of the GPU it wastes |
| more maps | `Pbr` | goes in |
| more maps | `Colour` | the build stops and names the material and the map |

A name counts in one pack. The same name in two folders is two sets.

## Sounds

Put WAV, FLAC, MP3 or Ogg Vorbis files into the folder of a pack. The bake makes a small Opus sound of each one and chooses its size by a measure of the difference to the source. `sounds` sets the quality of a single file:

```roc
BoinkPlugin.use(Assets.plugin, { sounds: [{ file: "art/low.wav", quality: High }] })
```

| Quality | For |
| --- | --- |
| `Low` | noise and short effects that play under other sounds |
| `Normal` | the default |
| `High` | music and voices in front |
| `Exact` | the file goes into the pack as it is, and an app with no Opus sound has no decoder |

Music of 3 minutes in stereo at 48 kHz is about 1.4 MB as Opus, 1.7 MB as Ogg Vorbis and 34.5 MB as WAV. In the examples, the sounds of `dots` go from 233 to 26 KB and those of `cove` from 175 to 19 KB.

A browser decodes Opus itself. A native app gets the decoder `libboink_opus` only when its assets have an Opus sound, and the decoder adds about 120 to 190 KB to the app. So for an app with little sound, `Exact` for each file can give a smaller download:

| Host | Opus is smaller from about |
| --- | --- |
| Web | always |
| Android | 140 KB of WAV: 3 s at 22 kHz mono, or 0.7 s at 48 kHz stereo |
| Desktop | 140 KB of WAV, on macOS arm64 200 KB, on Windows 215 KB |
| Android, against Ogg Vorbis files of your own | 60 s of music in stereo |

The bake sees one pack at a time and not the whole app, so it does not choose by itself. `tests/dots/sounds` has a quality set.

The encoder is the program `boink-sound`, which boink downloads once, at the first sound. Without a network, the build says which file to put where.

## The ground of a large world

```roc
lands: [
	{
		file: "art/vale/land",
		how: {
			low: 0,
			high: 400,
			spacing: 1,
			paint: Rules([{ material: 5, above: 300 }, { material: 4, steeper: 0.8 }, { material: 2, below: 12 }]),
		},
	},
],
```

`file` is a grey PNG with 16 bits, or a folder with equal tiles `X_Z.png` (`0_0.png` is the north west corner). The bake cuts it into cells of 32 x 32 texels and into levels of detail, and the pack `vale` gets the constant `Vale.land`. A game on `Kit` streams it with `from: Kit.land(Vale.land)`. The world lies around the origin.

| Field | Meaning |
| --- | --- |
| `low`, `high` | The metres of black and of white |
| `spacing` | The metres from one texel to the next. A cell has the edge `32 * spacing` |
| `error` | The most metres by which a height of level 0 differs from the picture, 1/32 of `spacing` without it. Inside a cell, each coarser level doubles it. Neighbours meet at every level |
| `paint` | The materials of `Terrain.Config`. `Map("art/vale/ground.png")`: a grey PNG with the number of the material in each texel, as large as the heights. `Rules([..])`: by height and slope, where the first rule that holds counts, and no rule gives material 0 |

A smaller `error` makes larger files. Four landscapes with a metre between the texels, all levels together, in KB for each square kilometre:

| Landscape | 1 cm | 3 cm | 5 cm |
| --- | --- | --- | --- |
| Alps | 1,010 | 700 | 567 |
| Town | 539 | 343 | 271 |
| Hills | 725 | 465 | 375 |
| Jura | 685 | 421 | 336 |

On a flat beach, the line of the water moves by `error` divided by the slope: 3 m for 3 cm on a slope of 1 in 100. Give such a land a smaller `error`.

A world has at most 268 million texels, such as 16 km x 16 km at 1 m. The packs of the folder and its pictures must fit into the memory of the plugin.

## Limits

The encoders in the runner of the plugins make meshes, animations and textures small. They take less time in `boink dev`. The files are then larger: animations and photos by a tenth, and textures with few colours by several times. boink keeps their output until the source changes.

The build writes `packs.index` and the pack files into the assets of the app. A folder is baked again only when one of its files, the options or the plugin changed. Put files that change often into small folders. All files of a folder must fit into the memory of the plugin, which is 1 GiB.

The numbers in the module follow the names of all packs. The app and its assets must come from the same build, and `Library.indexed` tells when they do not.
