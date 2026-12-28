import Events
import Game
import Store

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
	Row(w, ev) : { tick : U64, loads : U64, kept : Game.Kept(w, ev) }

	## Room for the last `n` steps, at least 1. `empty` makes a world whose stores have the room of
	## the stores of the game.
	new : U64, ({} -> Game.Kept(w, ev)) -> Rewind(w, ev)
	new = |n, empty| {
		count = n.max(1)
		var $rows = List.with_capacity(count)
		var $i = 0.U64
		while $i < count {
			$rows = $rows.append({ tick: no_tick, loads: 0, kept: empty({}) })
			$i = $i + 1
		}
		{ rows: $rows }
	}

	## Call it after each step.
	keep : Rewind(w, ev), Game.State(w, i, ev, c), (w, w -> w) -> Rewind(w, ev)
	keep = |{ rows }, state, copy| {
		tick = Game.tick(state)
		n = rows.len()
		loads = Game.loads(state)
		{ rows: rows.update(tick % n, |r| { tick, loads, kept: Game.copy_kept(r.kept, Game.kept(state), copy) }) ?? [] }
	}

	## The game as it was after step `tick`. The cues of later steps are in doubt until the steps
	## run again (`Game.one`). `Gone`: the step is too old, was not kept, did not run yet, or was
	## kept before the last load of a save.
	back : Rewind(w, ev), Game.State(w, i, ev, c), U64, (w, w -> w) -> Try(Game.State(w, i, ev, c), [Gone])
	back = |{ rows }, state, tick, copy|
		match rows.get(tick % rows.len()) {
			# Rows after the present step are left from a run that was taken back.
			Ok(r) => if (r.tick == tick and tick <= Game.tick(state) and r.loads == Game.loads(state)) Ok(Game.restore(state, r.kept, tick, copy)) else Err(Gone)
			Err(_) => Err(Gone)
		}
}

# The tick of a row that holds no step.
no_tick : U64
no_tick = 0xFFFF_FFFF_FFFF_FFFF

# ------------------------------------------------------------ tests

# A world with all that a rollback must bring back: a store whose entities come and go, a scalar,
# events that wait for the next step, and cues.
Seed := { x : F32, dies : U64 }.{
	pose : Seed -> Store.Pose
	pose = |s| { x: s.x, y: 0, angle: 0 }

	alive : Seed -> Bool
	alive = |s| s.dies > 0
}

Note := [Born(U64), Died(F32)].{
	index : Note -> U64
	index = |n| match n {
		Born(_) => 0
		Died(_) => 1
	}
}

W : { seeds : Store(Seed), total : U64 }

seeds : Game.Lens(W, Store(Seed), b, c)
seeds = |w, b, f| {
	(a, c) = f(w.seeds, b)
	({ ..w, seeds: a }, c)
}

# The input is the number of new seeds. A seed lives 5 steps. Each death adds to the total one
# step later, by an event that waits.
spec : Game.Spec(W, U64, U64, Note, {})
spec = {
	step_ns: 10000000,
	max_steps: 1,
	events: 8,
	cues: { room: 256, window: 8 },
	stores: [Game.store_gone("seeds", seeds, |g, id, s| g.emit(id.key() % 7 + 1).cue(id.key(), Died(s.x)))],
	phases: [
		Game.each("seeds", seeds, |s, c| { x: s.x + c.dt, dies: s.dies - 1 }),
		Game.on("deaths", |g, _, n| g.edit(|w| { ..w, total: w.total * 3 % 1000003 + n })),
		Game.run("births", |g, c| {
			made = g.spawn_n(seeds, c.input, c.tick, |tick, i| { x: (tick * 10 + i).to_f32(), dies: 5 })
			if (c.input > 0) made.cue(0, Born(c.input)) else made
		}),
	],
	huds: [],
	merge: |_, b| b,
}

St : Game.State(W, U64, U64, Note)

empty_w : {} -> Game.Kept(W, U64)
empty_w = |_| { user: { seeds: Store.with_capacity(16), total: 0 }, events: Events.with_capacity(8) }

copy_w : W, W -> W
copy_w = |into, from| { ..from, seeds: into.seeds.copy_from(from.seeds) }

usual : U64 -> U64
usual = |tick| tick * tick % 3

# Run up to step `end` with this input, keep each step, and collect the cues that go out.
Run : { game : St, ring : Rewind(W, U64), news : List(News) }

