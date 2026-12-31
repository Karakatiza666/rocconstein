import Ref

## Rows of game data that own other rows, such as a barracks and the soldiers that it trains, or a
## nation and what it changes. `r` is a tag type of the game. A `.rocl` file lowers to this type,
## and Roc code can write it by hand:
##
##     rules : Table.Built(Rule.Kind)
##     rules = Table.new({}).add([
##         Rule.house(..).named(names.barracks).add([Rule.unit(..).named(names.pikeman)]),
##     ]).build()
##
## Make it a constant, so that a mistake is a compile error. A message names the line of the row in
## the `.rocl` file, such as `line 8: a unit needs hp above 0`.
##
## A game reads the rows when a match begins and makes flat lists of numbers from them. The rows
## are no structure to search in a step.
Table(r) :: { name : Str, line : U32, value : [Root, Value(r)], fault : [Sound, Faulty(Str)], items : List(Table(r)) }.{

	## A row of a built table. `owner`: the number of the row that owns it, always a lower one.
	Flat(r) : { name : Str, line : U32, owner : [Table, Row(U64)], value : r }

	## A table with no rows.
	new : {} -> Table(r)
	new = |_| { name: "", line: 0, value: Root, fault: Sound, items: [] }

	## A row with this value. Add it to a table, or to a row that owns it.
	row : r -> Table(r)
	row = |value| { name: "", line: 0, value: Value(value), fault: Sound, items: [] }

	## The name of the row, which `Built.slot` finds.
	named : Table(r), Ref -> Table(r)
	named = |t, ref| { ..t, name: ref.text() }

	## The row is wrong. `build` stops with `why` at the line of the row, so a constructor of the
	## game can check its values:
	##
	##     unit = |u| if (u.hp == 0) Table.row(Unit(u)).fails("a unit needs hp above 0") else Table.row(Unit(u))
	fails : Table(r), Str -> Table(r)
	fails = |t, why| { ..t, fault: Faulty(why) }

	## Add rows to a table, or rows that a row owns.
	add : Table(r), List(Table(r)) -> Table(r)
	add = |t, more| { ..t, items: t.items.concat(more) }

	## For a `.rocl` file: add an item of the source line `line`.
	own : Table(r), U32, c -> Table(r) where [c.to_table_part : c -> [RowPart(Table(r))]]
	own = |t, line, c| match c.to_table_part() {
		RowPart(item) => { ..t, items: t.items.append({ ..item, line }) }
	}

	to_table_part : Table(r) -> [RowPart(Table(r))]
	to_table_part = |t| RowPart(t)

	## All rows in one list, each owner before the rows that it owns. It stops at a row that
	## `fails`, and at a name that two rows have.
	build : Table(r) -> Table.Built(r)
	build = |table| {
		flat = table.items.fold([], |l, item| flatten(l, item, Table))
		unique(flat)
		{ flat }
	}

	Built(r) :: { flat : List(Table.Flat(r)) }.{

		## The rows, such as for a save or for a tool.
		rows : Table.Built(r) -> List(Table.Flat(r))
		rows = |built| built.flat

		len : Table.Built(r) -> U64
		len = |built| built.flat.len()

		get : Table.Built(r), U64 -> Try(Table.Flat(r), [NoRow])
		get = |built, number| built.flat.get(number).map_err(|_| NoRow)

		## A table from rows that a file or another program gave, such as those of `rows`. It
		## checks what `build` gives: each owner is before its rows, and each name is used once.
		of_rows : List(Table.Flat(r)) -> Try(Table.Built(r), [Bad(Str)])
		of_rows = |list| {
			problem : Try({}, [Bad(Str)])
			problem = list.fold_with_index(
				Ok({}),
				|so_far, item, i|
					match (so_far, item.owner) {
						(Err(why), _) => Err(why)
						(Ok({}), Row(owner)) if owner >= i => Err(Bad("row ${i.to_str()} is before its owner"))
						(Ok({}), _) if item.name != "" and list.find_first_index(|x| x.name == item.name) != Ok(i) => Err(Bad("two rows have the name `${item.name}`"))
						_ => Ok({})
					},
			)
			problem.map_ok(|_| { flat: list })
		}

		## The number of the row with this name.
		find : Table.Built(r), Ref -> Try(U64, [Unknown])
		find = |built, ref| {
			name = ref.text()
			built.flat.find_first_index(|x| x.name == name).map_err(|_| Unknown)
		}

		## The number of the row with this name. A wrong name stops the game. In a constant it is
		## a compile error.
		slot : Table.Built(r), Ref -> U64
		slot = |built, ref| number_of(built.flat, ref, 0)

		## Change each row, and with it the names into numbers. `f` gets the row and the lookup of
		## a name, which stops at the line of the row when no row has the name. `f` can stop at the
		## same line with `Table.fault`.
		resolve : Table.Built(r), (Table.Flat(r), (Ref -> U64) -> s) -> Table.Built(s)
		resolve = |built, f| {
			known = built.flat
			{ flat: known.map(|x| { name: x.name, line: x.line, owner: x.owner, value: f(x, |ref| number_of(known, ref, x.line)) }) }
		}

		## Stop when a row needs itself, directly or through other rows. `needs` gives the names
		## that a row needs. A name that no row has stops too.
		acyclic : Table.Built(r), (r -> List(Ref)) -> Table.Built(r)
		acyclic = |built, needs| {
			edges = built.flat.map(|x| needs(x.value).map(|ref| number_of(built.flat, ref, x.line)))
			_ = edges.fold_with_index(
				List.repeat(Unseen, built.flat.len()),
				|marks, _, i| visit(built.flat, edges, marks, [], i),
			)
			built
		}
	}

	## Stop with `why` at the line of a row. For the checks of a game inside of `resolve`.
	fault : U32, Str -> a
	fault = |line, why| crash "${place(line)}${why}"
}

