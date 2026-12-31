import net.Reader

## What one seat sees at the start of one step: tables of rows of whole numbers. A table comes from one
## `store` or `value` of `shows`, in their order. Each row has a number that only this seat knows.
##
## The bytes of a sheet hold what changed since a sheet that the seat has (`since`). `n` is the number of
## `Reader.number`.
##
## | Part | Bytes |
## | --- | --- |
## | for each table | n numbers in a row (at most 32), n rows that are gone, for each: n number |
## | | n rows that are new or changed, for each: n number, n bits of the numbers that follow, for each: n the difference, zigzag |
##
## The number of a row is the difference from the row before it. The difference of a new row is that from 0.
Sheet :: { step : U64, tables : List(Sheet.Table) }.{
	is_eq : _

	## `numbers` goes up. `cells`: `width` for each row.
	Table : { width : U64, numbers : List(U32), cells : List(I32) }

	none : Sheet
	none = { step: 0, tables: [] }

	of : U64, List(Sheet.Table) -> Sheet
	of = |step, tables| { step, tables }

	at_step : Sheet -> U64
	at_step = |s| s.step

	table_count : Sheet -> U64
	table_count = |s| s.tables.len()

	table : Sheet, U64 -> Sheet.Table
	table = |s, i| s.tables.get(i) ?? no_table

	## The cells of the row with this number.
	row : Sheet.Table, U32 -> Try(List(I32), [NotFound])
	row = |t, number| {
		var $low = 0.U64
		var $high = t.numbers.len()
		while $low < $high {
			middle = ($low + $high) // 2
			if (t.numbers.get(middle) ?? 0) < number {
				$low = middle + 1
			} else {
				$high = middle
			}
		}
		if (t.numbers.get($low) == Ok(number)) Ok(cells_at(t, $low)) else Err(NotFound)
	}

	## The bytes that make `new` from `since`, and the sheet that the seat has then. That one is not `new`
	## when the rows need more than `most` bytes: some rows then keep their old numbers, or wait. The turn
	## `turn` of the caller decides which, so each row gets its bytes in the end. Row 0 of a table with
	## number 0, which `value` makes, never waits.
	write : { since : Sheet, new : Sheet, most : U64, turn : U64 } -> { bytes : List(U8), has : Sheet }
	write = |{ since, new, most, turn }| {
		all = new.tables.map_with_index(|t, i| changes_of(since.table(i), t))
		size = all.fold(0, |sum, c| sum + c.rows.fold(0, |s, r| s + r.bytes.len()))
		sent = if (size <= most) all else within(all, most, turn)
		tables = sent.map_with_index(|c, i| after(since.table(i), c))
		{ bytes: sent.fold([], put_changes), has: { step: new.step, tables } }
	}

	## Read `count` tables. `Bad` for bytes that no `write` makes from `since`.
	read : { since : Sheet, step : U64, count : U64 }, Reader -> Try(Sheet, [Bad])
	read = |{ since, step, count }, reader| {
		var $tables = []
		var $r = reader
		var $i = 0.U64
		while $i < count and !$r.bad {
			(changes, r1) = changes_from(since.table($i), $r)
			$tables = $tables.append(after(since.table($i), changes))
			$r = r1
			$i = $i + 1
		}
		if ($r.bad or $r.left() > 0) Err(Bad) else Ok({ step, tables: $tables })
	}

	max_width : U64
	max_width = 32

	max_rows : U64
	max_rows = 4096

	## A row alone, against the row before it: for the pads.
	put_row : List(U8), List(I32), List(I32) -> List(U8)
	put_row = |out, before, cells| {
		(bits, values) = differences(before, cells)
		Reader.put_number(out, bits.to_u64()).concat(values)
	}

	take_row : Reader, List(I32), U64 -> (List(I32), Reader)
	take_row = |reader, before, width| {
		(bits, r0) = reader.number()
		var $r = r0
		var $cells = List.with_capacity(width)
		var $i = 0.U64
		while $i < width {
			old = before.get($i) ?? 0
			if bits.shr_zf_wrap($i.to_u8_wrap()).bitwise_and(1) == 1 {
				(z, r1) = $r.number()
				$r = r1
				$cells = $cells.append(old.plus_wrap(unzigzag(z.to_u32_wrap())))
			} else {
				$cells = $cells.append(old)
			}
			$i = $i + 1
		}
		is_wrong = bits.shr_zf_wrap(width.to_u8_wrap()) != 0
		($cells, if (is_wrong) { ..$r, bad: True } else $r)
	}
}

no_table : Sheet.Table
no_table = { width: 0, numbers: [], cells: [] }

