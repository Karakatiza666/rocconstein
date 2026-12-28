import rb.Game

## A run of the game again, from its inputs. `play` runs the steps with no clock.
##
## A `Fixed` world needs only the inputs. In a `WhenReady` world, each step reads the newest
## result, so the views depend on time. The value is the note of these views
## (`Loop.contacts_noted`): for each step, how many steps old the view was (1 to 3, 2 bits a step).
## A replay with the note reads the same views, and holds until each arrives.
##
## The list has its room from the start, so a note allocates only past `steps`.
Replay :: { words : List(U64), len : U64 }.{

	## An empty note with room for `steps` steps.
	new : U64 -> Replay
	new = |steps| { words: List.with_capacity((steps + 31) // 32), len: 0 }

	## No note: each step reads what is there.
	none : Replay
	none = { words: [], len: 0 }

	## Run the steps after the present one, with `inputs` from the first step of the game on:
	## `inputs[0]` is that of step 1. It ends after the last input, or when a step is held, because
	## the result of a worker is not there. Then call it again with the mail of the next turn.
	##
	## A note counts the steps of the `Sim`. To replay a run that started with a load, load the same
	## save again, put the note of the run into the new world, and call `play_from`.
	play : Game.Spec(w, i, ev, c, x), Game.State(w, i, ev, c), List(i), x -> (Game.State(w, i, ev, c), x)
	# A loop and no recursion: with a recursive `play` in the program, nightly-2026-12-16 copied the
	# world in each turn, also in turns with no replay.
	play = |spec, state, inputs, lent| Replay.play_from(spec, state, 1, inputs, lent)

	## `play` for inputs that start later: `inputs[0]` is that of step `first`, such as the step
	## after a loaded save.
	play_from : Game.Spec(w, i, ev, c, x), Game.State(w, i, ev, c), U64, List(i), x -> (Game.State(w, i, ev, c), x)
	play_from = |spec, state, first, inputs, lent| {
		var $state = state
		var $lent = lent
		var $more = True
		while $more {
			# Past the end of the list also when the next step is before `first`.
			match inputs.get(Game.tick($state).plus_wrap(1).minus_wrap(first)) {
				Ok(input) => {
					(next, lent2) = Game.one(spec, $state, input, $lent)
					$more = !Game.held(next)
					$state = next
					$lent = lent2
				}
				Err(_) => {
					$more = False
				}
			}
		}
		($state, $lent)
	}

	## The steps noted so far.
	len : Replay -> U64
	len = |r| r.len

	## Note that step `len + 1` read the view of step `view`. A lost step, or a view more than
	## 3 steps old, is noted as 0: a replay then does not force it.
	push : Replay, U64, Bool -> Replay
	push = |r, view, lost| {
		{ words, len: noted_steps } = r
		step = noted_steps + 1
		lag = if (lost or view >= step or step - view > 3) 0 else step - view
		shift = ((noted_steps % 32) * 2).to_u8_wrap()
		bits = lag.shl_wrap(shift)
		if noted_steps % 32 == 0 {
			{ words: words.append(bits), len: step }
		} else {
			i = noted_steps // 32
			old = words.get(i) ?? 0
			{ words: words.set(i, old.bitwise_or(bits)) ?? [], len: step }
		}
	}

	## Engine: `push` for step `step`, if the note does not have it yet.
	push_new : Replay, U64, U64, Bool -> Replay
	push_new = |r, step, view, lost| if (step == r.len + 1) r.push(view, lost) else r

	## The view that step `step` (from 1) read. `Free`: not noted.
	view_at : Replay, U64 -> [At(U64), Free]
	view_at = |r, step|
		if step == 0 or step > r.len {
			Free
		} else {
			i = step - 1
			lag = (r.words.get(i // 32) ?? 0).shr_zf_wrap(((i % 32) * 2).to_u8_wrap()).bitwise_and(3)
			if (lag == 0) Free else At(step - lag)
		}
}

# Tests.

noted : List(U64) -> Replay
noted = |lags| lags.fold(Replay.new(8), |r, lag| r.push(r.len() + 1 - lag, False))

expect noted([1, 2, 2, 1]).len() == 4

expect {
	r = noted([1, 2, 2, 1, 3])
	r.view_at(1) == At(0) and r.view_at(2) == At(0) and r.view_at(3) == At(1) and r.view_at(4) == At(3) and r.view_at(5) == At(2)
}

expect noted([1]).view_at(0) == Free and noted([1]).view_at(2) == Free

# Lost, too old, and a view at or past the step are not forced.
expect Replay.new(4).push(0, True).view_at(1) == Free

expect Replay.new(4).push(1, False).view_at(1) == Free

expect noted([1, 1, 1, 1]).push(0, False).view_at(5) == Free

# Past 32 steps the note goes into the next word.
expect {
	var $r = Replay.new(64)
	var $i = 0.U64
	while $i < 70 {
		$r = $r.push($i - (if ($i > 0 and $i % 2 == 0) 1 else 0), False)
		$i = $i + 1
	}
	$r.view_at(32) == At(31) and $r.view_at(33) == At(31) and $r.view_at(70) == At(69) and $r.view_at(69) == At(67)
}

# `push_new` adds the next step only.
expect noted([1, 2]).push_new(2, 1, False).len() == 2 and noted([1, 2]).push_new(4, 3, False).len() == 2 and noted([1, 2]).push_new(3, 1, False).view_at(3) == At(1)

expect Replay.none.len() == 0 and Replay.none.view_at(1) == Free
