## What the simulation tells the outside: sounds, sparks, notes of the HUD, rumble. Each cue goes
## out once, also when a rollback runs its step again.
##
## A cue type is a nominal tag union with the method `index : c -> U64`, a number below 256 for
## each tag. The engine puts the cues (`Game.World.cue`, `Out.cue`). Each consumer folds the same
## news of a frame, and `Game.sent` ends the frame:
##
##     state.cues.fold(rumble, |r, news| match news {
##         Start({ id: _, tick: _, what: Boom(b) }) => r.pulse(b.size)
##         _ => r
##     })
##
## A sent cue stays in the list for `window` steps, so `room` covers the cues of a frame and of
## the `window` steps before it. A cue that finds no room is dropped and counted.
Cues(c) :: {
	items : List(Cues.Item(c)),
	tick : U64,
	next : U32,
	window : U64,
	room : U64,
	doubts : U64,
	seek : U64,
	lost : U32,
}.{
	## A cue that goes out: its number, the step that made it, and what it is.
	Cue(c) : { id : U32, tick : U64, what : c }

	## `Stop`: the cue with this id went out in an earlier frame, and a rollback or a load took it
	## back. A consumer of short effects may ignore `Stop`.
	News(c) : [Start(Cues.Cue(c)), Stop(U32)]

	Item(c) : { id : U32, tick : U64, key : U64, state : [New, Sent, Doubt, Stopped], what : c }

	## `room`: the most cues in the list. `window`: the most steps that a rollback goes back, 0
	## for a game without one.
	new : { room : U64, window : U64 } -> Cues(c)
	new = |{ room, window }| { items: List.with_capacity(room), tick: 0, next: 1, window, room, doubts: 0, seek: 0, lost: 0 }

	## The news of the frame, in the order in which the steps made them. Many consumers can fold.
	## The body is a `while` loop, because a `for` loop over `q.items` keeps the list in use after
	## the loop with nightly-2026-12-16, and then `sent` copies it (tests/copies, case `calm`).
	fold : Cues(c), a, (a, Cues.News(c) -> a) -> a
	fold = |q, init, f| {
		n = q.items.len()
		var $acc = init
		var $i = 0.U64
		while $i < n {
			match q.items.get($i) {
				Ok({ id, tick, key: _, state: New, what }) => {
					$acc = f($acc, Start({ id, tick, what }))
				}
				Ok({ id, tick, key: _, state: Doubt, what: _ }) => if tick <= q.tick {
					$acc = f($acc, Stop(id))
				}
				Ok({ id, tick: _, key: _, state: Stopped, what: _ }) => {
					$acc = f($acc, Stop(id))
				}
				_ => {}
			}
			$i = $i + 1
		}
		$acc
	}

	## How many cues found no room since the start.
	dropped : Cues(c) -> U32
	dropped = |q| q.lost

	## Engine: the step that now runs.
	begin : Cues(c), U64 -> Cues(c)
	begin = |q, tick| {
		{ items, tick: _, next, window, room, doubts, seek, lost } = q
		{ items, tick, next, window, room, doubts, seek, lost }
	}

	## Engine: a cue of this step. `from`: the entity that it belongs to (`Store.Id.key`), 0 for
	## nothing.
	put : Cues(c), U64, c -> Cues(c) where [c.index : c -> U64]
	put = |q, from, what| {
		{ items, tick, next, window, room, doubts, seek, lost } = q
		key = from.times_wrap(256).plus_wrap(what.index())
		if doubts > 0 {
			match find_doubt(items, key, tick, seek) {
				Ok(i) => return { items: items.update(i, |c| { ..c, tick, state: Sent }) ?? [], tick, next, window, room, doubts: doubts - 1, seek: i + 1, lost }
				Err(_) => {}
			}
		}
		if items.len() < room {
			{ items: items.append({ id: next, tick, key, state: New, what }), tick, next: next.plus_wrap(1), window, room, doubts, seek, lost }
		} else {
			{ items, tick, next, window, room, doubts, seek, lost: lost.plus_wrap(1) }
		}
	}

	## Engine: all consumers have folded the news of the frame.
	sent : Cues(c) -> Cues(c)
	sent = |q| {
		{ items, tick, next, window, room, doubts: _, seek: _, lost } = q
		if window == 0 {
			{ items: items.clear(), tick, next, window, room, doubts: 0, seek: 0, lost }
		} else {
			n = items.len()
			var $items = items
			var $kept = 0.U64
			var $doubts = 0.U64
			var $i = 0.U64
			while $i < n {
				match $items.get($i) {
					Ok(c) => {
						stopped = c.state == Stopped or (c.state == Doubt and c.tick <= tick)
						if c.tick + window > tick and !stopped {
							$items = $items.set($kept, { ..c, state: if (c.state == New) Sent else c.state }) ?? []
							$doubts = $doubts + (if (c.state == Doubt) 1 else 0)
							$kept = $kept + 1
						}
					}
					Err(_) => {}
				}
				$i = $i + 1
			}
			{ items: truncate($items, $kept), tick, next, window, room, doubts: $doubts, seek: 0, lost }
		}
	}

	## Engine: a save was loaded, and `tick` is the step of its world. Nothing that the old world
	## asked for happens: a cue that did not go out is forgotten, and each cue that went out gets a
	## `Stop` in the next frame.
	load : Cues(c), U64 -> Cues(c)
	load = |q, tick| {
		{ items, tick: _, next, window, room, doubts: _, seek: _, lost } = q
		n = items.len()
		var $items = items
		var $kept = 0.U64
		var $i = 0.U64
		while $i < n {
			match $items.get($i) {
				Ok(c) => if c.state != New {
					$items = $items.set($kept, { ..c, tick, state: Stopped }) ?? []
					$kept = $kept + 1
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		{ items: truncate($items, $kept), tick, next, window, room, doubts: 0, seek: 0, lost }
	}

	## Engine: the steps after `tick` did not happen. What went out for them is in doubt until the
	## new run asks for it again. What did not go out yet is forgotten.
	rewind : Cues(c), U64 -> Cues(c)
	rewind = |q, tick| {
		{ items, tick: _, next, window, room, doubts: _, seek: _, lost } = q
		n = items.len()
		var $items = items
		var $kept = 0.U64
		var $doubts = 0.U64
		var $i = 0.U64
		while $i < n {
			match $items.get($i) {
				Ok(c) => {
					undone = c.tick > tick and c.state != Stopped
					if !undone or c.state != New {
						$items = $items.set($kept, { ..c, state: if (undone) Doubt else c.state }) ?? []
						$doubts = $doubts + (if (undone) 1 else 0)
						$kept = $kept + 1
					}
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		{ items: truncate($items, $kept), tick, next, window, room, doubts: $doubts, seek: 0, lost }
	}
}

# How many steps a cue may move in the new run of a rollback and stay the same cue.
slack : U64
slack = 3

# The first `n` items. `clear` keeps the memory, and `drop_last` of all items frees it.
truncate : List(a), U64 -> List(a)
truncate = |l, n| {
	have = l.len()
	if (n == 0) l.clear() else if (n < have) l.drop_last(have - n) else l
}

# The cue in doubt with this key, at most `slack` steps away. A run that repeats asks in the same
# order, so the search starts at `seek`, after the last match, and goes around.
find_doubt : List(Cues.Item(c)), U64, U64, U64 -> Try(U64, [NotFound])
find_doubt = |items, key, tick, seek| {
	n = items.len()
	var $i = seek
	var $left = n
	while $left > 0 {
		$i = if ($i >= n) 0 else $i
		match items.get($i) {
			Ok(c) => if c.key == key and c.state == Doubt and c.tick <= tick + slack and tick <= c.tick + slack {
				return Ok($i)
			}
			Err(_) => {}
		}
		$i = $i + 1
		$left = $left - 1
	}
	Err(NotFound)
}

# ------------------------------------------------------------ tests

Note := [A(U64), B].{
	index : Note -> U64
	index = |n| match n {
		A(_) => 0
		B => 1
	}
}

Told : [Began(U32, U64), Ended(U32)]

told : Cues(Note) -> List(Told)
told = |q| q.fold([], |l, news| match news {
	Start({ id, tick, what: _ }) => l.append(Began(id, tick))
	Stop(id) => l.append(Ended(id))
})

fresh : {} -> Cues(Note)
fresh = |_| Cues.new({ room: 8, window: 4 })

# Step `tick` with the cues of entity 5 in `whats`.
at_step : Cues(Note), U64, List(Note) -> Cues(Note)
at_step = |q, tick, whats| whats.fold(q.begin(tick), |acc, w| acc.put(5, w))

# Each cue goes out once, and several consumers can fold it.
expect {
	q = at_step(at_step(fresh({}), 1, [A(1)]), 2, [B, B])
	told(q) == [Began(1, 1), Began(2, 2), Began(3, 2)] and told(q) == told(q) and told(q.sent()) == []
}

# A rollback that repeats its steps gives no news, also with equal cues in one step.
expect {
	run = |q| at_step(at_step(at_step(q, 2, [A(1), A(1)]), 3, []), 4, [B])
	q = run(at_step(fresh({}), 1, [B])).sent()
	again = run(q.rewind(1))
	told(again) == [] and told(again.sent().begin(5)) == []
}

# The window of 4 covers a rollback of 4 steps right after the frame of the last of them.
expect {
	each_step = |q| [1, 2, 3, 4].fold(q, |acc, tick| at_step(acc, tick, [A(tick)]).sent())
	again = [1, 2, 3, 4].fold(each_step(fresh({})).rewind(0), |acc, tick| at_step(acc, tick, [A(tick)]))
	told(again) == []
}

# Two equal cues in the first run and three in the second: one starts. One in the second: one stops.
expect {
	q = at_step(fresh({}), 1, [A(1), A(1)]).sent()
	told(at_step(q.rewind(0), 1, [A(1), A(1), A(1)])) == [Began(3, 1)] and told(at_step(q.rewind(0), 1, [A(1)])) == [Ended(2)]
}

# A cue that moves by 3 steps stays the same cue. One that moves by 4 ends and starts again.
expect {
	moved = |from, to| told(at_step(at_step(fresh({}), from, [A(1)]).sent().rewind(0), to, [A(1)]).begin(5))
	moved(4, 1) == [] and moved(1, 4) == [] and moved(5, 1) == [Ended(1), Began(2, 1)] and moved(1, 5) == [Ended(1), Began(2, 5)]
}

# Another entity or another tag is another cue.
expect {
	q = at_step(fresh({}), 1, [A(1)]).sent().rewind(0).begin(1)
	told(q.put(6, A(1))) == [Ended(1), Began(2, 1)] and told(q.put(5, B)) == [Ended(1), Began(2, 1)] and told(q.put(5, A(9))) == []
}

# A cue in doubt stops only when the new run has passed its step, and only once.
expect {
	q = at_step(fresh({}), 3, [A(1)]).sent().rewind(0)
	early = q.begin(2).sent()
	late = early.begin(3)
	told(q.begin(2)) == [] and told(late) == [Ended(1)] and told(late.sent()) == [] and told(late.sent().begin(4)) == []
}

# What did not go out is forgotten by a rollback. What went out before the step stays.
expect {
	q = at_step(at_step(fresh({}), 1, [B]), 2, [A(1)]).rewind(1)
	told(q.begin(2)) == [Began(1, 1)]
}

# A cue that finds no room is counted. A cue older than the window makes room.
expect {
	small = |window| Cues.new({ room: 2, window })
	full = at_step(small(2), 1, [B, B, B])
	later = at_step(full.sent(), 2, [B])
	free = at_step(at_step(full.sent(), 2, []).sent().begin(3).sent(), 4, [B])
	at_once = at_step(at_step(small(0), 1, [B, B]).sent(), 2, [B, B])
	full.dropped() == 1 and told(full).len() == 2 and later.dropped() == 2 and told(free) == [Began(3, 4)] and at_once.dropped() == 0
}

# After a load, each cue that went out stops in the next frame, also one of a step after the
# loaded tick, and a cue that did not go out is forgotten. New cues of the same source go out.
expect {
	q = fresh({}).begin(8).put(1, A(0)).sent().begin(9).put(2, B)
	for_older = q.load(3)
	for_later = q.load(100)
	later = for_older.sent().begin(4).put(1, A(0))
	told(for_older) == [Ended(1)] and told(for_later) == [Ended(1)] and told(later) == [Began(3, 4)]
}

# A rollback between the load and the frame keeps the stop.
expect told(fresh({}).begin(8).put(1, A(0)).sent().load(20).rewind(5)) == [Ended(1)]
