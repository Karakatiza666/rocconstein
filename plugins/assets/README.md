# plugins/assets

The asset plugin of roc-boink. It bakes the folders of `art/` into packs and writes a Roc module for each pack, so an app names an asset without a string.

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
| `page` | The largest side of a sheet for sprites, 1,024 without it |
| `needs` | Packs that load together with another one |
| `shorthand` | The name of the package `assets` in the header of the app, `assets` without it |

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

Sounds become small Opus files. Their encoder is the program `boink-sound`, which boink downloads once, at the first sound. Without a network, the build says where to put the file.

The build writes `packs.index` and the pack files into the assets of the app. A folder is baked again only when one of its files, the options or the plugin changed. Put files that change often into small folders. All files of a folder must fit into the memory of the plugin, which is 1 GiB.

The numbers in the module follow the names of all packs. The app and its assets must come from the same build, and `Library.indexed` tells when they do not.
