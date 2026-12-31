import scene.Ref
import scene.Table
import Rule

## The maps. `Maps.rocl` has the rows: a map owns its land, and a start owns its stock and units.
Ground :: [].{

	Stock : { food : U32, wood : U32, stone : U32, gold : U32, iron : U32, coal : U32 }

	Row := [
		Map({ side : U32, seed : U32 }),
		Hills({ height : F32, scale : F32, steep : F32 }),
		Water({ level : F32 }),
		Woods({ share : U32, clump : F32 }),
		Mines({ what : Rule.Resource, each_start : U32, near : F32, far : F32 }),
		Start({ x : F32, z : F32 }),
		Stock(Ground.Stock),
		Units({ who : Ref, count : U32 }),
	].{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	## `side`: metres, a power of 2 from 128 to 512. `seed` 0: each match draws its own.
	map : { side : U32, seed : U32 } -> Table(Ground.Row)
	map = |m|
		if m.side == 128 or m.side == 256 or m.side == 512 {
			Table.row(Map(m))
		} else {
			Table.row(Map(m)).fails("a map has a `side` of 128, 256 or 512 metres, not ${m.side.to_str()}")
		}

	## Any other row of a map.
	of : Ground.Row -> Table(Ground.Row)
	of = |row|
		match fault_of(row) {
			"" => Table.row(row)
			why => Table.row(row).fails(why)
		}

	## Land belongs to a map, and stock and units to a start. A map has at least 2 starts, each
	## with a stock and units, and the units are units of the rules.
	checked : Table.Built(Ground.Row), Table.Built(Rule.Kind) -> Table.Built(Ground.Row)
	checked = |built, rules| {
		rows = built.rows()
		owned = |number, sort| rows.count_if(|r| r.owner == Row(number) and sort_of(r.value) == sort)
		_ = built.resolve(
			|row, _| {
				number = rows.find_first_index(|r| r.line == row.line and r.name == row.name) ?? 0
				owner =
					match row.owner {
						Table => Nothing
						Row(n) => rows.get(n).map_ok(|r| sort_of(r.value)) ?? Nothing
					}
				sort = sort_of(row.value)
				wanted =
					match sort {
						IsMap => Nothing
						IsStock | IsUnits => IsStart
						IsLand | IsStart => IsMap
						Nothing => Nothing
					}
				if owner != wanted {
					why =
						match wanted {
							Nothing => "a map stands at the left edge"
							IsStart => "stock and units belong to a start: indent them under one"
							_ => "this belongs to a map: indent it under one"
						}
					Table.fault(row.line, why)
				}
				match row.value {
					Map(_) => {
						if row.name == "" {
							Table.fault(row.line, "a map needs a name, such as `fords = Ground.map(..)`")
						}
						if owned(number, IsStart) < 2 {
							Table.fault(row.line, "a map needs at least 2 starts")
						}
					}
					Start(_) =>
						if owned(number, IsStock) != 1 or owned(number, IsUnits) == 0 {
							Table.fault(row.line, "a start needs one `Stock` and at least one `Units`")
						}
					Units({ who, .. }) =>
						match rules.find(who).map_ok(|n| rules.get(n)) {
							Ok(Ok({ value: Unit(_), .. })) => {}
							_ => Table.fault(row.line, "`who` is a unit of the rules, and `${who.text()}` is none")
						}
					_ => {}
				}
				row.value
			},
		)
		built
	}
}

sort_of : Ground.Row -> [Nothing, IsMap, IsLand, IsStart, IsStock, IsUnits]
sort_of = |row|
	match row {
		Map(_) => IsMap
		Start(_) => IsStart
		Stock(_) => IsStock
		Units(_) => IsUnits
		_ => IsLand
	}

fault_of : Ground.Row -> Str
fault_of = |row|
	match row {
		Hills({ height, scale, steep }) => if (height >= 0 and scale > 0 and steep >= 0 and steep <= 1) "" else "hills have a `height` of 0 or more, a `scale` above 0 and `steep` from 0 to 1"
		Water({ level }) => if (level >= 0) "" else "the water `level` is 0 or more"
		Woods({ share, clump }) => if (share <= 60 and clump > 0) "" else "woods cover at most 60 percent, in clumps above 0 metres"
		Mines({ near, far, each_start, .. }) => if (near > 0 and near < far and each_start > 0) "" else "mines lie from `near` to `far` metres of a start, at least 1 for each"
		Start({ x, z }) => if (x > 0 and x < 1 and z > 0 and z < 1) "" else "a start has `x` and `z` between 0 and 1, as shares of the side"
		Units({ count, .. }) => if (count > 0) "" else "`count` is at least 1"
		_ => ""
	}
