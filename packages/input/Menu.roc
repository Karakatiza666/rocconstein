import Actions

## Gamepad focus in the buttons of a page or a window: actions of a `repeat` binding to records
## of the devices port (0x8000_0002) of roc-boink. The host moves the focus. The game turns on a
## modal context for its menu.
##
## ```roc
## moves = [(MenuUp, Up), (MenuDown, Down), (MenuOk, Press)]
## # Binding.on(MenuUp, Pad(DpadUp)).repeat(400, 120), Binding.on(MenuOk, Pad(Confirm)).pressed()
## bytes = Menu.write([], c.input, moves)
## ```
Menu :: [].{

	## `Next` and `Previous` go through the buttons in order. `Up` to `Right` take the nearest one
	## that way. `Press` presses the one with the focus. When none has it, as in a menu that just
	## opened, `Press` gives it to the first one.
	Move : [Next, Previous, Up, Down, Left, Right, Press]

	## Append the records of the actions that were pressed. `out` is the devices stream of the
	## frame: empty, or written by `Menu` and `Rumble` only. Nothing pressed appends nothing.
	write : List(U8), Actions(a), List((a, Menu.Move)) -> List(U8) where [a.index : a -> U64]
	write = |out, input, moves| {
		var $out = out
		# The press first: it acts on the focus of before any move.
		for (action, move) in moves {
			if move == Press and input.pressed(action) {
				$out = record($out, move)
			}
		}
		for (action, move) in moves {
			if move != Press and input.pressed(action) {
				$out = record($out, move)
			}
		}
		$out
	}
}

# Header (length 2 words, op 2), then the move. A stream starts with the contract word 1.
record : List(U8), Menu.Move -> List(U8)
record = |out, move| {
	code = match move {
		Next => 0
		Previous => 1
		Up => 2
		Down => 3
		Left => 4
		Right => 5
		Press => 6
	}
	var $stream = out
	# Appended in place: a new list would lose the room of `out`.
	if $stream.is_empty() {
		$stream = $stream.append(1).append(0).append(0).append(0)
	}
	$stream.append(2).append(0).append(2).append(0).append(code).append(0).append(0).append(0)
}

Act := [Up, Ok].{
	index : Act -> U64
	index = |a|
		match a {
			Up => 8
			Ok => 9
		}
}

expect Menu.write([], Actions.of_masks({ down: 0x300, pressed: 0, released: 0 }), [(Act.Up, Up), (Act.Ok, Press)]) == []

expect Menu.write([], Actions.of_masks({ down: 0x300, pressed: 0x300, released: 0 }), [(Act.Up, Up), (Act.Ok, Press)]) == [1, 0, 0, 0, 2, 0, 2, 0, 6, 0, 0, 0, 2, 0, 2, 0, 2, 0, 0, 0]