# A row that is new or changed. `bytes`: all but its number.
Changed : { number : U32, cells : List(I32), bytes : List(U8) }

Changes : { width : U64, gone : List(U32), rows : List(Changed) }

cells_at : Sheet.Table, U64 -> List(I32)
cells_at = |t, i| t.cells.sublist({ start: i * t.width, len: t.width })

zigzag : I32 -> U32
zigzag = |n| {
	doubled = n.to_u32_wrap().shl_wrap(1)
	if (n < 0) doubled.bitwise_xor(0xFFFF_FFFF) else doubled
}

unzigzag : U32 -> I32
unzigzag = |z| {
	half = z.shr_zf_wrap(1)
	(if (z.bitwise_and(1) == 1) half.bitwise_xor(0xFFFF_FFFF) else half).to_i32_wrap()
}

differences : List(I32), List(I32) -> (U32, List(U8))
differences = |before, cells| {
	var $bits = 0.U32
	var $out = []
	var $i = 0.U64
	while $i < cells.len() {
		now = cells.get($i) ?? 0
		old = before.get($i) ?? 0
		if now != old {
			$bits = $bits.bitwise_or((1.U32).shl_wrap($i.to_u8_wrap()))
			$out = Reader.put_number($out, zigzag(now.minus_wrap(old)).to_u64())
		}
		$i = $i + 1
	}
	($bits, $out)
}

# A table whose rows have another length than before starts again.
fitting : Sheet.Table, U64 -> Sheet.Table
fitting = |t, width| if (t.width == width) t else no_table

changes_of : Sheet.Table, Sheet.Table -> Changes
changes_of = |old0, new| {
	# With no row there is no length either.
	width = if (new.numbers.is_empty()) old0.width else new.width
	old = fitting(old0, width)
	var $gone = []
	var $rows = []
	var $i = 0.U64
	var $k = 0.U64
	while $i < old.numbers.len() or $k < new.numbers.len() {
		a = (old.numbers.get($i) ?? 0xFFFF_FFFF)
		b = (new.numbers.get($k) ?? 0xFFFF_FFFF)
		if $k == new.numbers.len() or ($i < old.numbers.len() and a < b) {
			$gone = $gone.append(a)
			$i = $i + 1
		} else {
			cells = cells_at(new, $k)
			is_old = $i < old.numbers.len() and a == b
			(bits, values) = differences(if (is_old) cells_at(old, $i) else [], cells)
			if !is_old or bits != 0 {
				$rows = $rows.append({ number: b, cells, bytes: Reader.put_number([], bits.to_u64()).concat(values) })
			}
			$i = if (is_old) $i + 1 else $i
			$k = $k + 1
		}
	}
	{ width, gone: $gone, rows: $rows }
}

# The rows that fit: from a row that changes with each turn, around to the row before it.
within : List(Changes), U64, U64 -> List(Changes)
within = |all, most, turn| {
	count = all.fold(0, |sum, c| sum + c.rows.len())
	first = if (count == 0) 0 else turn * 7 % count
	sizes = all.fold([], |l, c| c.rows.fold(l, |l1, r| l1.append(if (r.number == 0) 0 else r.bytes.len() + 2)))
	var $goes = List.repeat(False, count)
	var $left = most
	var $k = 0.U64
	while $k < count {
		i = (first + $k) % count
		size = sizes.get(i) ?? 0
		if size <= $left {
			$left = $left - size
			$goes = $goes.set(i, True) ?? []
		} else if size > 0 {
			$left = 0
		}
		$k = $k + 1
	}
	goes = $goes
	picked = all.fold(
		{ at: 0.U64, out: [] },
		|acc, c| {
			at = acc.at
			rows = c.rows.map_with_index(|r, i| { r, i }).keep_if(|{ i, .. }| goes.get(at + i) ?? False).map(|{ r, .. }| r)
			{ at: at + c.rows.len(), out: acc.out.append({ ..c, rows }) }
		},
	)
	picked.out
}

