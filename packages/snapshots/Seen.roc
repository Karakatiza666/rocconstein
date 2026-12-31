import core.Store
import Cells
import Sheet

## What this player sees at one moment, between two states of the owner. `apply` puts it into the world:
##
##     apply = |w, seen| { ..w, crates: seen.store3(0, w.crates, |c| c.number, crate_of) }
##
## A table has the place of its `store` or `value` in `shows`: 0 for the first one.
Seen :: { now : Sheet, next : Sheet, alpha : F32 }.{

	## `alpha`: 0 at the state `now`, 1 at `next`.
	between : { now : Sheet, next : Sheet, alpha : F32 } -> Seen
	between = |{ now, next, alpha }| { now, next, alpha }

	at : Sheet -> Seen
	at = |now| { now, next: now, alpha: 0 }

	## The entities of a table in a store: `make` gets the number of a thing that is new here, or the
	## entity from before, and its numbers. An entity whose thing the player sees no more leaves the store.
	store : Seen, U64, Store(e), (e -> U32), ([New(U32), Old(e)], Cells -> e) -> Store(e) where [e.pose : e -> Store.Pose]
	store = |seen, i, entities, number_of, make| placed(seen, i, entities, number_of, make, |s, e| s.spawn(e).0)

	## `store` for entities in 3D.
	store3 : Seen, U64, Store(e), (e -> U32), ([New(U32), Old(e)], Cells -> e) -> Store(e) where [e.pose3 : e -> Store.Pose3]
	store3 = |seen, i, entities, number_of, make| placed(seen, i, entities, number_of, make, |s, e| s.spawn3(e).0)

	## The row of a `value`, or `NotSeen` before the first state.
	value : Seen, U64 -> Try(Cells, [NotSeen])
	value = |seen, i| cells_of(seen, seen.now.table(i), seen.next.table(i), 0)
}

placed : Seen, U64, Store(e), (e -> U32), ([New(U32), Old(e)], Cells -> e), (Store(e), e -> Store(e)) -> Store(e)
placed = |seen, i, entities, number_of, make, spawn| {
	now = seen.now.table(i)
	next = seen.next.table(i)
	left = entities.drop_if(|e| Sheet.row(now, number_of(e)).is_err())
	moved = left.each(
		{},
		|e, _|
			match cells_of(seen, now, next, number_of(e)) {
				Ok(cells) => make(Old(e), cells)
				Err(NotSeen) => e
			},
	)
	if moved.len() >= now.numbers.len() {
		moved
	} else {
		here = moved.fold([], |l, _, e| l.append(number_of(e))).sort()
		new = now.numbers.keep_if(|n| !here.contains(n))
		new.fold(
			moved,
			|s, n|
				match cells_of(seen, now, next, n) {
					Ok(cells) => spawn(s, make(New(n), cells))
					Err(NotSeen) => s
				},
		)
	}
}

# A thing that the next state does not have stays where it is until then.
cells_of : Seen, Sheet.Table, Sheet.Table, U32 -> Try(Cells, [NotSeen])
cells_of = |seen, now, next, number|
	match Sheet.row(now, number) {
		Ok(cells) => Ok(Cells.between({ now: cells, next: Sheet.row(next, number) ?? cells, alpha: seen.alpha }))
		Err(NotFound) => Err(NotSeen)
	}

# ------------------------------------------------------------ tests

Dot := { number : U32, x : F32, born : Bool }.{
	pose : Dot -> Store.Pose
	pose = |d| { x: d.x, y: 0, angle: 0 }
}

make_dot : [New(U32), Old(Dot)], Cells -> Dot
make_dot = |was, cells| {
	(x, _) = cells.real(10)
	match was {
		New(number) => { number, x, born: True }
		Old(d) => { ..d, x, born: False }
	}
}

sheet_of : List((U32, I32)) -> Sheet
sheet_of = |rows| Sheet.of(1, [{ width: 1, numbers: rows.map(|(n, _)| n), cells: rows.map(|(_, x)| x) }])

# A thing moves between two states, one that is gone leaves, and one that comes waits for its state.
expect {
	put = |s, seen| seen.store(0, s, |d| d.number, make_dot)
	list = |s| s.fold([], |l, _, d| l.append({ n: d.number, x: d.x, born: d.born }))
	a = sheet_of([(1, 10), (2, 20)])
	b = sheet_of([(2, 40), (3, 30)])
	first = put(Store.with_capacity(4), Seen.at(a))
	half = put(first, Seen.between({ now: a, next: b, alpha: 0.5 }))
	last = put(half, Seen.at(b))
	list(first) == [{ n: 1, x: 1, born: True }, { n: 2, x: 2, born: True }] and list(half) == [{ n: 1, x: 1, born: False }, { n: 2, x: 3, born: False }]
		and list(last) == [{ n: 2, x: 4, born: False }, { n: 3, x: 3, born: True }]
}

expect Seen.at(Sheet.none).value(0).is_err() and Seen.at(sheet_of([(0, 5)])).value(0).map_ok(|c| c.int().0) == Ok(5)
