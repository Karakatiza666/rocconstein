## world: what the world panel of the IDE knows and does, with no window and no GPU. ../README.md
## has the keys and the rules.
##
## | Module | Use |
## |---|---|
## | `Panel` | the state of the panel: the last good world, the camera, a drag |
## | `Spot` | the numbers of `.at` and `.turn` in the text of an item |
## | `Shown` | how a row of the level looks, and what a ray hits |
## | `Follow` | where the items are after edits that the rows do not know yet |
## | `Eye` | the camera |
## | `Grips` | the handles of the selected item |
## | `Fields` | the values of the selected item for the inspector, and the edit of one |
## | `Plan` | the map of `areas` in a file, seen from above: its points and a drag of them |
## | `Grid` | the items of one call as rows of the table view |
package
	[Eye, Fields, Follow, Grid, Grips, Panel, Plan, Shown, Spot]
	{
		areas: "../../packages/areas/main.roc",
		assets: "../../packages/assets/main.roc",
		core: "../../.tmp/roc-boink/packages/core/main.roc",
		dvui: "../../.tmp/roc-boink/packages/dvui/main.roc",
		math: "../../packages/math/main.roc",
		phys: "../../packages/phys/main.roc",
		roc: "nightly-2026-12-28-23ebd0a",
		rocl: "../../.tmp/roc-boink/packages/rocl/main.roc",
		scene: "../../packages/scene/main.roc",
		session: "../session/main.roc",
	}