# The table with its changes. Both lists of numbers go up.
after : Sheet.Table, Changes -> Sheet.Table
after = |old0, c| {
	old = fitting(old0, c.width)
	if c.gone.is_empty() and c.rows.is_empty() {
		return old
	}
	var $numbers = List.with_capacity(old.numbers.len() + c.rows.len())
	var $cells = List.with_capacity(old.cells.len() + c.rows.len() * c.width)
	var $g = 0.U64
	var $k = 0.U64
	var $i = 0.U64
	while $i < old.numbers.len() or $k < c.rows.len() {
		row = c.rows.get($k) ?? { number: 0xFFFF_FFFF, cells: [], bytes: [] }
		number = old.numbers.get($i) ?? 0xFFFF_FFFF
		if $k < c.rows.len() and ($i == old.numbers.len() or row.number <= number) {
			$numbers = $numbers.append(row.number)
			$cells = $cells.concat(row.cells)
			$i = if ($i < old.numbers.len() and row.number == number) $i + 1 else $i
			$k = $k + 1
		} else {
			if c.gone.get($g) == Ok(number) {
				$g = $g + 1
			} else {
				$numbers = $numbers.append(number)
				$cells = $cells.append_sublist(old.cells, { start: $i * old.width, len: old.width })
			}
			$i = $i + 1
		}
	}
	{ width: c.width, numbers: $numbers, cells: $cells }
}

put_changes : List(U8), Changes -> List(U8)
put_changes = |out, c| {
	head = Reader.put_number(Reader.put_number(out, c.width), c.gone.len())
	gone = c.gone.fold({ out: head, last: 0.U32 }, |acc, n| { out: Reader.put_number(acc.out, (n - acc.last).to_u64()), last: n })
	rows = c.rows.fold(
		{ out: Reader.put_number(gone.out, c.rows.len()), last: 0.U32 },
		|acc, r| { out: Reader.put_number(acc.out, (r.number - acc.last).to_u64()).concat(r.bytes), last: r.number },
	)
	rows.out
}

changes_from : Sheet.Table, Reader -> (Changes, Reader)
changes_from = |old0, reader| {
	(width, r1) = reader.number()
	(gone_count, r2) = r1.number()
	old = fitting(old0, width)
	var $r = if (width > Sheet.max_width or gone_count > old.numbers.len()) { ..r2, bad: True } else r2
	var $gone = []
	var $last = 0.U64
	var $i = 0.U64
	while $i < gone_count and !$r.bad {
		(gap, r3) = $r.number()
		number = $last + gap
		# Each number is above the one before it, and in the table.
		is_right = ($i == 0 or gap > 0) and Sheet.row(old, number.to_u32_wrap()).is_ok()
		$r = if (is_right) r3 else { ..r3, bad: True }
		$last = number
		$gone = $gone.append(number.to_u32_wrap())
		$i = $i + 1
	}
	(count, r4) = $r.number()
	$r = if (count > Sheet.max_rows) { ..r4, bad: True } else r4
	var $rows = []
	$last = 0
	$i = 0
	while $i < count and !$r.bad {
		(gap, r5) = $r.number()
		number = $last + gap
		(cells, r6) = Sheet.take_row(r5, Sheet.row(old, number.to_u32_wrap()) ?? [], width)
		is_right = ($i == 0 or gap > 0) and number < 0xFFFF_FFFF and !$gone.contains(number.to_u32_wrap())
		$r = if (is_right) r6 else { ..r6, bad: True }
		$last = number
		$rows = $rows.append({ number: number.to_u32_wrap(), cells, bytes: [] })
		$i = $i + 1
	}
	fits = old.numbers.len() + $rows.len() <= 2 * Sheet.max_rows
	({ width, gone: $gone, rows: $rows }, if (fits) $r else { ..$r, bad: True })
}

# ------------------------------------------------------------ tests

table_of : U64, List((U32, List(I32))) -> Sheet.Table
table_of = |width, rows| { width, numbers: rows.map(|(n, _)| n), cells: rows.fold([], |l, (_, c)| l.concat(c)) }

first_sheet : Sheet
first_sheet = Sheet.of(3, [table_of(2, [(1, [5, -7]), (4, [300, 0]), (9, [0, 0])]), table_of(1, [(0, [8])])])

second_sheet : Sheet
second_sheet = Sheet.of(6, [table_of(2, [(1, [5, -7]), (9, [1, 0]), (10, [0, 0])]), table_of(1, [(0, [9])])])

all_of : Sheet, Sheet -> { bytes : List(U8), has : Sheet }
all_of = |since, new| Sheet.write({ since, new, most: 9999, turn: 0 })

read_back : Sheet, U64, List(U8) -> Try(Sheet, [Bad])
read_back = |since, step, bytes| Sheet.read({ since, step, count: 2 }, Reader.of(bytes))

expect [0, 1, -1, 2147483647, -2147483648].all(|n| unzigzag(zigzag(n)) == n) and zigzag(-1) == 1 and zigzag(1) == 2

