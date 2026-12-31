import scene.Ref
import scene.Table
import Rule

## The formations. `Shapes.rocl` has the rows: a shape owns its sizes and its leaders.
Shape :: [].{

	Row := [Shape({ file : F32, rank : F32, harm : U32, shield : U32 }), Block({ files : U32, ranks : U32 }), Hollow({ files : U32, ranks : U32 }), Lead({ who : Ref, x : F32, z : F32 })].{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	## `file` and `rank`: metres between two soldiers beside and behind each other. `harm` and
	## `shield`: percent that a soldier in this shape gets.
	shape : { file : F32, rank : F32, harm : U32, shield : U32 } -> Table(Shape.Row)
	shape = |s|
		if s.file > 0 and s.rank > 0 {
			Table.row(Shape(s))
		} else {
			Table.row(Shape(s)).fails("`file` and `rank` are more than 0 metres")
		}

	## A size: `files` beside each other in `ranks`.
	block : U32, U32 -> Table(Shape.Row)
	block = |files, ranks| sized(Block({ files, ranks }), files, ranks)

	## A size: a square with `files` on each side and `ranks` deep, which is empty inside.
	hollow : U32, U32 -> Table(Shape.Row)
	hollow = |files, ranks|
		if files > 2 * ranks {
			sized(Hollow({ files, ranks }), files, ranks)
		} else {
			Table.row(Hollow({ files, ranks })).fails("a hollow square has more than ${(2 * ranks).to_str()} files")
		}

	## A leader at `x` to the right and `z` behind the middle of the first rank.
	lead : Ref, F32, F32 -> Table(Shape.Row)
	lead = |who, x, z| Table.row(Lead({ who, x, z }))

	## The men of a size.
	men : Shape.Row -> U32
	men = |row|
		match row {
			Block({ files, ranks }) => files * ranks
			Hollow({ files, ranks }) => 4 * ranks * (files - ranks)
			_ => 0
		}

	## A shape stands at the left edge, has a size, and owns sizes and leaders. A leader is a unit.
	checked : Table.Built(Shape.Row), Table.Built(Rule.Kind) -> Table.Built(Shape.Row)
	checked = |built, rules| {
		rows = built.rows()
		_ = built.resolve(
			|row, _| {
				is_shape =
					match row.value {
						Shape(_) => True
						_ => False
					}
				match (is_shape, row.owner) {
					(True, Table) => {
						number = rows.find_first_index(|r| r.line == row.line and r.name == row.name) ?? 0
						if !rows.any(|r| r.owner == Row(number) and Shape.men(r.value) > 0) {
							Table.fault(row.line, "a shape needs a size: indent `Shape.block(..)` under it")
						}
						if row.name == "" {
							Table.fault(row.line, "a shape needs a name, such as `line = Shape.shape(..)`")
						}
					}
					(True, _) => Table.fault(row.line, "a shape stands at the left edge")
					(False, Table) => Table.fault(row.line, "a size or a leader belongs to a shape: indent it under one")
					_ => {}
				}
				match row.value {
					Lead({ who, .. }) =>
						match rules.find(who).map_ok(|n| rules.get(n)) {
							Ok(Ok({ value: Unit(_), .. })) => {}
							_ => Table.fault(row.line, "a leader is a unit of the rules, and `${who.text()}` is none")
						}
					_ => {}
				}
				row.value
			},
		)
		built
	}
}

sized : Shape.Row, U32, U32 -> Table(Shape.Row)
sized = |row, files, ranks|
	if files > 0 and ranks > 0 and files <= 100 and ranks <= 20 {
		Table.row(row)
	} else {
		Table.row(row).fails("a size has 1 to 100 files and 1 to 20 ranks")
	}
