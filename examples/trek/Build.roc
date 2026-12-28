app [build] {
	packs: "../../plugins/assets/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../.tmp/roc-boink/packages/plugin/main.roc",
}

import packs.Assets
import plugin.BoinkPlugin
import plugin.Build

## The knight and the crates of `cove`, from `art`. The folders become the modules
## `Knight` and `Props`.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(
			Assets.plugin,
			{
				files: [
					{
						file: "art/knight/knight.glb",
						how: {
							clips: [
								{ clip: "Idle", loops: True },
								{ clip: "Walking_A", call: "walk", loops: True },
								{ clip: "Running_A", call: "run", loops: True },
								{ clip: "Jump_Idle", call: "fall", loops: True },
							],
							one_sided: True,
						},
					},
					{ file: "art/props/kit.glb", how: { kit: True } },
				],
			},
		),
	],
}
