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
	save: "../../packages/save/main.roc",
	scene: "../../packages/scene/main.roc",
	sound: "../../packages/sound/main.roc",
	stage: "../../packages/stage/main.roc",
	text: "../../packages/text/main.roc",
}

import Cove
import CoveSave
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
import save.Save

# Saves of the game of Cove.roc without a picture: a save in a jump, on the raft and with a broken
# rope, loaded into another game, goes on with the bits of the saved one. `tests/save/run.sh` runs
# it with `boink test`.
main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, _| {}

view : View(Model)
view = text("the save checks of cove")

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

# The game after one more step with the state of its world asked for, and its file.
saved : State -> (State, List(U8))
saved = |state| {
	marked = Game.between(state, |g| g.over(World.sim, |s| s.checkpoint()))
	after = wait(marked, 1)
	file = Save.write_game(CoveSave.sections({}), after)
	(Game.between(after, |g| g.over(World.sim, |s| s.release())), file)
}

# A file of the same game without the state of its world.
without_world : State -> List(U8)
without_world = |state| Save.write_game(CoveSave.sections({}), state)

# The load of `file` into `running`.
load : State, List(U8) -> State
load = |running, file| CoveSave.load(running, file) ?? crash "the save does not load"

# A game that was just started, as after a reload of the page.
started : State
started = Game.start(Cove.spec.game, World.start({}))

line : State -> Str
line = |s| CoveSave.line(s.user)

# The next free joint of the world: the joints of the game take the slots below it.
joints : State -> U32
joints = |s| {
	spec : Phys.JointSpec
	spec = { a: Phys.Body.make(0, 0), b: World, on_a: Phys.identity, on_b: Phys.identity, kind: Ball({ swing: 3, twist: 3 }), collide: False, break_at: Never }
	crate = things(s, False).first() ?? crash "no crate"
	id = crate.body.id() ?? crash "the crate has no body"
	match s.user.sim.join({ ..spec, a: id }).1 {
		Ok(joint) => joint.slot()
		Err(_) => 999
	}
}

# In the air, after a jump with a run.
mid_jump : State
mid_jump = play(run(begun, 0, 40), 12, { stick: { x: 0, y: 1 }, pressed: 512 })

# The same pose and velocity, and the same bits for the 120 steps after it, in a game that was
# running and in one that was just started.
jump_on : State -> Str
jump_on = |s| line(play(s, 120, { stick: { x: 0, y: 1 }, pressed: 0 }))

expect {
	(want, _) = saved(mid_jump)
	body = the_player(want).body
	# The engine keeps the speed of a fall in the state of its world, not in `Body.v`.
	!body.grounded and body.at.y > 1.5
}

expect {
	(want, file) = saved(mid_jump)
	line(load(wait(want, 90), file)) == line(want)
}

expect {
	(want, file) = saved(mid_jump)
	line(load(started, file)) == line(want)
}

expect {
	(want, file) = saved(mid_jump)
	jump_on(load(wait(want, 90), file)) == jump_on(want)
}

expect {
	(want, file) = saved(mid_jump)
	jump_on(load(started, file)) == jump_on(want)
}

# On the raft in the middle of the water.
on_raft : State
on_raft = wait(wait(run(wait(run(begun, 1.38, 118), 440), 1.5707964, 50), 30), 120)

expect {
	(want, file) = saved(on_raft)
	loaded = load(started, file)
	x = raft_x(want)
	x > 12 and near(the_player(want).body.at.y, 1, 0.05) and line(loaded) == line(want)
		and line(wait(loaded, 200)) == line(wait(want, 200))
}

# With the lamps on their ropes: the joints are those of the save, not two of each.
expect {
	(want, file) = saved(begun)
	loaded = load(started, file)
	# A loaded body joins the world in the first step after the load.
	line(loaded) == line(want) and joints(want) == 3 and joints(wait(loaded, 1)) == 3
		and line(wait(loaded, 120)) == line(wait(want, 120))
}

# One rope broke before the save: it does not come back, and the two that are left are the same.
struck : State
struck = {
	there = wait(run(begun, -2.35, 96), 30)
	slash(slash(slash(slash(there))))
}

hanging : State -> U64
hanging = |s| things(s, True).count_if(|l| l.joint != Free)

expect {
	(want, file) = saved(struck)
	loaded = load(started, file)
	hanging(want) == 2 and hanging(loaded) == 2 and line(loaded) == line(want)
		and line(wait(loaded, 300)) == line(wait(want, 300)) and hanging(wait(loaded, 300)) == 2
}

# Without the state of the world, the lamps that hung get new ropes and go on hanging.
expect {
	want = struck
	loaded = load(started, without_world(want))
	later = wait(loaded, 240)
	up = things(later, True).count_if(|l| l.joint != Free and l.body.at.y > 1.5)
	hanging(loaded) == 2 and joints(loaded) == 2 and up == 2
}

# A damaged file gives an error, and the game that runs stays.
expect {
	(_, file) = saved(begun)
	half = file.sublist({ start: 0, len: file.len() // 2 })
	flipped = file.update(file.len() // 2, |b| b.plus_wrap(1)) ?? []
	[half, flipped, [], [1, 2, 3]].all(|bad| match CoveSave.load(begun, bad) {
		Err(_) => True
		Ok(_) => False
	})
}
