app [build] {
	packs: "../../plugins/assets/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../.tmp/roc-boink/packages/plugin/main.roc",
	rocl: "../../.tmp/roc-boink/plugins/rocl/main.roc",
}

import packs.Assets
import plugin.BoinkPlugin
import plugin.Build
import rocl.Rocl

## The `.rocl` files of the tables become modules, and the figures and buildings the modules `Foot` and
## `Houses`.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(Rocl.plugin, {}),
		BoinkPlugin.use(Assets.plugin, { files: [{ file: "art/foot/foot.glb", how: { crowd: True, rate: 20 } }, { file: "art/houses/houses.glb", how: { kit: True } }] }),
	],
}
