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
		(next, _) = Game.one(Cove.spec.game, state, moved, Loop.lend(Encoder.new({}), none, Vsync, { cells: RoccoFrame.no_cells({}), readbacks: none }, []))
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

# How often each cue was heard since `Game.sent`: footsteps, swings, knocks, coins and ropes.
heard : State -> List(U64)
heard = |state| {
	kinds = state.cues.fold([], |l, news| match news {
		Start({ what, .. }) => l.append(what.index())
		Stop(_) => l
	})
	[0, 1, 2, 3, 4].map(|k| kinds.count_if(|i| i == k))
}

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

# The feet are heard in a run, as often as the clip has steps, and not at rest.
expect {
	still = heard(wait(Game.sent(begun), 60))
	steps = heard(run(Game.sent(begun), 0, 60)).first() ?? 0
	still == [0, 0, 0, 0, 0] and steps >= 2 and steps <= 5
}

# A strike pushes the crate. The sword and the crate are heard.
expect {
	before = wait(run(begun, 2.2143, 58), 20)
	after = slash(Game.sent(before))
	x_of = |s| (things(s, False).last() ?? crash "no crate").body.at.x
	sounds = heard(after)
	x_of(after) > x_of(before) + 0.3 and sounds.get(1) == Ok(1) and (sounds.get(2) ?? 0) > 0
}

# The player who falls into the sea comes back to the start.
expect {
	lost = wait(run(begun, 1.5707964, 180), 60)
	at_home = the_player(lost).body
	run_out = [0, 30, 60, 90, 120, 150].any(|n| the_player(run(begun, 1.5707964, 90 + n)).body.at.y < 0)
	run_out and at_home.at.y > 0
}

# A jump leaves the ground, and the landing is heard.
expect {
	up = play(Game.sent(begun), 15, { stick: rest, pressed: 512 })
	down = wait(up, 60)
	the_player(up).body.at.y > 1.5 and the_player(down).body.grounded and heard(down) == [1, 0, 0, 0, 0]
}

# Strikes break the rope of a lamp, which falls to the ground.
expect {
	there = wait(run(begun, -2.35, 96), 30)
	hung = |s| things(s, True).count_if(|l| l.joint != Free)
	struck = slash(slash(slash(slash(there))))
	low = things(struck, True).map(|l| l.body.at.y)
	hung(there) == 3 and hung(struck) == 2 and low.any(|y| y < 0.4) and heard(struck).get(4) == Ok(1)
}

# With the back to the south wall, the camera is close and looks from above.
expect {
	there = wait(run(begun, 3.1415927, 240), 30)
	looks = Game.between(there, |g| g.edit(|w| { ..w, yaw: 0, pitch: -0.3 }))
	{ at, .. } = the_player(there).body
	eye = |s| s.user.chase.camera({ at: { x: at.x, y: at.y + 0.6, z: at.z }, yaw: 0, pitch: -0.3, alpha: 1 }).eye
	free = eye(wait(Game.between(begun, |g| g.edit(|w| { ..w, yaw: 0, pitch: -0.3 })), 60))
	close = eye(wait(looks, 60))
	near(free.y - at.y, 0.6 + 6 * 0.29552, 0.1) and at.z - close.z < 0.4 and close.y > at.y + 2.5
}
