## Names of Roc constants and modules from the names of files and nodes.
Names :: [].{

	## `RightHand.001` gives `right_hand_001`. A name that starts with a digit gets `n` in front,
	## and a word of Roc `the_`. Letters outside of ASCII become `_`. `""` when nothing is left.
	value : Str -> Str
	value = |text| {
		bytes = text.to_utf8()
		var $out = []
		var $i = 0.U64
		while $i < bytes.len() {
			b = bytes.get($i) ?? 0
			before = bytes.get($i.minus_wrap(1)) ?? 0
			after = bytes.get($i + 1) ?? 0
			starts_word = is_upper(b) and (is_lower(before) or is_digit(before) or (is_upper(before) and is_lower(after)))
			if starts_word and $out.last() != Ok('_') {
				$out = $out.append('_')
			}
			if is_upper(b) {
				$out = $out.append(b + 32)
			} else if is_lower(b) or is_digit(b) {
				$out = $out.append(b)
			} else if !$out.is_empty() and $out.last() != Ok('_') {
				$out = $out.append('_')
			}
			$i = $i + 1
		}
		kept = if ($out.last() == Ok('_')) $out.drop_last(1) else $out
		name = Str.from_utf8(kept) ?? ""
		if is_digit(kept.first() ?? 0) {
			"n${name}"
		} else if words.contains(name) {
			"the_${name}"
		} else {
			name
		}
	}

	## `castle yard` gives `CastleYard`.
	type : Str -> Str
	type = |text| Str.join_with(
		Names.value(text).split_on("_").map(
			|part| match part.to_utf8() {
				[first, .. as rest] if is_lower(first) => Str.from_utf8([first - 32].concat(rest)) ?? part
				_ => part
			},
		),
		"",
	)
}

# Words that cannot be a name on the pinned compiler or a newer one, and `pack`, which each
# module of a pack has.
words : List(Str)
words = ["and", "app", "as", "break", "crash", "dbg", "else", "expect", "exposing", "for", "has", "hosted", "if", "implements", "import", "in", "is", "match", "module", "or", "pack", "package", "platform", "provides", "requires", "return", "targets", "var", "where", "while", "with"]

is_upper : U8 -> Bool
is_upper = |b| b >= 'A' and b <= 'Z'

is_lower : U8 -> Bool
is_lower = |b| b >= 'a' and b <= 'z'

is_digit : U8 -> Bool
is_digit = |b| b >= '0' and b <= '9'

expect ["RightHand.001", "walk", "HTTPServer2Go", " a--b ", "3d", "if", "pack", "é", "", "mixamorig:LeftFoot", "A_B"].map(Names.value) == ["right_hand_001", "walk", "http_server2_go", "a_b", "n3d", "the_if", "the_pack", "", "", "mixamorig_left_foot", "a_b"]

expect ["castle yard", "props", "level1", "3d"].map(Names.type) == ["CastleYard", "Props", "Level1", "N3d"]
