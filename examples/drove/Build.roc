app [build] {
	packs: "../../plugins/assets/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../.tmp/roc-boink/packages/plugin/main.roc",
}

import packs.Assets
import plugin.BoinkPlugin
import plugin.Build

## The animals and the rocks and trees of make/beasts.py become the modules `Beasts` and `Things`.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(
			Assets.plugin,
			{
				files: [
					{ file: "art/beasts/beasts.glb", how: { crowd: True, rate: 20 } },
					{ file: "art/things/things.glb", how: { kit: True } },
				],
			},
		),
	],
}
