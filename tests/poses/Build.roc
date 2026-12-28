app [build] {
	packs: "../../plugins/assets/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../.tmp/roc-boink/packages/plugin/main.roc",
}

import packs.Assets
import plugin.BoinkPlugin
import plugin.Build

## The two models of `make.py` become the module `Bars`.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(
			Assets.plugin,
			{
				files: [
					{ file: "art/bars/left.glb", how: { clips: [{ clip: "left_pose", loops: True }] } },
					{ file: "art/bars/right.glb", how: { clips: [{ clip: "right_pose", loops: True }] } },
				],
			},
		),
	],
}
