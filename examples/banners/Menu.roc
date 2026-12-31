import scene.Table
import Nation
import Tables
import War

## What the player chooses before a war, as plain values. Each page draws it with its own elements.
Menu := {
	open : Bool,
	# The war behind the menu is a show of two computers, so there is nothing to go on with.
	shows : Bool,
	level : U64,
	nation : U64,
	seed : U32,
}.{

	Level : { name : Str, about : Str }

	levels : List(Menu.Level)
	levels = [
		{ name: "Easy", about: "Slow to build, and never comes back for more" },
		{ name: "Normal", about: "Raids you, defends its town and brings guns" },
		{ name: "Hard", about: "Answers your army, and learns all it can" },
	]

	## `about`: how it differs, a line for each change.
	Side : { title : Str, about : List(Str) }

	nations : List(Menu.Side)
	nations = sides_of(Tables.nations.rows())

	## The menu at the start, over a war of two computers.
	first : Menu
	first = { open: True, shows: True, level: 1, nation: 0, seed: 1 }

	## No menu: the war of `setup` runs.
	closed : Menu
	closed = { ..Menu.first, open: False, shows: False }

	show_of : Menu -> War.Setup
	show_of = |m| { seed: m.seed, levels: [Normal, Normal], swap: False }

	setup : Menu -> War.Setup
	setup = |m| {
		level = match m.level {
			0 => Easy
			1 => Normal
			_ => Hard
		}
		{ seed: m.seed, levels: [Person, level], swap: m.nation == 1 }
	}

	## The war of `setup` has begun. The next one has another seed, so that the computer plays differently.
	began : Menu -> Menu
	began = |m| { ..m, open: False, shows: False, seed: m.seed.plus_wrap(1) }
}

sides_of : List(Table.Flat(Nation.Row)) -> List(Menu.Side)
sides_of = |rows|
	rows.fold(
		[],
		|all, row| {
			line = |ref, what| add_line(all, "${ref.text().replace_each("_", " ")}: ${what}")
			match row.value {
				Nation({ title, .. }) => all.append({ title, about: [] })
				Without(ref) => add_line(all, "no ${ref.text().replace_each("_", " ")}")
				Cheaper(ref, n) => line(ref, "${n.to_str()} % cheaper")
				Faster(ref, n) => line(ref, "${n.to_str()} % faster")
				Tougher(ref, n) => line(ref, "${n.to_str()} % tougher")
			}
		},
	)

add_line : List(Menu.Side), Str -> List(Menu.Side)
add_line = |all, line|
	match all.last() {
		Ok(side) => all.drop_last(1).append({ ..side, about: side.about.append(line) })
		Err(_) => all
	}

expect Menu.nations.map(|n| n.title) == ["Veldany", "Karsk"] and Menu.nations.all(|n| !n.about.is_empty())

# The person has the first side, and the nation that he chose.
expect {
	hard = { ..Menu.first, level: 2, nation: 1, seed: 7 }
	Menu.setup(hard) == { seed: 7, levels: [Person, Hard], swap: True } and !Menu.began(hard).open and Menu.setup(Menu.began(hard)).seed == 8
}
