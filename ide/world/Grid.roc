import rocl.Doc
import rocl.Words
import session.Session
import Fields

## The items of a `.rocl` file that call one name, as `unit` of `Rule.unit({ .. })`, as rows with a
## column for each value. It is the table view of the IDE.
##
## A cell is a field of the inspector (`Fields`), so it is read and written as there: a change
## replaces the bytes of that literal and no others, and code is only shown.
Grid :: [].{

	## `cells` has one for each column of the view. `Empty`: the item has no such value.
	Row : { at : Fields.At, name : Str, line : U64, cells : List({ column : Str, field : [Empty, Cell(Fields.Field)] }) }

	## `tags`: the names that the items of the file call. `tag`: the one of the rows.
	View : { tags : List(Str), tag : Str, columns : List(Str), rows : List(Row) }

	## What the table view keeps: what the author types, the tag that they chose, and the view.
	State : { fields : Fields, wanted : Str, view : View }

	none : View
	none = { tags: [], tag: "", columns: [], rows: [] }

	start : State
	start = { fields: Fields.none, wanted: "", view: Grid.none }

	## Changes when the view does.
	key : Session, Str -> Str
	key = |session, wanted|
		match session.active() {
			Ok(d) => "${d.path} ${d.revision.to_str()} ${wanted} ${session.selected().map_ok(|at| at.item.to_str()) ?? ""}"
			Err(_) => ""
		}

	follow : State, Session -> State
	follow = |state, session| { ..state, view: Grid.view(session, state.wanted) }

	## The view of the active file. `wanted` is the tag that the author chose: with no items of this
	## tag, it is that of the selected item, else the first one.
	view : Session, Str -> View
	view = |session, wanted|
		match session.active() {
			Ok({ path, items: Items(doc), .. }) => {
				found = read(session, path, doc)
				tags = found.fold([], |all, f| if (all.contains(f.tag)) all else all.append(f.tag))
				selected = session.selected().map_ok(|at| found.find_first(|f| f.at == at).map_ok(|f| f.tag) ?? "") ?? ""
				tag = if (tags.contains(wanted)) wanted else if (selected != "") selected else tags.first() ?? ""
				kept = found.keep_if(|f| f.tag == tag)
				columns = kept.fold([], |all, f| f.values.fold(all, |known, v| if (known.contains(v.column)) known else known.append(v.column)))
				rows = kept.map(
					|f| {
						at: f.at,
						name: f.name,
						line: f.line,
						cells: columns.map(|column| { column, field: f.values.find_first(|v| v.column == column).map_ok(|v| Cell(v.field)) ?? Empty }),
					},
				)
				{ tags, tag, columns, rows }
			}
			_ => Grid.none
		}
}

Found : { at : Fields.At, tag : Str, name : Str, line : U64, values : List({ column : Str, field : Fields.Field }) }

# The items with values. The values of the first call have their own names, those of the next calls
# have the call before them, as `at.x`.
read : Session, Str, Doc -> List(Found)
read = |session, path, doc| {
	var $found = []
	for (item, index) in Doc.items(doc).map_with_index(|item, i| (item, i)) {
		at = { path, item: index }
		groups = Fields.read(session, at)
		tag = groups.first().map_ok(|g| g.name) ?? ""
		values = groups.map_with_index(
			|g, k| g.fields.map(
				|field| {
					column: if (k == 0 and field.name != "") field.name else if (field.name == "") g.name else "${g.name}.${field.name}",
					field,
				},
			),
		).join_map(|v| v)
		if !values.is_empty() {
			$found = $found.append({ at, tag, name: Words.label(doc, item), line: item.line, values })
		}
	}
	$found
}

rules_text : Str
rules_text = "rules : Table(Rule.Kind)\nrules = Table.new({})\n\thall = Rule.house({ hp: 4000, cost: { wood: 200 } })\n\t\tpeasant = Rule.unit({ hp: 40, cost: { food: 50 }, eats: 1 })\n\thome = Rule.house({ hp: 800, needs: &hall })\n\t\tdrummer = Rule.unit({ hp: 6 * 10, cost: { gold: 40 } })\n"

opened : Str -> Session
opened = |text| Session.new({}).open("Rules.rocl", text, Writable).show("Rules.rocl")

# Each cell of a view as its column, its text and `code` when it is not a literal.
shown : Grid.View -> List(List(Str))
shown = |view| view.rows.map(
	|row| [row.name].concat(
		row.cells.map(
			|cell|
				match cell.field {
					Cell(field) => if (field.value == Code) "${field.text} (line ${field.line.to_str()})" else field.text
					Empty => ""
				},
		),
	),
)

expect {
	v = Grid.view(opened(rules_text), "")
	v.tags == ["house", "unit"] and v.tag == "house" and v.columns == ["hp", "cost.wood", "needs"]
}

expect shown(Grid.view(opened(rules_text), "house")) == [["hall", "4000", "200", ""], ["home", "800", "", "&hall (line 5)"]]

# A computed value is code, and the rows of a tag have the columns of all of them.
expect shown(Grid.view(opened(rules_text), "unit")) == [["peasant", "40", "50", "1", ""], ["drummer", "6 * 10 (line 6)", "", "", "40"]]

# A value of a later call has the call before its name.
expect Grid.view(opened("yard = Level.new({})\n\thome = Thing.wall(1, 2, 3).at(4, 5, 6)\n"), "wall").columns == ["half x", "half y", "half z", "at.x", "at.y", "at.z"]

# The tag of the selected item, when the wanted one has no items.
expect Grid.view(opened(rules_text).select_item("Rules.rocl", 3), "lesson").tag == "unit"

# A cell is written as a field of the inspector: only its literal changes, in one step.
expect {
	session = opened(rules_text)
	cell =
		match Grid.view(session, "unit").rows.first().map_ok(|r| (r.at, r.cells.get(1))) {
			Ok((at, Ok({ field: Cell(field), .. }))) => Ok((at, field))
			_ => Err(NoCell)
		}
	match cell {
		Ok((at, field)) => {
			(_, after) = { ..Fields.none, of: at }.drafted(field, "60").entered(session)
			text = after.active().map_ok(|d| d.text) ?? ""
			text == rules_text.replace_each("food: 50", "food: 60") and after.undo().session.active().map_ok(|d| d.text) == Ok(rules_text)
		}
		Err(NoCell) => False
	}
}
