import scene.Ref
import scene.Table

## The rows of the rules: what a town builds, trains and learns. `Rules.rocl` has the rows, and
## `Stats` makes the numbers of one side from them.
Rule :: [].{

	Cost : { food ?: U32, wood ?: U32, stone ?: U32, gold ?: U32, iron ?: U32, coal ?: U32 }
	Resource := [Food, Wood, Stone, Gold, Iron, Coal].{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	## How a unit moves. A `Ship` needs water.
	Moves := [Foot, Horse, Wheels, Ship].{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	## `harm` at `near` to `far` metres, `reload` in seconds, and the price of each shot. A ball goes
	## through `through` ranks, and a shell harms all within `area` metres.
	Shot : { harm : U32, near : F32, far : F32, reload : F32, iron ?: U32, coal ?: U32, through ?: U32, area ?: F32 }

	## `eats` is food and `gold` is pay, each for a minute. A `capture`d unit changes sides when no
	## defender is near.
	Unit : {
		hp : U32,
		speed : F32,
		sight : U32,
		seconds : F32,
		cost : Rule.Cost,
		moves ?: Rule.Moves,
		eats ?: U32,
		gold ?: U32,
		melee ?: U32,
		shot ?: Rule.Shot,
		capture ?: Bool,
		needs ?: Ref,
	}

	## `side`: metres of the square that it covers. `room`: places for people. `gathers`: what
	## peasants bring there. It `floats` when it stands at the water.
	House : {
		hp : U32,
		side : U32,
		seconds : F32,
		cost : Rule.Cost,
		room ?: U32,
		shot ?: Rule.Shot,
		gathers ?: List(Rule.Resource),
		trades ?: Bool,
		floats ?: Bool,
		needs ?: Ref,
	}

	## What a lesson changes. `Harm`, `Shield` and `Melee` add points, `Reload` takes percent off the
	## time, and `Yield` adds percent to what peasants bring.
	Gain := [Era, Harm(Ref, U32), Shield(Ref, U32), Melee(Ref, U32), Reload(Ref, U32), Yield(Rule.Resource, U32)].{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	Lesson : { seconds : F32, cost : Rule.Cost, gives : List(Rule.Gain), needs ?: Ref }

	Kind := [Unit(Rule.Unit), House(Rule.House), Lesson(Rule.Lesson)].{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	unit : Rule.Unit -> Table(Rule.Kind)
	unit = |u| checked_row(Unit(u), unit_fault(u))

	house : Rule.House -> Table(Rule.Kind)
	house = |h| checked_row(House(h), house_fault(h))

	lesson : Rule.Lesson -> Table(Rule.Kind)
	lesson = |l| checked_row(Lesson(l), lesson_fault(l))

	## The rows that `needs` or a lesson names.
	needs : Rule.Kind -> List(Ref)
	needs = |kind| {
		needed =
			match kind {
				Unit(u) => u.?needs
				House(h) => h.?needs
				Lesson(l) => l.?needs
			}
		match needed {
			Ok(ref) => [ref]
			Err(MissingField) => []
		}
	}

	## The checks of all rows together: who owns whom, that each row has a name, that the names of
	## `needs` and of gains are rows of the right sort, and that no row needs itself.
	checked : Table.Built(Rule.Kind) -> Table.Built(Rule.Kind)
	checked = |built| {
		acyclic = built.acyclic(Rule.needs)
		rows = acyclic.rows()
		_ = acyclic.resolve(
			|row, slot| {
				if row.name == "" {
					Table.fault(row.line, "each row of the rules needs a name, such as `sharp = Rule.lesson(..)`")
				}
				owner =
					match row.owner {
						Table => Nothing
						Row(n) => sort(rows.get(n).map_ok(|r| r.value) ?? row.value)
					}
				match (row.value, owner) {
					(House(_), Nothing) => {}
					(House(_), _) => Table.fault(row.line, "a building stands at the left edge, and no row owns it")
					(Unit(_), IsHouse) => {}
					(Unit(_), _) => Table.fault(row.line, "a building owns the units that it trains")
					(Lesson(_), IsHouse) | (Lesson(_), IsUnit) => {}
					(Lesson(_), _) => Table.fault(row.line, "a building or a unit owns a lesson")
				}
				_ = Rule.needs(row.value).map(
					|ref| {
						n = slot(ref)
						match rows.get(n).map_ok(|r| sort(r.value)) {
							Ok(IsUnit) => Table.fault(row.line, "`needs` names a building or a lesson, and `${ref.text()}` is a unit")
							_ => {}
						}
					},
				)
				match row.value {
					Lesson(l) => {
						_ = l.gives.map(|gain| check_gain(rows, slot, row.line, gain))
						{}
					}
					_ => {}
				}
				row.value
			},
		)
		acyclic
	}
}

sort : Rule.Kind -> [IsUnit, IsHouse, IsLesson]
sort = |kind|
	match kind {
		Unit(_) => IsUnit
		House(_) => IsHouse
		Lesson(_) => IsLesson
	}

check_gain : List(Table.Flat(Rule.Kind)), (Ref -> U64), U32, Rule.Gain -> {}
check_gain = |rows, slot, line, gain| {
	on = |ref, word, is_tower_fine| {
		target = rows.get(slot(ref)).map_ok(|r| r.value)
		fits =
			match target {
				Ok(Unit(_)) => True
				Ok(House(h)) => is_tower_fine and h.?shot.is_ok()
				_ => False
			}
		if fits {
			{}
		} else {
			Table.fault(line, "`${word}` changes a unit, and `${ref.text()}` is none")
		}
	}
	match gain {
		Harm(ref, _) => on(ref, "Harm", True)
		Shield(ref, _) => on(ref, "Shield", False)
		Melee(ref, _) => on(ref, "Melee", False)
		Reload(ref, percent) => {
			on(ref, "Reload", True)
			if percent >= 90 {
				Table.fault(line, "`Reload` takes less than 90 percent off the time, not ${percent.to_str()}")
			}
		}
		Era => {}
		Yield(_, _) => {}
	}
}

checked_row : Rule.Kind, Str -> Table(Rule.Kind)
checked_row = |kind, why| if (why == "") Table.row(kind) else Table.row(kind).fails(why)

unit_fault : Rule.Unit -> Str
unit_fault = |u|
	if u.hp == 0 {
		"a unit needs `hp` above 0"
	} else if !(u.speed > 0) {
		"a unit needs `speed` above 0"
	} else if u.sight == 0 {
		"a unit needs `sight` above 0"
	} else if !(u.seconds > 0) {
		"a unit takes more than 0 `seconds` to train"
	} else {
		match u.?shot {
			Ok(s) => shot_fault(s)
			Err(MissingField) => ""
		}
	}

house_fault : Rule.House -> Str
house_fault = |h|
	if h.hp == 0 {
		"a building needs `hp` above 0"
	} else if h.side == 0 or h.side > 16 {
		"a building has a `side` of 1 to 16 metres, not ${h.side.to_str()}"
	} else if !(h.seconds > 0) {
		"a building takes more than 0 `seconds` to build"
	} else {
		match h.?shot {
			Ok(s) => shot_fault(s)
			Err(MissingField) => ""
		}
	}

shot_fault : Rule.Shot -> Str
shot_fault = |s|
	if s.harm == 0 {
		"a shot needs `harm` above 0"
	} else if !(s.near >= 0 and s.near < s.far) {
		"a shot reaches from `near` to `far`, and `near` is below `far`"
	} else if !(s.reload > 0) {
		"a shot needs a `reload` above 0 seconds"
	} else {
		""
	}

lesson_fault : Rule.Lesson -> Str
lesson_fault = |l|
	if !(l.seconds > 0) {
		"a lesson takes more than 0 `seconds`"
	} else if l.gives.is_empty() {
		"a lesson `gives` at least one thing"
	} else {
		""
	}
