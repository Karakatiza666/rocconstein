app [build] {
	packs: "../../../plugins/assets/main.roc",
	pf: platform "../../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../../.tmp/roc-boink/packages/plugin/main.roc",
}

import packs.Assets
import plugin.BoinkPlugin
import plugin.Build

build : Build
build = Build.{ plugins: [BoinkPlugin.use(Assets.plugin, { files: [{ file: "art/props/kit.glb", how: { kit: True } }] })] }
