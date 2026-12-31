app [build] {
	packs: "../../../plugins/assets/main.roc",
	pf: platform "../../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../../.tmp/roc-boink/packages/plugin/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import packs.Assets

# The images and sounds of art/ become the pack and the module `Art`. The low click has a better
# quality than the default.
build : Build
build = Build.{ plugins: [BoinkPlugin.use(Assets.plugin, { sounds: [{ file: "art/low.wav", quality: High }] })] }
