import dvui.Dvui

## All that a key can do in the IDE, in one list, so that a command palette can show it.
Command := [OpenFolder, Save, SaveAll, CloseTab, Undo, Redo, NextTab, PreviousTab, NextProblem, PreviousProblem, Check, ShowWorld, ShowPreview].{

	is_eq : _

	Row : { command : Command, name : Str, keys : List(Str) }

	## The first key is the one that the window shows. `ctrl` is also Command on a Mac.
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
		{ command: ShowWorld, name: "World", keys: ["ctrl+1"] },
		{ command: ShowPreview, name: "Preview", keys: ["ctrl+2"] },
	]

	## The command of a key that was pressed.
	of_key : Dvui.KeyEvent -> Try(Command, [NoCommand])
	of_key = |event| {
		pressed = Str.join_with([if (event.ctrl or event.meta) "ctrl+" else "", if (event.shift) "shift+" else "", if (event.alt) "alt+" else "", event.key.with_ascii_lowercased()], "")
		Command.all.find_first(|row| row.keys.contains(pressed)).map_ok(|row| row.command).map_err(|_| NoCommand)
	}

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

expect {
	key = |name, ctrl, shift| { key: name, code: "", ctrl, shift, alt: Bool.False, meta: Bool.False, repeat: Bool.False }
	(Command.of_key(key("z", Bool.True, Bool.False)), Command.of_key(key("Z", Bool.True, Bool.True)), Command.of_key(key("z", Bool.False, Bool.False))) == (Ok(Undo), Ok(Redo), Err(NoCommand))
}

# No key has two commands.
expect {
	keys = Command.all.join_map(|row| row.keys)
	keys.len() == Set.from_list(keys).len()
}

# Each command is in the list.
expect [OpenFolder, Save, SaveAll, CloseTab, Undo, Redo, NextTab, PreviousTab, NextProblem, PreviousProblem, Check, ShowWorld, ShowPreview].all(|c| Command.name(c) != "")
