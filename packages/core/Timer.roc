import Game

## A moment of the game, as the number of a step. An entity keeps a timer and asks it, so nothing
## counts down. A save and a rollback keep timers right, because they keep the tick.
##
##     { ..r, dies: Timer.after(c, 2.5) }      # when it spawns or changes
##     if r.dies.due(c) { .. }                 # in its step
Timer :: { at : U64 }.{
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
