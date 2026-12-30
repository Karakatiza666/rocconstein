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
## | `revision` | goes up with each change of the text, so a panel knows when its picture is old |
## | `selection` | the caret; the selected item is the one at the caret |
## | `reports` | the problems of `boink check`, moved along with each edit |
## | `checked` | the revision that `reports` belong to |
Document := {
	path : Str,
	text : Str,
	disk : Str,
	outside : Outside,
	items : [Items(Doc), NoItems],
	spans : List(Editor.Span),
	revision : U64,
	selection : Editor.Selection,
	reports : List(Editor.Mark),
	checked : U64,
	is_read_only : Bool,
}.{

	Outside : [Same, Changed(Str), Removed]

	open : Str, Str, { is_read_only : Bool } -> Document
	open = |path, text, { is_read_only }| {
		path,
		text,
		disk: text,
		outside: Same,
		items: if (path.ends_with(".rocl")) Items(Doc.read(text)) else NoItems,
		spans: Paint.spans(text.to_utf8()),
		revision: 0,
		selection: { anchor: 0, caret: 0 },
		reports: [],
		checked: 0,
		is_read_only,
	}

	is_unsaved : Document -> Bool
	is_unsaved = |d| d.text != d.disk

	edit : Document, Editor.Edit -> Document
	edit = |d, e| {
		text = Editor.apply(d.text, e)
		{
			..d,
			text,
			items: match d.items {
				Items(doc) => Items(Doc.change(doc, { at: e.at, remove: e.removed.count_utf8_bytes(), insert: e.added }))
				NoItems => NoItems
			},
			spans: Paint.spans(text.to_utf8()),
			revision: d.revision + 1,
			reports: d.reports.map(|m| { ..m, start: moved(m.start, e), end: moved(m.end, e) }),
		}
	}

	## The errors of the reader, then the problems of `boink check`.
	problems : Document -> List(Editor.Mark)
	problems = |d|
		match d.items {
			Items(doc) => {
				starts = line_starts(d.text)
				Doc.errors(doc).map(|e| mark(starts, { line: e.line.to_u64(), col: e.col.to_u64(), len: e.len.to_u64(), kind: Error, message: "${e.title}: ${e.text}" })).concat(d.reports)
			}
			NoItems => d.reports
		}

	## The document with new reports of `boink check` about the text of `revision`.
	check : Document, U64, List({ line : U64, col : U64, len : U64, kind : [Error, Warning, Info], message : Str }) -> Document
	check = |d, revision, reports| {
		starts = line_starts(d.text)
		{ ..d, reports: reports.map(|r| mark(starts, r)), checked: revision }
	}

	## The line and the column of a place, both from 1, the column in bytes.
	position : Document, U64 -> { line : U64, col : U64 }
	position = |d, at| {
		before = d.text.to_utf8().take_first(at)
		line_at = before.find_last_index(|b| b == '\n').map_ok(|i| i + 1) ?? 0
		{ line: before.count_if(|b| b == '\n') + 1, col: at - line_at + 1 }
	}

	## The number of the selected item in `Doc.items`.
	item : Document -> Try(U64, [NoItem])
	item = |d|
		match d.items {
			Items(doc) => Outline.at(doc, d.selection.caret)
			NoItems => Err(NoItem)
		}
}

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

mark : List(U64), { line : U64, col : U64, len : U64, kind : [Error, Warning, Info], message : Str } -> Editor.Mark
mark = |starts, r| {
	start = (starts.get(r.line - 1) ?? (starts.last() ?? 0)) + r.col - 1
	{ start, end: start + U64.max(r.len, 1), kind: r.kind, message: r.message }
}

expect [2, 3, 4, 5, 6].map(|at| moved(at, { at: 3, removed: "ab", added: "xyz" })) == [2, 3, 3, 6, 7]

expect {
	d = Document.open("a.rocl", "x : A\nx = A.new({})\n\tb = (\n", { is_read_only: Bool.False })
	fixed = d.edit({ at: 25, removed: "(", added: "A.at(1)" })
	d.problems().len() == 1 and fixed.problems() == [] and fixed.is_unsaved() and d.position(25) == { line: 3, col: 6 }
}
