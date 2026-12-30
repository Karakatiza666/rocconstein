app [build] {
	packs: "../../plugins/assets/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../.tmp/roc-boink/packages/plugin/main.roc",
}

import packs.Assets
import plugin.BoinkPlugin
import plugin.Build

## The plugins of examples/trek, with the heights of world.mjs as the land `Vale.land`.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(
			Assets.plugin,
			{
				lands: [
					{
						file: "art/vale/land",
						how: { low: 0, high: 160, spacing: 1, paint: Rules([{ material: 5, above: 99 }, { material: 4, steeper: 0.85 }, { material: 2, above: 60 }]) },
					},
				],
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
