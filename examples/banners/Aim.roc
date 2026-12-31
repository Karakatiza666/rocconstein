import scene.Ref
import scene.Table
import Rule

## The rows of `Plans.rocl`: a level of the computer, and under it the buildings that it wants,
## in their order. Levels differ in how often they think and in what they do, never in goods.
Aim := [
	## - `think`: the steps from one thought about the same matter to the next.
	## - `peasants`: how many it trains.
	## - `army`: the soldiers with which it sets out.
	## - `retreat`: the percent of those left at which it comes home. 0: it never does.
	## - `counter`: it chooses between pikes and muskets by what it has seen.
	## - `defend`: its soldiers go to an enemy whom it sees near its town hall.
	## - `learn`: its mill, storehouse and barracks learn what they can.
	Level(Aim.Knobs),
	Build(Ref),
].{
	Knobs : { think : U32, peasants : U32, army : U32, retreat : U32, counter : Bool, defend : Bool, learn : Bool }

	is_eq : _
	encoder_for : _
	parser_for : _

	level : Aim.Knobs -> Table(Aim)
	level = |knobs|
		if knobs.think >= 10 and knobs.think <= 2000 and knobs.army >= 1 and knobs.retreat < 100 {
			Table.row(Level(knobs))
		} else {
			Table.row(Level(knobs)).fails("a level thinks every 10 to 2000 steps, sets out with 1 soldier or more and retreats below 100 percent")
		}

	build : Ref -> Table(Aim)
	build = |ref| Table.row(Build(ref))

	## The levels stand at the left edge, `easy`, `normal` and `hard`, and each has buildings of
	## the rules under it.
	checked : Table.Built(Aim), Table.Built(Rule.Kind) -> Table.Built(Aim)
	checked = |built, rules| {
		rows = built.rows()
		_ = built.resolve(
			|row, _| {
				match row.value {
					Level(_) =>
						if row.owner != Table or !(row.name == "easy" or row.name == "normal" or row.name == "hard") {
							Table.fault(row.line, "a level stands at the left edge and is `easy`, `normal` or `hard`")
						}
					Build(ref) => {
						if row.owner == Table {
							Table.fault(row.line, "a building belongs to a level: indent it under one")
						}
						match rules.find(ref).map_ok(|n| rules.get(n)) {
							Ok(Ok({ value: House(_), .. })) => {}
							_ => Table.fault(row.line, "`build` needs a building, and `${ref.text()}` is none")
						}
					}
				}
				row.value
			},
		)
		if rows.count_if(|r| r.owner == Table) != 3 {
			crash "Plans.rocl needs the levels `easy`, `normal` and `hard`"
		}
		built
	}
}
