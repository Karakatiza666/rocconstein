import Source

## The texts of the keys in the layout of the player (`Controls.labels!` of roc-boink core: lines
## of `code TAB label`). A key with no line shows its US name.
Labels :: { lines : List((Str, Str)) }.{

	## The US layout.
	us : Labels
	us = { lines: [] }

	parse : Str -> Labels
	parse = |text| {
		lines: text.split_on("\n").fold(
			[],
			|found, line|
				match line.split_on("\t") {
					[code, label] => found.append((code, label))
					_ => found
				},
		),
	}

	of : Labels, Source.Key -> Str
	of = |labels, key| {
		name = Source.name(Key(key))
		labels.lines.fold(Source.label(Key(key)), |found, (code, label)| if (code == name) label else found)
	}
}

expect Labels.us.of(KeyQ) == "Q"

expect {
	l = Labels.parse("KeyQ\tA\nbroken\nKeyW\tZ\n")
	l.of(KeyQ) == "A" and l.of(KeyW) == "Z" and l.of(Digit1) == "1"
}
