## All that a key can do in the IDE, in one list, so that a command palette can show it.
Command := [OpenFolder, Save, SaveAll, CloseTab, Undo, Redo, NextTab, PreviousTab, NextProblem, PreviousProblem, Check, Run, Stop, ShowWorld, ShowPreview, ShowTable].{

	is_eq : _

	Row : { command : Command, name : Str, keys : List(Str) }

	## The first key is the one that the window shows. Window.boink has a line for each key, because
	## a shortcut of a template is a fixed text. test.sh checks that both have the same keys.
	all : List(Row)
	all = [
		{ command: OpenFolder, name: "Open folder", keys: ["ctrl+o"] },
		{ command: Save, name: "Save", keys: ["ctrl+s"] },
		{ command: SaveAll, name: "Save all", keys: ["ctrl+shift+s"] },
		{ command: CloseTab, name: "Close tab", keys: ["ctrl+w"] },
		{ command: Undo, name: "Undo", keys: ["ctrl+z"] },
		{ command: Redo, name: "Redo", keys: ["ctrl+shift+z", "ctrl+y"] },
		{ command: NextTab, name: "Next tab", keys: ["ctrl+page_down"] },
		{ command: PreviousTab, name: "Previous tab", keys: ["ctrl+page_up"] },
		{ command: NextProblem, name: "Next problem", keys: ["f8"] },
		{ command: PreviousProblem, name: "Previous problem", keys: ["shift+f8"] },
		{ command: Check, name: "Check the game", keys: ["f9"] },
		{ command: Run, name: "Run the game", keys: ["f5"] },
		{ command: Stop, name: "Stop the game", keys: ["shift+f5"] },
		{ command: ShowWorld, name: "World", keys: ["ctrl+1"] },
		{ command: ShowPreview, name: "Preview", keys: ["ctrl+2"] },
		{ command: ShowTable, name: "Table", keys: ["ctrl+3"] },
	]

	## The command of a key, as "ctrl+s".
	of_key : Str -> Try(Command, [NoCommand])
	of_key = |key| Command.all.find_first(|row| row.keys.contains(key)).map_ok(|row| row.command).map_err(|_| NoCommand)

	name : Command -> Str
	name = |command| row_of(command).name

	## "Save (ctrl+s)", for a tooltip.
	hint : Command -> Str
	hint = |command| {
		row = row_of(command)
		"${row.name} (${row.keys.first() ?? ""})"
	}
}

row_of : Command -> Command.Row
row_of = |command| Command.all.find_first(|row| row.command == command) ?? { command, name: "", keys: [] }

expect (Command.of_key("ctrl+y"), Command.of_key("z")) == (Ok(Redo), Err(NoCommand))

# No key has two commands.
expect {
	keys = Command.all.join_map(|row| row.keys)
	keys.len() == Set.from_list(keys).len()
}

# Each command is in the list.
expect [OpenFolder, Save, SaveAll, CloseTab, Undo, Redo, NextTab, PreviousTab, NextProblem, PreviousProblem, Check, Run, Stop, ShowWorld, ShowPreview, ShowTable].all(|c| Command.name(c) != "")
