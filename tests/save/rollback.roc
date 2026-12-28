app [Model, main] {
	core: "../../.tmp/roc-boink/packages/core/main.roc",
	html: "../../.tmp/roc-boink/packages/html/main.roc",
	pf: platform "../../.tmp/roc-boink/platforms/web/main.roc",
	rb: "../../packages/core/main.roc",
	save: "../../packages/save/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [text]
import rb.Game
import rb.Out
import rb.Rewind
import rb.Store
import save.Save

# A game with no physics, rolled back 8 steps and loaded from a save: each cue is heard once.
# `tests/save/run.sh` runs it with `boink test`.
main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, _| {}

view : View(Model)
view = text("the rollback checks")

# The model of the app, which has no use here.
Model : {}

# A ball that bounces between two walls. A kick from the input turns it round.
Ball := { x : F32, v : F32 }.{
	encoder_for : _
	parser_for : _

	pose : Ball -> Store.Pose
	pose = |b| { x: b.x, y: 0, angle: 0 }

	alive : Ball -> Bool
	alive = |_| True

	step : Ball, Game.Ctx(U8), Emits -> (Ball, Emits)
	step = |b, c, out| {
		turned = if (c.input == 1) -b.v else b.v
		next = b.x + turned
		if next < 0 or next > 10 {
			({ x: b.x, v: -turned }, out.cue(Bounce(c.tick)))
		} else {
			({ x: next, v: turned }, if (c.input == 1) out.cue(Kick(c.tick)) else out)
		}
	}
}

Cue := [Bounce(U64), Kick(U64)].{
	index : Cue -> U64
	index = |c| match c {
		Bounce(_) => 0
		Kick(_) => 1
	}
}

W : { balls : Store(Ball), ticks : U64 }

Emits : Out({}, Cue)

balls : Game.Lens(W, Store(Ball), b, c)
balls = |w, b, f| {
	(a, c) = f(w.balls, b)
	({ ..w, balls: a }, c)
}

spec : Game.Spec(W, U8, {}, Cue, {})
spec = {
	step_ns: 16666667,
	max_steps: 1,
	events: 4,
	cues: { room: 64, window: 16 },
	stores: [Game.store("balls", balls)],
	phases: [Game.each_out("balls", balls, |_| {}, |b, c, _, out| b.step(c, out))],
	huds: [],
	merge: |a, _| a,
}

world : {} -> W
world = |{}| { balls: Store.with_capacity(4), ticks: 0 }

State : Game.State(W, U8, {}, Cue)

start : {} -> State
start = |{}| Game.between(Game.start(spec, world({})), |g| g.spawn(balls, { x: 9, v: 0.4 }))

# The input of each step: a kick at steps 27 and 36.
input : U64 -> U8
input = |tick| if (tick == 27 or tick == 36) 1 else 0

# What one frame of one step tells: the cues that start and the ids that stop.
Heard : { started : List(Str), stopped : List(U32) }

name : Cue -> Str
name = |c| match c {
	Bounce(tick) => "bounce ${tick.to_str()}"
	Kick(tick) => "kick ${tick.to_str()}"
}

frame : State, (U64 -> U8), Heard -> (State, Heard)
frame = |state, inputs, heard| {
	(next, _) = Game.one(spec, state, inputs(Game.tick(state) + 1), {})
	heard2 = next.cues.fold(heard, |h, news| match news {
		Start(cue) => { ..h, started: h.started.append(name(cue.what)) }
		Stop(id) => { ..h, stopped: h.stopped.append(id) }
	})
	(Game.sent(next), heard2)
}

copy : W, W -> W
copy = |into, from| { ..from, balls: into.balls.copy_from(from.balls) }

kept : {} -> Game.Kept(W, {})
kept = |{}| Game.kept(Game.start(spec, world({})))

# Run to step `end`, keeping each step.
run : State, Rewind(W, {}), Heard, (U64 -> U8), U64 -> (State, Rewind(W, {}), Heard)
run = |state, rewind, heard, inputs, end|
	if Game.tick(state) >= end {
		(state, rewind, heard)
	} else {
		(next, heard2) = frame(state, inputs, heard)
		run(next, rewind.keep(next, copy), heard2, inputs, end)
	}

nothing : Heard
nothing = { started: [], stopped: [] }

first : (State, Rewind(W, {}), Heard)
first = run(start({}), Rewind.new(32, kept), nothing, input, 40)

xs : State -> List(F32)
xs = |s| s.user.balls.fold([], |l, _, b| l.append(b.x))

# Eight steps back and the same inputs: the same balls, and no cue is heard again.
expect {
	(end, rewind, heard) = first
	back = rewind.back(end, 32, copy) ?? crash "the step is gone"
	(again, _, after) = run(back, rewind, nothing, input, 40)
	heard.started == ["bounce 3", "kick 27", "kick 36"] and xs(again) == xs(end) and after == nothing
}

# Other inputs after the step: the kick that did not happen stops, and only the new cues start.
expect {
	(end, rewind, _) = first
	back = rewind.back(end, 32, copy) ?? crash "the step is gone"
	(_, _, after) = run(back, rewind, nothing, |_| 0, 40)
	after.started == [] and after.stopped.len() == 1
}

# A load of the save of step 32 into the game of step 40: the cues of the running game stop, none
# starts again, and `Rewind` gives no step from before the load.
expect {
	(end, rewind, _) = first
	at_save = rewind.back(end, 32, copy) ?? crash "the step is gone"
	file = Save.write_game(sections({}), at_save)
	loaded = Save.read_game(sections({}), Game.start(spec, world({})), file) ?? crash "the save does not load"
	game = Game.load(end, Game.kept(loaded), Game.tick(loaded))
	(next, heard) = frame(game, |_| 0, nothing)
	xs(loaded) == xs(at_save) and heard.started == [] and !heard.stopped.is_empty() and gone(rewind.back(next, 30, copy))
}

gone : Try(State, [Gone]) -> Bool
gone = |got| match got {
	Ok(_) => False
	Err(Gone) => True
}

sections : {} -> List(Save.Section(W))
sections = |_| [Save.store("balls", 4, balls)]
