import rocl.Doc
import rocl.Scan

## The items of a `.rocl` file as the rows of a tree, and the item at a caret.
Outline :: [].{

	## `item` is the number of the item in `Doc.items`.
	Row : { item : U64, depth : U64, title : Str, is_branch : Bool, is_broken : Bool }

	rows : Doc -> List(Outline.Row)
	rows = |doc| {
		items = Doc.items(doc)
		src = Doc.bytes(doc)
		var $rows = []
		var $i = 0
		for item in items {
			if is_shown(item.piece.kind) {
				$rows = $rows.append({
					item: $i,
					depth: item.depth,
					title: title(src, item),
					is_branch: item.next > $i + 1,
					is_broken: !item.faults.is_empty(),
				})
			}
			$i = $i + 1
		}
		$rows
	}

	## The innermost item at the byte `caret`. In a `let` it is the owner, and in an annotation the
	## definition below it.
	at : Doc, U64 -> Try(U64, [NoItem])
	at = |doc, caret| {
		items = Doc.items(doc)
		var $found = last_before(items, caret)
		var $steps = 0
		while $steps < items.len() {
			match items.get($found) {
				Ok(item) =>
					if is_shown(item.piece.kind) {
						return Ok($found)
					} else if item.piece.kind == Annotation {
						$found = $found + 1
					} else {
						match item.owner {
							Owner(owner) => {
								$found = owner
							}
							Top => return Err(NoItem)
						}
					}
				Err(_) => return Err(NoItem)
			}
			$steps = $steps + 1
		}
		Err(NoItem)
	}

	## The place of the first character of an item.
	start : Doc, U64 -> Try(U64, [NoItem])
	start = |doc, index| Doc.items(doc).get(index).map_ok(|i| i.at + i.piece.head).map_err(|_| NoItem)
}

# The last item that starts at or before the caret, else 0. The rows of the outline ask for it in
# each refresh, so it halves the list.
last_before : List(Doc.Item), U64 -> U64
last_before = |items, caret| {
	var $low = 0
	var $high = items.len()
	while $low + 1 < $high {
		middle = ($low + $high) // 2
		if (items.get(middle).map_ok(|i| i.at) ?? 0) <= caret {
			$low = middle
		} else {
			$high = middle
		}
	}
	$low
}

is_shown : Scan.Kind -> Bool
is_shown = |kind|
	match kind {
		Import | Annotation | Let | Rest => Bool.False
		_ => Bool.True
	}

# The most characters of an expression in the outline.
title_bytes : U64
title_bytes = 48

# The name of an item, or the first line of its text.
title : List(U8), Doc.Item -> Str
title = |src, item|
	if item.piece.name != "" {
		item.piece.name
	} else {
		from = item.at + item.piece.head
		code = src.sublist({ start: from, len: item.piece.end - item.piece.head })
		line = code.take_first(code.find_first_index(|b| b == '\n' or b == '\r') ?? code.len())
		if (line.len() > title_bytes) "${Str.from_utf8_lossy(line.take_first(title_bytes)).drop_suffix("\u(FFFD)")}..." else Str.from_utf8_lossy(line)
	}

yard : Doc
yard = Doc.read("import a.B\n\n# c\nhut : B\nhut = B.new({})\n\tlamp = B.at(1)\n\tfor i in [1]\n\t\tlet x = i\n\t\tB.at(x)\n")

expect Outline.rows(yard).map(|r| (r.depth, r.title, r.is_branch)) == [(0, "hut", Bool.True), (1, "lamp", Bool.False), (1, "for i in [1]", Bool.True), (2, "B.at(x)", Bool.False)]

# The caret: in the import, the comment, the annotation, `lamp`, the `let`.
expect [3, 13, 18, 46, 75].map(
	|at| Outline.at(yard, at).map_ok(
		|i| (
			Doc.items(yard).get(i) ?? {
				crash "no item"
			}
		).piece.name,
	),
) == [Err(NoItem), Ok("hut"), Ok("hut"), Ok("lamp"), Ok("")]

# The same item as a walk over all of them, at each byte, also of a list with one item and of none.
expect ["", "import a.B\n", "hut : B\nhut = B.new({})\n", Str.from_utf8_lossy(Doc.bytes(yard))].all(
	|text| {
		items = Doc.items(Doc.read(text))
		List.repeat({}, text.count_utf8_bytes() + 2).map_with_index(|_, i| i).all(|caret| last_before(items, caret) == (items.find_last_index(|i| i.at <= caret) ?? 0))
	},
)
