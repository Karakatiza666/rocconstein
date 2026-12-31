import scene.Ref
import scene.Table

## What a nation changes in the rules. `Nations.rocl` has the rows: a nation owns its changes.
Nation :: [].{

	Row := [Nation({ title : Str, colour : U32 }), Without(Ref), Cheaper(Ref, U32), Faster(Ref, U32), Tougher(Ref, U32)].{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	## `colour`: `0xAARRGGBB`.
	nation : Str, U32 -> Table(Nation.Row)
	nation = |title, colour| Table.row(Nation({ title, colour }))

	## The nation cannot have this.
	without : Ref -> Table(Nation.Row)
	without = |ref| Table.row(Without(ref))

	## Percent off the cost.
	cheaper : Ref, U32 -> Table(Nation.Row)
	cheaper = |ref, percent| share(Cheaper(ref, percent), percent)

	## Percent off the time to build, train or learn.
	faster : Ref, U32 -> Table(Nation.Row)
	faster = |ref, percent| share(Faster(ref, percent), percent)

	## Percent more `hp`.
	tougher : Ref, U32 -> Table(Nation.Row)
	tougher = |ref, percent| share(Tougher(ref, percent), percent)

	## A nation stands at the left edge and owns its changes, and each change names a row of `rules`.
	checked : Table.Built(Nation.Row), Table.Built(r) -> Table.Built(Nation.Row)
	checked = |built, rules| {
		_ = built.resolve(
			|row, _| {
				match (row.value, row.owner) {
					(Nation(_), Table) => {
						if row.name == "" {
							Table.fault(row.line, "a nation needs a name, such as `veldany = Nation.nation(..)`")
						}
					}
					(Nation(_), _) => Table.fault(row.line, "a nation stands at the left edge")
					(_, Table) => Table.fault(row.line, "a change belongs to a nation: indent it under one")
					(Without(ref), _) | (Cheaper(ref, _), _) | (Faster(ref, _), _) | (Tougher(ref, _), _) =>
						match rules.find(ref) {
							Ok(_) => {}
							Err(Unknown) => Table.fault(row.line, "the rules have no row with the name `${ref.text()}`")
						}
				}
				row.value
			},
		)
		built
	}
}

share : Nation.Row, U32 -> Table(Nation.Row)
share = |row, percent|
	if percent > 0 and percent <= 90 {
		Table.row(row)
	} else {
		Table.row(row).fails("a change is from 1 to 90 percent, not ${percent.to_str()}")
	}
