app [build] {
	pf: platform "../../../.tmp/roc-boink/platforms/plugin/main.roc",
	plugin: "../../../.tmp/roc-boink/packages/plugin/main.roc",
	rocl: "../../../.tmp/roc-boink/plugins/rocl/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import rocl.Rocl

# `Lane.rocl` becomes the module `Lane`.
build : Build
build = Build.{ plugins: [BoinkPlugin.use(Rocl.plugin, {})] }
