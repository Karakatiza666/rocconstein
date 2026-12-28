import Game

## The worlds of the last steps, each in its own lists, so a game can go back and run steps again
## with other input.
##
## `copy(into, from)` gives the content of `from` in the lists of `into`. The game writes it once,
## with `Store.copy_from` for each store:
##
##     copy = |into, from| { ..from, rocks: into.rocks.copy_from(from.rocks) }
##
## A store that `copy` forgets gives the right world, but the next change of it copies its lists.
Rewind(w, ev) :: { rows : List(Rewind.Row(w, ev)) }.{
	Row(w, ev) : { tick : U64, kept : Game.Kept(w, ev) }

	## Room for the last `n` steps, at least 1. `empty` makes a world whose stores have the room of
	## the stores of the game.
	new : U64, ({} -> Game.Kept(w, ev)) -> Rewind(w, ev)
	new = |n, empty| {
		count = n.max(1)
		var $rows = List.with_capacity(count)
		var $i = 0.U64
		while $i < count {
			$rows = $rows.append({ tick: no_tick, kept: empty({}) })
			$i = $i + 1
		}
		{ rows: $rows }
	}

	## Call it after each step.
	keep : Rewind(w, ev), Game.State(w, i, ev, c), (w, w -> w) -> Rewind(w, ev)
	keep = |{ rows }, state, copy| {
		tick = Game.tick(state)
		n = rows.len()
		{ rows: rows.update(tick % n, |r| { tick, kept: Game.copy_kept(r.kept, Game.kept(state), copy) }) ?? [] }
	}

	## The game as it was after step `tick`. The cues of later steps are in doubt until the steps
	## run again (`Game.one`). `Gone`: the step is too old, was not kept, or did not run yet.
	back : Rewind(w, ev), Game.State(w, i, ev, c), U64, (w, w -> w) -> Try(Game.State(w, i, ev, c), [Gone])
	back = |{ rows }, state, tick, copy|
		match rows.get(tick % rows.len()) {
			# Rows after the present step are left from a run that was taken back.
			Ok(r) => if (r.tick == tick and tick <= Game.tick(state)) Ok(Game.restore(state, r.kept, tick, copy)) else Err(Gone)
			Err(_) => Err(Gone)
		}
}

# The tick of a row that holds no step.
no_tick : U64
no_tick = 0xFFFF_FFFF_FFFF_FFFF
