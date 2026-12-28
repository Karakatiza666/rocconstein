app [Model, main] {
	anim: "../../packages/anim/main.roc",
	assets: "../../packages/assets/main.roc",
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../packages/phys-cpu/main.roc",
	draw: "../../packages/draw/main.roc",
	game: "../../packages/game/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../packages/input/main.roc",
	math: "../../packages/math/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../packages/phys/main.roc",
	rb: "../../packages/core/main.roc",
	rocco: "../../.tmp/rocco/main.roc",
	scene: "../../packages/scene/main.roc",
	sound: "../../packages/sound/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import Cove
import Pieces
import Player
import Signals
import World
import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.View
import game.Loop
import html.Html exposing [text]
import input.Actions
import phys.Phys
import rb.Game
import rocco.RoccoFrame

# The game of Cove.roc without a picture: the steps of a player who climbs, rides the raft, and
# strikes crates and lamps. `tests/cove/run.sh` runs it with `boink test`.
main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, _| {}

view : View(Model)
view = text("the checks of cove")

# The model of the app, which has no use here.
Model : {}

State : Game.State(World.W, Actions(Signals.Act), Signals.Ev, Signals.Cue)

# `n` steps with a stick and with the actions of `pressed` in the first one.
play : State, U64, { stick : { x : F32, y : F32 }, pressed : U64 } -> State
play = |state, n, { stick, pressed }|
	if n == 0 {
		state
	} else {
		moved : Actions(Signals.Act)
		moved = Actions.of_masks({ down: pressed, pressed, released: 0 }).set_value(0, { x: stick.x, y: stick.y, mx: 0, my: 0 })
		(next, _) = Game.one(Cove.spec.game, state, moved, Loop.lend(Encoder.new({}), none, Vsync, RoccoFrame.no_cells({}), []))
		play(next, n - 1, { stick, pressed: 0 })
	}

none : Frame.Arrivals
none = Frame.Arrivals.empty({})

rest : { x : F32, y : F32 }
rest = { x: 0, y: 0 }

wait : State, U64 -> State
wait = |state, n| play(state, n, { stick: rest, pressed: 0 })

# Run for `n` steps toward the angle `yaw`.
run : State, F32, U64 -> State
run = |state, yaw, n| play(Game.between(state, |g| g.edit(|w| { ..w, yaw })), n, { stick: { x: 0, y: 1 }, pressed: 0 })

slash : State -> State
slash = |state| play(state, 60, { stick: rest, pressed: 1024 })

# The game after the level came in and all things lie still.
begun : State
begun = wait(Game.start(Cove.spec.game, World.start({})), 60)

the_player : State -> Player
the_player = |state| state.user.players.fold([], |l, _, p| l.append(p)).first() ?? crash "no player"

raft_x : State -> F32
raft_x = |state| state.user.rafts.fold(0, |_, _, r| r.body.at.x)

things : State, Bool -> List(Pieces.Loose)
things = |state, lamps| state.user.loose.fold([], |l, _, t| if (t.is_lamp() == lamps) l.append(t) else l)

near : F32, F32, F32 -> Bool
near = |a, b, by| (a - b).abs() < by

# The crates lie on the ground and on each other, and the lamps hang on their ropes.
expect {
	heights = things(begun, False).map(|c| c.body.at.y)
	List.map2(heights, [0.5, 0.5, 0.5, 1.5, 1.5, 2.5, 0.5], |a, b| near(a, b, 0.03)) == List.repeat(True, 7)
}

expect things(begun, True).map(|l| near(l.body.at.y, 1.9, 0.03) and l.joint != Free) == [True, True, True]

expect the_player(begun).body.grounded and near(the_player(begun).body.at.y, 1, 0.03)

# Over the steps to the terrace, always on the ground.
expect {
	stops = [30, 30, 30, 30, 30, 30].fold([begun], |l, n| l.append(run(l.last() ?? begun, 0, n)))
	end = the_player(stops.last() ?? begun)
	near(end.body.at.y, 1.9, 0.05) and end.body.at.z > 10 and stops.all(|s| the_player(s).body.grounded)
}

# On the raft the player stands still on the boards, and the raft carries it to the islet.
expect {
	at_edge = wait(run(begun, 1.38, 118), 440)
	aboard = wait(run(at_edge, 1.5707964, 50), 30)
	later = wait(aboard, 200)
	offset = |s| the_player(s).body.at.x - raft_x(s)
	near(offset(later), offset(aboard), 0.05) and raft_x(later) > raft_x(aboard) + 3 and near(the_player(later).body.at.y, 1, 0.05)
}

# A strike pushes the crate and is heard.
expect {
	before = run(begun, 2.2143, 58)
	after = slash(wait(before, 20))
	x_of = |s| (things(s, False).last() ?? crash "no crate").body.at.x
	x_of(after) > x_of(before) + 0.3
}

# Strikes break the rope of a lamp, which falls to the ground.
expect {
	there = wait(run(begun, -2.35, 96), 30)
	hung = |s| things(s, True).count_if(|l| l.joint != Free)
	struck = slash(slash(slash(slash(there))))
	low = things(struck, True).map(|l| l.body.at.y)
	hung(there) == 3 and hung(struck) == 2 and low.any(|y| y < 0.4)
}
