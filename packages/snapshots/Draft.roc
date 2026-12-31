import core.Hash
import core.Store
import Row
import Sheet

## What one seat may see, while `shows` collects it. Only what is in a row here goes to that seat:
##
##     shows = |w, seat, d|
##         d.store(w.crates, |_, c| sees(w, seat, c), |row, c| row.pose3(c.at, 256).num(c.kind))
##             .value(|row| row.num(points(w, seat)))
##
## A thing gets a number for this seat when it comes into view, and a new one when it comes again. The
## numbers of things that come together are in an order that nobody can guess. So a number says nothing
## about the place of the thing in the store, and nothing about what it was before.
Draft :: { step : U64, salt : U64, next : U32, before : List(Draft.Names), names : List(Draft.Names), tables : List(Sheet.Table) }.{

	## The things of one table in the order of the store, and their numbers.
	Names : { keys : List(U64), numbers : List(U32) }

	## `salt`: a number that the players do not know (`Room.secret`).
	new : { salt : U64 } -> Draft
	new = |{ salt }| { step: 0, salt, next: 1, before: [], names: [], tables: [] }

	## The draft of the next state, which knows the numbers of the last one.
	begin : Draft, U64 -> Draft
	begin = |d, step| { ..d, step, before: d.names, names: [], tables: [] }

	## The things of a store that the seat sees. Each row must have the same count of numbers, at most 32.
	store : Draft, Store(e), (Store.Id, e -> Bool), (Row, e -> Row) -> Draft
	store = |d, entities, sees, write| {
		found = entities.fold(
			{ keys: [], row: Row.empty, width: 0 },
			|acc, id, e|
				if sees(id, e) {
					row = write(acc.row, e)
					size = row.done().len()
					width = size - acc.row.done().len()
					if width > Sheet.max_width or (!acc.keys.is_empty() and width != acc.width) {
						crash "Draft.store: the rows of a table must have the same count of numbers, at most 32"
					}
					{ keys: acc.keys.append(id.key()), row, width }
				} else {
					acc
				},
		)
		add(d, found.keys, found.row.done(), found.width)
	}

	## One row that is always there, such as the own figure or the time that is left.
	value : Draft, (Row -> Row) -> Draft
	value = |d, write| {
		cells = write(Row.empty).done()
		if cells.len() > Sheet.max_width {
			crash "Draft.value: at most 32 numbers"
		}
		{ ..d, names: d.names.append({ keys: [], numbers: [] }), tables: d.tables.append({ width: cells.len(), numbers: [0], cells }) }
	}

	sheet : Draft -> Sheet
	sheet = |d| Sheet.of(d.step, d.tables)
}

add : Draft, List(U64), List(I32), U64 -> Draft
add = |d, keys, cells, width| {
	before = d.before.get(d.tables.len()) ?? { keys: [], numbers: [] }
	known = keys.fold(
		{ hint: 0.U64, numbers: List.with_capacity(keys.len()) },
		|acc, key| {
			at = find(before.keys, key, acc.hint)
			{ hint: at + 1, numbers: acc.numbers.append(before.numbers.get(at) ?? 0) }
		},
	)
	# The order of the new ones follows from the salt.
	(salt, step) = (d.salt, d.step)
	new = known.numbers.map_with_index(|n, i| { n, i }).keep_if(|{ n, .. }| n == 0).map(|{ i, .. }| { i, by: Hash.start.u64(salt).u64(step).u64(keys.get(i) ?? 0).u64(salt).done() })
	mixed = if (new.len() > 1) new.sort_by(|n| n.by) else new
	named = mixed.fold({ next: d.next, numbers: known.numbers }, |acc, { i, .. }| { next: acc.next + 1, numbers: acc.numbers.set(i, acc.next) ?? [] })
	numbers = named.numbers
	order = numbers.map_with_index(|n, i| { n, i }).sort_by(|{ n, .. }| n)
	table = {
		width,
		numbers: order.map(|{ n, .. }| n),
		cells: order.fold(List.with_capacity(cells.len()), |out, { i, .. }| out.append_sublist(cells, { start: i * width, len: width })),
	}
	{ ..d, next: named.next, names: d.names.append({ keys, numbers }), tables: d.tables.append(table) }
}

# The place of a key, or the end of the list. The things of a store keep their order, so it is mostly at
# `hint`.
find : List(U64), U64, U64 -> U64
find = |keys, key, hint| {
	n = keys.len()
	var $i = 0.U64
	var $at = n
	while $i < n and $at == n {
		k = (hint + $i) % n
		if keys.get(k) == Ok(key) {
			$at = k
		}
		$i = $i + 1
	}
	$at
}

# ------------------------------------------------------------ tests

Dot := { x : F32, on : Bool }.{
	pose : Dot -> Store.Pose
	pose = |d| { x: d.x, y: 0, angle: 0 }

	alive : Dot -> Bool
	alive = |d| d.on
}

dots : Store(Dot)
dots = List.repeat({}, 20).fold_with_index(Store.with_capacity(20), |s, _, i| s.spawn({ x: i.to_f32(), on: True }).0)

drawn : Draft, U64, Store(Dot), (F32 -> Bool) -> Draft
drawn = |d, step, s, sees| d.begin(step).store(s, |_, e| sees(e.x), |row, e| row.real(e.x, 1)).value(|row| row.num(7))

# The number that the seat has for the dot at `x`.
number_of : Draft, I32 -> U32
number_of = |d, x| {
	t = d.sheet().table(0)
	t.numbers.map_with_index(|n, i| { n, i }).find_first(|{ i, .. }| t.cells.get(i) == Ok(x)).map_ok(|{ n, .. }| n) ?? 0
}

all_x : Draft -> List(I32)
all_x = |d| d.sheet().table(0).cells

# All rows are there, sorted by numbers that do not have the order of the store, and that change with the
# salt.
expect {
	a = drawn(Draft.new({ salt: 1 }), 3, dots, |_| True)
	b = drawn(Draft.new({ salt: 2 }), 3, dots, |_| True)
	in_order = List.repeat({}, 20).map_with_index(|_, i| i.to_i32_wrap())
	a.sheet().table(0).numbers == in_order.map(|n| n.to_u32_wrap() + 1) and all_x(a) != in_order and all_x(a).sort() == in_order and all_x(a) != all_x(b)
		and a.sheet().table(1) == { width: 1, numbers: [0], cells: [7] } and a.sheet().at_step() == 3
}

# What nobody may see is in no row. A thing keeps its number, and has a new one after it was away.
expect {
	a = drawn(Draft.new({ salt: 1 }), 3, dots, |x| x < 10)
	b = drawn(a, 6, dots.drop_if(|e| e.x == 2), |x| x < 9)
	c = drawn(b, 9, dots.drop_if(|e| e.x == 2), |x| x < 10)
	all_x(a).all(|x| x < 10) and all_x(b).sort() == [0, 1, 3, 4, 5, 6, 7, 8] and number_of(a, 5) == number_of(c, 5) and number_of(a, 7) == number_of(b, 7)
		and number_of(a, 9) <= 10 and number_of(c, 9) == 11
}
