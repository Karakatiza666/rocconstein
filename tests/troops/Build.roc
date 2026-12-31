app [build] {
	packs: "../../plugins/assets/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../.tmp/roc-boink/packages/plugin/main.roc",
}

import packs.Assets
import plugin.BoinkPlugin
import plugin.Build

## The figures of `examples/banners` become the modules `Foot` and `Horse`.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(
			Assets.plugin,
			{
				files: [
					{ file: "art/foot/foot.glb", how: { crowd: True, rate: 20 } },
					{ file: "art/horse/horse.glb", how: { crowd: True, rate: 20 } },
				],
			},
		),
	],
}
