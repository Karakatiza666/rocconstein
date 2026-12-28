## The asset plugin of roc-boink: it bakes the folders of `art/` into the packs of a game. An app
## names it in its `Build.roc`.
package
	[Assets]
	{
		assets: "../../packages/assets/main.roc",
		gltf: "../../packages/gltf/main.roc",
		plugin: "../../.tmp/roc-boink/packages/plugin/main.roc",
	}