# All of a sheet, what changed, and nothing.
expect {
	full = all_of(Sheet.none, first_sheet)
	change = all_of(first_sheet, second_sheet)
	same = all_of(first_sheet, Sheet.of(4, first_sheet.tables))
	read_back(Sheet.none, 3, full.bytes) == Ok(first_sheet) and full.has == first_sheet
		and read_back(first_sheet, 6, change.bytes) == Ok(second_sheet) and change.has == second_sheet
		and change.bytes == [2, 1, 4, 2, 9, 1, 2, 1, 0, 1, 0, 1, 0, 1, 2] and same.bytes == [2, 0, 0, 1, 0, 0]
}

# A table that loses all rows, and one that changes its length.
expect {
	none_left = Sheet.of(6, [no_table, table_of(3, [(0, [1, 2, 3])])])
	change = all_of(first_sheet, none_left)
	match read_back(first_sheet, 6, change.bytes) {
		Ok(s) => s.table(0).numbers == [] and s.table(1) == none_left.table(1) and s == change.has
		Err(_) => False
	}
}

# A row whose numbers begin with those of a shorter row before it, next to a row that goes away.
expect {
	longer = Sheet.of(6, [table_of(3, [(4, [300, 0, 0]), (9, [0, 0, 1])]), table_of(1, [(0, [8])])])
	{ bytes, has } = all_of(first_sheet, longer)
	has == longer and read_back(first_sheet, 6, bytes) == Ok(longer)
}

# When all rows change all the time and most of them have to wait, each one still gets its turn.
expect {
	all_at = |by| Sheet.of(by, [table_of(1, List.repeat({}, 50).map_with_index(|_, i| (i.to_u32_wrap() + 1, [by.to_i32_wrap()])))])
	last = List.repeat({}, 60).fold_with_index(all_at(1), |has, _, i| Sheet.write({ since: has, new: all_at(i + 2), most: 60, turn: i }).has)
	last.table(0).cells.all(|by| by > 40)
}

# With few bytes, some rows wait. The seat always has what the owner thinks, and in the end all.
expect {
	big = |step, by| Sheet.of(step, [table_of(2, List.repeat({}, 50).map_with_index(|_, i| (i.to_u32_wrap() + 1, [i.to_i32_wrap() * 100 + by, 5]))), table_of(1, [(0, [by])])])
	step_once = |state, turn| {
		w = Sheet.write({ since: state.has, new: big(turn, 7), most: 60, turn })
		{ has: read_back(state.has, turn, w.bytes) ?? Sheet.none, is_good: state.is_good and w.bytes.len() < 80 and read_back(state.has, turn, w.bytes) == Ok(w.has) and Sheet.row(w.has.table(1), 0) == Ok([7]) }
	}
	done = List.repeat({}, 40).fold_with_index({ has: Sheet.none, is_good: True }, |state, _, i| step_once(state, i + 1))
	done.is_good and done.has == big(40, 7)
}

# Every cut of the bytes is bad, and so is one more byte.
expect {
	{ bytes, .. } = all_of(first_sheet, second_sheet)
	cuts = List.repeat({}, bytes.len()).map_with_index(|_, i| bytes.take_first(i))
	cuts.append(bytes.append(0)).all(|b| read_back(first_sheet, 6, b) == Err(Bad))
}

# Numbers that do not go up, rows that nobody has, more rows than bytes, rows that are too long.
expect [
	[2, 1, 5, 0, 1, 0, 0],
	[2, 2, 1, 0, 0, 1, 0, 0],
	[2, 0, 2, 1, 0, 0, 0, 1, 0, 0],
	[2, 1, 1, 1, 1, 0, 1, 0, 0],
	[2, 0, 200, 1, 1, 0, 1, 0, 0],
	[33, 0, 0, 1, 0, 0],
	[2, 0, 1, 1, 4, 0, 1, 0, 0],
].all(|bytes| read_back(first_sheet, 6, bytes) == Err(Bad))

# Any bytes: no crash, and what is read has numbers that go up and whole rows.
expect List.repeat({}, 4000).map_with_index(
	|_, i| {
		b = |k| ((i * 7919 + k * 104729 + i * k * 31) // 7 % 256).to_u8_wrap()
		bytes = [b(0) % 4, b(1) % 3, b(2) % 12, b(3) % 4, b(4) % 12, b(5) % 5, b(6), b(7) % 4, b(8), 0, b(9) % 3, 0, b(10)].take_first(5 + i % 9)
		match read_back(first_sheet, 6, bytes) {
			Ok(s) => s.tables.all(|t| t.cells.len() == t.numbers.len() * t.width and t.numbers.map_with_index(|n, k| k == 0 or (t.numbers.get(k - 1) ?? 0) < n).all(|x| x))
			Err(Bad) => True
		}
	},
).all(|x| x)