News : [Born(U64, U64), Died(U64, F32), Stopped(U32)]

begun : U64 -> Run
begun = |room| { game: Game.start(spec, empty_w({}).user), ring: Rewind.new(room, empty_w), news: [] }

run_to : Run, U64, (U64 -> U64) -> Run
run_to = |r, end, input| {
	var $game = r.game
	var $ring = r.ring
	var $tick = Game.tick($game)
	while $tick < end {
		$tick = $tick + 1
		(g, _) = Game.one(spec, $game, input($tick), {})
		$game = g
		$ring = $ring.keep($game, copy_w)
	}
	{ ..r, game: $game, ring: $ring }
}

# The end of a frame.
frame : Run -> Run
frame = |r| {
	news = r.game.cues.fold(r.news, |l, n| match n {
		Start({ id: _, tick, what: Born(k) }) => l.append(Born(tick, k))
		Start({ id: _, tick, what: Died(x) }) => l.append(Died(tick, x))
		Stop(id) => l.append(Stopped(id))
	})
	{ game: Game.sent(r.game), ring: r.ring, news }
}

back_to : Run, U64 -> Run
back_to = |r, tick| { ..r, game: r.ring.back(r.game, tick, copy_w) ?? crash "the step is gone" }

# All of the state: the entities with ids and start poses, the tables of the ids, and the rest.
Facts : { tick : U64, total : U64, waiting : U64, seeds : List((U64, F32, U64, F32)), next : U64 }

facts : St -> Facts
facts = |g| {
	tick: Game.tick(g),
	total: g.user.total,
	waiting: g.events.len(),
	seeds: g.user.seeds.fold_drawn(0, [], |l, id, s, p| l.append((id.key(), s.x, s.dies, p.x))),
	next: g.user.seeds.spawn({ x: 0, dies: 1 }).1.key(),
}

# Each frame goes back 8 steps and runs them again with the same input. The state and the cues
# are those of a run that never went back.
expect {
	var $plain = begun(1)
	var $again = begun(9)
	var $equal = True
	var $tick = 1.U64
	while $tick <= 40 {
		$plain = frame(run_to($plain, $tick, usual))
		$again = run_to($again, $tick, usual)
		if $tick > 8 {
			$again = run_to(back_to($again, $tick - 8), $tick, usual)
		}
		$again = frame($again)
		$equal = $equal and facts($plain.game) == facts($again.game)
		$tick = $tick + 1
	}
	$equal and $plain.news == $again.news and $plain.news.len() > 40
}

# A run again with other input is the run that always had that input. What it takes back stops,
# and what it adds starts.
expect {
	late = |tick| if (tick == 17) 2 else if (tick == 18) 0 else usual(tick)
	wrong = frame(run_to(begun(9), 20, usual))
	fixed = frame(run_to(back_to(wrong, 14), 20, late))
	right = run_to(begun(1), 20, late)
	usual(17) == 1 and usual(18) == 0 and facts(fixed.game) == facts(right.game) and facts(fixed.game) != facts(wrong.game)
}

# A step without its births in the second run: their cue stops.
expect {
	wrong = frame(run_to(begun(9), 10, usual))
	fixed = frame(run_to(back_to(wrong, 9), 10, |_| 0))
	fixed.news.drop_first(wrong.news.len()).map(|n| match n {
		Stopped(_) => 1
		_ => 0
	}) == [1]
}

# What is gone: a step that is too old, step 0, a step of the future, and a step of a run that
# was taken back.
expect {
	r = run_to(begun(4), 10, usual)
	gone = |run, tick| run.ring.back(run.game, tick, copy_w).is_err()
	gone(r, 6) and !gone(r, 7) and !gone(r, 10) and gone(r, 11) and gone(back_to(r, 8), 9) and gone(begun(4), 0) and gone(run_to(begun(0), 3, usual), 2) and !gone(run_to(begun(0), 3, usual), 3)
}

# A step that was kept before a load is gone, and steps after the load are kept.
expect {
	r = run_to(begun(9), 6, usual)
	loaded = Game.load(r.game, Game.kept(r.game), 6)
	after = run_to({ ..r, game: loaded }, 8, usual)
	r.ring.back(loaded, 4, copy_w).is_err() and after.ring.back(after.game, 7, copy_w).is_ok()
}
