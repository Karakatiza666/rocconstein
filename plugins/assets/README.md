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
| `page` | The largest side of a sheet for sprites, 1,024 without it |
| `needs` | Packs that load together with another one |
| `shorthand` | The name of the package `assets` in the header of the app, `assets` without it |

The encoders in the runner of the plugins make meshes, animations and textures small. They take less time in `boink dev`. The files are then larger: animations and photos by a tenth, and textures with few colours by several times. boink keeps their output until the source changes.

The build writes `packs.index` and the pack files into the assets of the app. A folder is baked again only when one of its files, the options or the plugin changed. Put files that change often into small folders. All files of a folder must fit into the memory of the plugin, which is 1 GiB.

The numbers in the module follow the names of all packs. The app and its assets must come from the same build, and `Library.indexed` tells when they do not.
