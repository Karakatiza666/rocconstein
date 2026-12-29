app [Model, main] {
	assets: "../../../packages/assets/main.roc",
	core: "../../../.tmp/roc-boink/packages/core/main.roc",
	cpu: "../../../packages/phys-cpu/main.roc",
	draw: "../../../packages/draw/main.roc",
	game: "../../../packages/game/main.roc",
	html: "../../../.tmp/roc-boink/packages/html/main.roc",
	input: "../../../packages/input/main.roc",
	math: "../../../packages/math/main.roc",
	pf: platform "../../../.tmp/roc-boink/platforms/web/main.roc",
	phys: "../../../packages/phys/main.roc",
	rb: "../../../packages/core/main.roc",
	rocco: "../../../.tmp/rocco/main.roc",
	scene: "../../../packages/scene/main.roc",
	sound: "../../../packages/sound/main.roc",
	stage: "../../../packages/stage/main.roc",
	text: "../../../packages/text/main.roc",
}

import Guard
import Signals
import Streets
import Town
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

# The game of Town.roc without a picture: the round of the guard, what it does when it sees the
# player, and the walls that stop the player. `run.sh` runs it with `boink test`.
main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, _| {}

view : View(Model)
view = text("the checks of the town")

# The model of the app, which has no use here.
Model : {}

State : Game.State(Town.W, Actions(Signals.Act), Signals.Ev, Signals.Cue)

# `n` steps with a stick.
play : State, U64, { x : F32, y : F32 } -> State
play = |state, n, stick|
	if n == 0 {
		state
	} else {
		moved : Actions(Signals.Act)
		moved = Actions.of_masks({ down: 0, pressed: 0, released: 0 }).set_value(0, { x: stick.x, y: stick.y, mx: 0, my: 0 })
		(next, _) = Game.one(Town.spec.game, state, moved, Loop.lend(Encoder.new({}), Frame.Arrivals.empty({}), Vsync, { cells: RoccoFrame.no_cells({}), readbacks: Frame.Arrivals.empty({}) }, []))
		play(next, n - 1, stick)
	}

wait : State, U64 -> State
wait = |state, n| play(state, n, { x: 0, y: 0 })

guard : State -> Guard
guard = |state| state.user.guards.fold([], |l, _, g| l.append(g)).first() ?? crash "no guard"

stand : State, F32, F32 -> State
stand = |state, x, z| Game.between(state, |g| g.edit(|w| { ..w, player: { ..w.player, x, z } }))

near : F32, F32, F32 -> Bool
near = |a, b, most| (a - b).abs() < most

begun : State
begun = Game.start(Town.spec.game, Town.start({}))

# The player stands far off, at z -17, so the guard goes its round: post_b, then post_c. The
# first leg is 20 units at 1.6 a second, 750 steps.
expect {
	g = guard(wait(begun, 780))
	near(g.x, 10, 0.1) and g.z > -5 and g.z < -3 and !g.alert and wait(begun, 780).user.halts == 0
}

# The player beside the guard: one call, and the guard follows after it has waited a second.
expect {
	seen = stand(wait(begun, 60), -5, -5)
	called = wait(seen, 2)
	before = guard(called).x
	waited = wait(called, 55)
	followed = wait(waited, 90)
	called.user.halts == 1 and guard(called).alert and near(guard(waited).x, before, 0.001) and guard(followed).x > before + 0.3 and followed.user.halts == 1
}

# The player runs away: the guard stops being on alert, and walks its round again.
expect {
	seen = wait(stand(wait(begun, 60), -5, -5), 100)
	gone = wait(stand(seen, 0, -17), 5)
	later = wait(gone, 120)
	guard(seen).alert and !guard(gone).alert and guard(later).x > guard(gone).x and later.user.halts == 1
}

# A wall of a house stops the player. The house at (5, -10) reaches from z -12 to -8.
expect {
	at_wall = play(stand(begun, 5, -15), 180, { x: 0, y: 1 })
	p = at_wall.user.player
	p.z < -12.2 and p.z > -12.5
}

# A person walks.
expect {
	first = |state| state.user.people.fold_drawn3(1, [], |l, _, _, at| l.append(at.x + at.z)).first() ?? 0
	!near(first(begun), first(wait(begun, 60)), 0.1)
}
