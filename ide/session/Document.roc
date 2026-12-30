import core.Editor
import rocl.Doc
import Outline
import Paint

## An open file.
##
## | Field | Meaning |
## |---|---|
## | `path` | from the folder of the game, with `/` |
## | `text` | what the editor shows |
## | `disk` | what the file had when the IDE last read or wrote it |
## | `outside` | what another program did to the file that `text` does not have |
## | `items` | the items of a `.rocl` file |
## | `outline` | the rows of `items`. Kept, because each row of a panel asks for them |
## | `revision` | goes up with each change of the text, so a panel knows when its picture is old |
## | `selection` | the caret; the selected item is the one at the caret |
## | `reports` | the problems of `boink check`, moved along with each edit |
## | `checked` | the text that `reports` belong to |
## | `reader` | the errors of the reader |
Document := {
	path : Str,
	text : Str,
	disk : Str,
	outside : Outside,
	items : [Items(Doc), NoItems],
	outline : List(Outline.Row),
	spans : List(Editor.Span),
	revision : U64,
	selection : Editor.Selection,
	reports : List(Editor.Mark),
	checked : Str,
	reader : List(Editor.Mark),
	is_read_only : Bool,
}.{

	Access : [Writable, ReadOnly]

	Outside : [Same, Changed(Str), Removed]

	open : Str, Str, Access -> Document
	open = |path, text, access| {
		items = if (path.ends_with(".rocl")) Items(Doc.read(text)) else NoItems
		{
			path,
			text,
			disk: text,
			outside: Same,
			items,
			outline: outline_of(items),
			spans: Paint.spans(text.to_utf8()),
			revision: 0,
			selection: { anchor: 0, caret: 0 },
			reports: [],
			checked: "",
			reader: reader_errors(items, text),
			is_read_only: access == ReadOnly,
		}
	}

	is_unsaved : Document -> Bool
	is_unsaved = |d| d.text != d.disk

	edit : Document, Editor.Edit -> Document
	edit = |d, e| {
		text = Editor.apply(d.text, e)
		items = match d.items {
			Items(doc) => Items(Doc.change(doc, { at: e.at, remove: e.removed.count_utf8_bytes(), insert: e.added }))
			NoItems => NoItems
		}
		{
			..d,
			text,
			items,
			outline: outline_of(items),
			reader: reader_errors(items, text),
			spans: Paint.spans(text.to_utf8()),
			revision: d.revision + 1,
			reports: d.reports.map(|m| shifted(m, e)),
		}
	}

	## The errors of the reader, then the problems of `boink check`.
	problems : Document -> List(Editor.Mark)
	problems = |d| d.reader.concat(d.reports)

	## The document with new reports of `boink check`, which read the text `checked`.
	check : Document, Str, List(Place) -> Document
	check = |d, checked, reports| {
		starts = line_starts(checked)
		since = Editor.change(checked, d.text)
		{ ..d, reports: reports.map(|r| shifted(mark(starts, r), since)), checked }
	}

	## A message at a line and a column, as a program gives it.
	Place : { line : U64, col : U64, len : U64, kind : [Error, Warning, Info], message : Str }

	## The line and the column of a place, both from 1, the column in bytes.
	position : Document, U64 -> { line : U64, col : U64 }
	position = |d, at| {
		before = d.text.to_utf8().take_first(at)
		line_at = before.find_last_index(|b| b == '\n').map_ok(|i| i + 1) ?? 0
		{ line: before.count_if(|b| b == '\n') + 1, col: at - line_at + 1 }
	}

	## The place of a line and a column.
	offset : Document, { line : U64, col : U64 } -> U64
	offset = |d, at| place_at(line_starts(d.text), at)

	## The number of the selected item in `Doc.items`.
	item : Document -> Try(U64, [NoItem])
	item = |d|
		match d.items {
			Items(doc) => Outline.at(doc, d.selection.caret)
			NoItems => Err(NoItem)
		}
}

outline_of : [Items(Doc), NoItems] -> List(Outline.Row)
outline_of = |items|
	match items {
		Items(doc) => Outline.rows(doc)
		NoItems => []
	}

reader_errors : [Items(Doc), NoItems], Str -> List(Editor.Mark)
reader_errors = |items, text|
	match items {
		Items(doc) => {
			errors = Doc.errors(doc)
			if errors.is_empty() {
				[]
			} else {
				starts = line_starts(text)
				errors.map(|e| mark(starts, { line: e.line.to_u64(), col: e.col.to_u64(), len: e.len.to_u64(), kind: Error, message: "${e.title}: ${e.text}" }))
			}
		}
		NoItems => []
	}

shifted : Editor.Mark, Editor.Edit -> Editor.Mark
shifted = |m, e| { ..m, start: moved(m.start, e), end: moved(m.end, e) }

# A place after an edit. A place inside of the removed text goes to the start of the edit.
moved : U64, Editor.Edit -> U64
moved = |at, e| {
	removed_end = e.at + e.removed.count_utf8_bytes()
	if at <= e.at {
		at
	} else if at < removed_end {
		e.at
	} else {
		at - e.removed.count_utf8_bytes() + e.added.count_utf8_bytes()
	}
}

line_starts : Str -> List(U64)
line_starts = |text| {
	var $starts = [0]
	var $at = 0
	for b in text.to_utf8() {
		$at = $at + 1
		if b == '\n' {
			$starts = $starts.append($at)
		}
	}
	$starts
}

place_at : List(U64), { line : U64, col : U64, .. } -> U64
place_at = |starts, at| (starts.get(at.line - 1) ?? (starts.last() ?? 0)) + at.col - 1

mark : List(U64), Document.Place -> Editor.Mark
mark = |starts, r| {
	start = place_at(starts, r)
	{ start, end: start + U64.max(r.len, 1), kind: r.kind, message: r.message }
}

expect [2, 3, 4, 5, 6].map(|at| moved(at, { at: 3, removed: "ab", added: "xyz" })) == [2, 3, 3, 6, 7]

expect {
	d = Document.open("a.rocl", "x : A\nx = A.new({})\n\tb = (\n", Writable)
	fixed = d.edit({ at: 25, removed: "(", added: "A.at(1)" })
	d.problems().len() == 1 and fixed.problems() == [] and fixed.is_unsaved() and d.position(25) == { line: 3, col: 6 }
}

# A report about the text before an edit is at the same characters after it.
expect {
	d = Document.open("a.roc", "a\nb = c\n", Writable)
	typed = d.edit({ at: 0, removed: "", added: "zz\n" }).check("a\nb = c\n", [{ line: 2, col: 5, len: 1, kind: Error, message: "" }])
	typed.problems().map(|m| (m.start, m.end)) == [(9, 10)] and typed.checked != typed.text
}
