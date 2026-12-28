import Game

## A moment of the game, as the number of a step. An entity keeps a timer and asks it, so nothing
## counts down. A save and a rollback keep timers right, because they keep the tick.
##
##     { ..r, dies: Timer.after(c, 2.5) }      # when it spawns or changes
##     if r.dies.due(c) { .. }                 # in its step
Timer :: { at : U64 }.{
	is_eq : _
	encoder_for : _
	parser_for : _

	## The step with this number.
	at : U64 -> Timer
	at = |tick| { at: tick }

	never : Timer
	never = { at: 0xFFFF_FFFF_FFFF_FFFF }

	## `seconds` from this step, rounded up to whole steps, at least 1.
	after : Game.Ctx(i), F32 -> Timer
	after = |c, seconds| {
		# 0.1 s are 6.0000002 steps of 1/60 s in F32: a part of a step below 0.001 does not count.
		steps = if (seconds > 0) (seconds / c.dt + 0.999).to_u64_wrap() else 0
		{ at: c.tick + steps.max(1) }
	}

	## True in one step only.
	due : Timer, Game.Ctx(i) -> Bool
	due = |t, c| t.at == c.tick

	## True in the step of the timer and in all steps after it.
	past : Timer, Game.Ctx(i) -> Bool
	past = |t, c| t.at <= c.tick
}

# ------------------------------------------------------------ tests

at_tick : U64, F32 -> Game.Ctx({})
at_tick = |tick, dt| { tick, dt, input: {} }

steps_after : F32, F32 -> U64
steps_after = |seconds, dt| Timer.after(at_tick(100, dt), seconds).at - 100

# Whole steps, rounded up. A length that F32 makes a little too long gets no extra step.
expect [0.1, 0.11, 1, 60].map(|s| steps_after(s, 1 / 60.F32)) == [6, 7, 60, 3600]
expect [0.01, 0.05, 0.051].map(|s| steps_after(s, 0.01)) == [1, 5, 6]

# At least 1, so a timer of this step is never due in this step.
expect [0, -1, 0.0001].map(|s| steps_after(s, 0.01)) == [1, 1, 1]

expect {
	t = Timer.at(5)
	[4, 5, 6].map(|n| (t.due(at_tick(n, 1)), t.past(at_tick(n, 1)))) == [(False, False), (True, True), (False, True)]
}

expect !Timer.never.past(at_tick(0xFFFF_FFFF_FFFF, 1))
