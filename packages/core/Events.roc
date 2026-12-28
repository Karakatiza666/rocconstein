## The events of a game that no handler has read yet: a queue of one closed type. A step emits
## events (`Game.World.emit`, `Out.emit`), and the phase `Game.on` hands them to the handler of
## the game in the order of emission. No event is ever dropped.
Events(ev) :: { list : List(ev) }.{

	## `n`: the events that fit before the queue allocates.
	with_capacity : U64 -> Events(ev)
	with_capacity = |n| { list: List.with_capacity(n) }

	## The events that wait.
	len : Events(ev) -> U64
	len = |q| q.list.len()

	## Engine.
	emit : Events(ev), ev -> Events(ev)
	emit = |{ list }, ev| { list: list.append(ev) }

	## Engine: event `i` of those that wait.
	at : Events(ev), U64 -> Try(ev, [End])
	at = |q, i| q.list.get(i).map_err(|_| End)

	## Engine: without the first `n` events.
	drop_first : Events(ev), U64 -> Events(ev)
	drop_first = |{ list }, n| {
		have = list.len()
		if n >= have {
			return { list: list.clear() }
		}
		# `List.drop_first` gives a slice, and an append to a slice allocates.
		var $l = list
		var $i = n
		while $i < have {
			match $l.get($i) {
				Ok(ev) => {
					$l = $l.set($i - n, ev) ?? []
				}
				Err(_) => {}
			}
			$i = $i + 1
		}
		{ list: $l.drop_last(n) }
	}

	## Engine: the events of `src` in the list of `q`.
	copy_from : Events(ev), Events(ev) -> Events(ev)
	copy_from = |{ list }, src| { list: src.list.fold(list.clear(), |l, ev| l.append(ev)) }
}

# ------------------------------------------------------------ tests

queue : List(U64) -> Events(U64)
queue = |l| l.fold(Events.with_capacity(4), |q, ev| q.emit(ev))

all : Events(ev) -> List(ev)
all = |q| q.list

expect queue([1, 2, 3]).len() == 3 and queue([1, 2]).at(1) == Ok(2) and queue([1, 2]).at(2) == Err(End)

expect [0, 1, 2, 3, 9].map(|n| all(queue([1, 2, 3]).drop_first(n))) == [[1, 2, 3], [2, 3], [3], [], []]

expect all(queue([1, 2, 3]).copy_from(queue([7]))) == [7] and all(queue([]).copy_from(queue([1, 2]))) == [1, 2]
