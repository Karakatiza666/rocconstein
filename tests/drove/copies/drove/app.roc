app [Model, main] {
	core: "../../../../packages/core/main.roc",
	flocks: "../../../../examples/drove/flocks/main.roc",
	pf: platform "../../../copies/platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App
import flocks.Drove
import flocks.Script

# The steps of examples/drove, in the order of bounds.txt. `n` animals in 8 flocks.
#
# | Case | Name | What a frame runs |
# | --- | --- | --- |
# | 0 | walk | a step, with a new goal for one flock in the first frame of a turn |
# | 1 | flee | a step with a wolf that runs through a flock |
# | 2 | ground | a step in which snow falls or melts, and rocks close the pass or open it |

Model : { world : Drove.World, homes : List(Drove.Point), frame : U64 }

main : App(Model)
main = App.{ cases: 3, init, turn }

init : U64, U64 -> Model
init = |_, n| {
	homes = Script.homes(1)
	{ world: Drove.start({ each: (n // 8).to_u32_wrap(), homes, seed: 1 }), homes, frame: 0 }
}

turn : Model, U64 -> Model
turn = |{ world, homes, frame }, case| {
	i = frame % 8
	goal = homes.get((i + frame // 8 + 1) % 8) ?? { x: 0, z: 0 }
	at = homes.get(i) ?? { x: 0, z: 0 }
	deed = if (case == 0) Go(i, goal) else if (case == 1) Run({ x: at.x, z: at.z, vx: 6, vz: 0, r: 12, fear: 1, life: 0.5 }) else Snow
	{ world: steps(Drove.act(world, deed), case, 0), homes, frame: frame + 1 }
}

steps : Drove.World, U64, U64 -> Drove.World
steps = |w, case, k|
	if k == 5 {
		w
	} else {
		changed = if (case == 2) Drove.act(w, if (k == 1) Slide else if (k == 2) Thaw else if (k == 3) Clear else Snow) else w
		steps(Drove.step(changed), case, k + 1)
	}
