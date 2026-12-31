app [Model, main] {
	core: "../../../../packages/core/main.roc",
	stream: "../../../../packages/stream/main.roc",
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import World

# The cases of `stream`, in the order of bounds.txt. A turn is 25 frames. The entity count is the
# number of slots of the cache, so a copy of a list of the cache grows with it.
#
# | Case | Name | What a frame runs |
# | --- | --- | --- |
# | 0 | still | a look, the answers, the jobs, the makers and one step, with a focus that stays |
# | 1 | walk | the same, with a focus that walks to and fro, so cells leave, enter and load |
# | 2 | inline | the walk with `next` and `deliver` in place of lanes and mail |
# | 3 | rewind | the walk, and the zone copied each frame, as `Rewind` does |
# | 4 | failing | the walk, with each third answer lost |
# | 5 | holes | `inline`, where each fifth load says that the cell is missing |
# | 6 | restart | the walk, with another seed every 10 frames |
# | 7 | renew | the walk, with `renew` to another seed every 10 frames |

Model : World.Model

main : App(Model)
main = App.{ cases: 8, init: World.start, turn: |model, case| World.frames(model, case, 25) }
