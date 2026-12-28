app [build] {
	packs: "../../plugins/assets/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../.tmp/roc-boink/packages/plugin/main.roc",
}

import packs.Assets
import plugin.BoinkPlugin
import plugin.Build

## The art of the game: the folders `art/knight`, `art/props` and `art/sounds` become the modules
## `Knight`, `Props` and `Sounds`. The times of the markers are in seconds from the start of the clip.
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
								{ clip: "Walking_A", call: "walk", loops: True, markers: [{ name: "footstep", at: [0.1, 0.63] }] },
								{ clip: "Running_A", call: "run", loops: True, markers: [{ name: "footstep", at: [0.15, 0.55] }] },
								{ clip: "Jump_Idle", call: "fall", loops: True },
								{ clip: "1H_Melee_Attack_Slice_Diagonal", call: "slash", markers: [{ name: "swing", at: [0.36] }, { name: "strike", at: [0.43] }] },
							],
							masks: [{ name: "upper_body", node: "spine" }],
							sockets: [{ name: "hand", node: "handslot.r" }],
							one_sided: True,
						},
					},
					{ file: "art/props/kit.glb", how: { kit: True } },
				],
			},
		),
	],
}
