app [build] {
	packs: "../../plugins/assets/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../.tmp/roc-boink/packages/plugin/main.roc",
}

import packs.Assets
import plugin.BoinkPlugin
import plugin.Build

## The shapes of make.py. They are larger than real ones, and so is each `reach`.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(
			Assets.plugin,
			{
				files: [
					{
						file: "art/shapes/shapes.glb",
						how: {
							kit: True,
							materials: [
								{ name: "leaf", scatter: Leaf({ tint: 0x40_FFC0 }) },
								{ name: "wax", scatter: Solid({ reach: 1.2, tint: 0x60_B0FF }) },
								{ name: "skin", scatter: Skin({ reach: 0.05 }) },
							],
						},
					},
				],
			},
		),
	],
}
