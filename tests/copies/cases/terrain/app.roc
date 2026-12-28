app [Model, main] {
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-16-0107675",
	stage: "../../../../packages/stage/main.roc",
	stream: "../../../../packages/stream/main.roc",
	terrain: "../../../../packages/terrain/main.roc",
	math: "../../../../packages/math/main.roc",
}

import pf.App
import World

# The cases of `terrain`, in the order of bounds.txt. A turn is 16 frames. The entity count is
# the number of slots of the cache and of the vertex buffer, so a copy of a list of them grows
# with it.
#
# | Case | Name | What a frame runs |
# | --- | --- | --- |
# | 0 | still | a look and the draw of the tiles |
# | 1 | walk | the same, with a camera that walks to and fro, so tiles load and are uploaded |
# | 2 | arrivals | a turn with no picture that uploads a tile from the mail |

Model : World.Model

main : App(Model)
main = App.{ cases: 3, init: World.start, turn: |model, case| World.frames(model, case, 16) }