place : U32 -> Str
place = |line| if (line == 0) "" else "line ${line.to_str()}: "

flatten : List(Table.Flat(r)), Table(r), [Table, Row(U64)] -> List(Table.Flat(r))
flatten = |list, item, owner| {
	number = list.len()
	_ = match item.fault {
		Sound => {}
		Faulty(why) => Table.fault(item.line, why)
	}
	match item.value {
		Value(value) => item.items.fold(list.append({ name: item.name, line: item.line, owner, value }), |l, child| flatten(l, child, Row(number)))
		Root => Table.fault(item.line, "a table cannot be a row of a table")
	}
}

unique : List(Table.Flat(r)) -> {}
unique = |flat|
	flat.fold_with_index(
		{},
		|_, item, i|
			if item.name == "" {
				{}
			} else {
				match flat.find_first_index(|x| x.name == item.name) {
					Ok(first) if first < i => {
						other = flat.get(first).map_ok(|x| x.line) ?? 0
						first_line = if (other == 0) "" else ", first on line ${other.to_str()}"
						Table.fault(item.line, "the name `${item.name}` is used twice${first_line}")
					}
					_ => {}
				}
			},
	)

number_of : List(Table.Flat(r)), Ref, U32 -> U64
number_of = |flat, ref, line| {
	name = ref.text()
	match flat.find_first_index(|x| x.name == name) {
		Ok(i) => i
		Err(_) => {
			names = flat.map(|x| x.name).keep_if(|n| n != "")
			Table.fault(line, "no row has the name `${name}`. ${Ref.listed(names)}")
		}
	}
}

Mark : [Unseen, Open, Closed]

# A depth first walk. `path` has the rows from the first one to here.
visit : List(Table.Flat(r)), List(List(U64)), List(Mark), List(U64), U64 -> List(Mark)
visit = |flat, edges, marks, path, i|
	match marks.get(i) {
		Ok(Unseen) => {
			here = path.append(i)
			after = (edges.get(i) ?? []).fold(marks.set(i, Open) ?? [], |m, j| visit(flat, edges, m, here, j))
			after.set(i, Closed) ?? []
		}
		Ok(Open) => circle(flat, path.drop_first(path.find_first_index(|x| x == i) ?? 0).append(i))
		_ => marks
	}

# The message of a circle of needs, at the line of the first row of it in the file.
circle : List(Table.Flat(r)), List(U64) -> a
circle = |flat, numbers| {
	steps = numbers.map(|n| flat.get(n).map_ok(|x| (x.line, x.name)) ?? (0, ""))
	line = steps.fold(0, |least, (l, _)| if (least == 0 or (l != 0 and l < least)) l else least)
	text = Str.join_with(steps.map(|(_, name)| "`${name}`"), " needs ")
	Table.fault(line, "the needs make a circle: ${text}")
}

# ------------------------------------------------------------ tests

Kind := [House, Unit(U32)]

house : Str -> Table(Kind)
house = |name| Table.row(Kind.House).named(Ref.of(name))

town : Table.Built(Kind)
town = Table.new({}).add([
	house("barracks").add([Table.row(Kind.Unit(3)).named(Ref.of("pikeman")), Table.row(Kind.Unit(4))]),
	house("academy"),
]).build()

expect town.rows().map(|x| (x.name, x.owner)) == [("barracks", Table), ("pikeman", Row(0)), ("", Row(0)), ("academy", Table)]

# A second `add` keeps the rows of the first.
expect Table.new({}).add([house("a")]).add([house("b")]).build().rows().map(|x| x.name) == ["a", "b"]

expect town.slot(Ref.of("academy")) == 3 and town.find(Ref.of("pikeman")) == Ok(1) and town.find(Ref.of("x")) == Err(Unknown) and town.len() == 4

# `own` keeps the line of the source.
expect Table.new({}).own(4, house("a").own(5, house("b"))).build().rows().map(|x| (x.name, x.line, x.owner)) == [("a", 4, Table), ("b", 5, Row(0))]

expect {
	numbers = town.resolve(|x, slot| if (x.name == "academy") slot(Ref.of("barracks")) else 9)
	numbers.rows().map(|x| x.value) == [9, 9, 9, 0]
}

expect town.acyclic(|_| []).len() == 4

# A diamond of needs has no circle.
expect {
	needs = |kind|
		match kind {
			Unit(3) => [Ref.of("academy"), Ref.of("barracks")]
			Unit(_) => [Ref.of("pikeman")]
			House => []
		}
	town.acyclic(needs).len() == 4
}

expect Table.Built.of_rows(town.rows()).map_ok(|t| t.len()) == Ok(4)

expect Table.Built.of_rows([{ name: "", line: 0, owner: Row(0), value: Kind.House }]).is_err()

expect Table.Built.of_rows([{ name: "a", line: 0, owner: Table, value: Kind.House }, { name: "a", line: 0, owner: Table, value: Kind.House }]).is_err()

expect town.resolve(|x, _| x.line).rows().map(|x| x.name) == town.rows().map(|x| x.name)
