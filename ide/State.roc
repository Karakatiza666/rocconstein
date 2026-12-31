import core.Editor
import rocl.Doc
import preview.Names
import preview.Target
import rocco.RoccoAssets
import session.Check
import session.Document
import session.Outline
import session.Play
import session.Session
import world.Fields
import world.Grid
import Previews
import Scene

## The state of the window, and what the window shows of it.
State :: [].{

	## The model of Window.boink, which repeats these fields.
	##
	## | Field | Meaning |
	## |---|---|
	## | `root` | the folder of the game, `""` before one is open |
	## | `files`, `dirs` | its `.rocl` and `.roc` files, and the folders to watch, from `root` |
	## | `lost` | unsaved texts of the last run that the author has not decided about |
	## | `others` | the reports of `boink check` about files that are not open |
	## | `play` | the game that runs |
	## | `faults` | why its last build failed, and its crashes since |
	## | `side` | the panel at the right: `world` or `preview` |
	## | `world` | the world panel: its picture and its state |
	## | `fields` | the values of the selected item for the inspector |
	## | `grid` | the table view |
	## | `preview` | what the preview shows |
	## | `packs` | the names of the assets in the packs, why the packs are not readable, and the loads that run |
	## | `message` | the last thing that the IDE did or could not do |
	## | `stored` | the `kept_key` of what is stored |
	Model : {
		root : Str,
		files : List(Str),
		dirs : List(Str),
		session : Session,
		lost : List(Lost),
		check : Progress,
		others : List(Check.Report),
		play : Play,
		faults : List(Check.Report),
		panes : Panes,
		side : Str,
		world : Scene.World,
		outline : List(Outline.Row),
		fields : Fields,
		grid : Grid.State,
		preview : Previews.State,
		packs : Packs,
		message : Str,
		stored : Str,
	}

	Packs : { names : List(Names.Name), trouble : Str, branches : List(RoccoAssets.Branch) }

	Lost : { path : Str, disk : Str, text : Str }

	## The state of `boink check`.
	Progress : [NotRun, Running, Passed, Failed(U64), NotStarted(Str)]

	## The part of the width or the height that the first pane of each split has.
	Panes : { left : F64, files : F64, center : F64, upper : F64 }

	## What is kept for each folder.
	Layout : { tabs : List(Str), active : Str, panes : Panes, side : Str }

	Kept : { layout : Layout, lost : List(Lost) }

	Tab : { path : Str, name : Str, is_active : Bool, is_unsaved : Bool }

	Problem : { key : Str, path : Str, line : U64, col : U64, len : U64, message : Str, is_error : Bool, is_old : Bool }

	new : {} -> Model
	new = |{}| {
		root: "",
		files: [],
		dirs: [],
		session: Session.new({}),
		lost: [],
		check: NotRun,
		others: [],
		play: Play.stopped,
		faults: [],
		panes: { left: 0.18, files: 0.4, center: 0.6, upper: 0.78 },
		side: "world",
		world: Scene.world({}),
		outline: [],
		fields: Fields.none,
		grid: Grid.start,
		preview: Previews.start,
		packs: { names: [], trouble: "", branches: [] },
		message: "",
		stored: "",
	}

	## What the next start of the IDE gets.
	kept : Model -> Kept
	kept = |s| {
		layout: { tabs: s.session.tabs(), active: s.session.active_path(), panes: s.panes, side: s.side },
		lost: s.lost.concat(s.session.unsaved()),
	}

	## Changes when `kept` changes.
	kept_key : Session, Panes, Str, List(Lost) -> Str
	kept_key = |session, panes, side, lost| {
		texts = session.documents().map(|d| "${d.path}:${d.revision.to_str()}:${if (d.is_unsaved()) "unsaved" else ""}")
		Str.join_with(texts.concat(session.tabs()).concat([session.active_path(), Str.inspect(panes), side, lost.len().to_str()]), "\n")
	}

	files_shown : List(Str), Session, Str -> List(Tab)
	files_shown = |files, session, asset| files.map(|path| if (asset == "") tab(session, path, path) else { path, name: path, is_active: path == asset, is_unsaved: tab(session, path, path).is_unsaved })

	## The asset file that the author chose, `""` when another row of the outline is selected since.
	chosen : Previews.State, Session -> Str
	chosen = |preview, session| if (preview.chosen.beside == State.beside(session)) preview.chosen.path else ""

	## The place in the text that the author looks at.
	beside : Session -> Str
	beside = |session| "${session.active_path()} ${State.selected_row(session)}"

	## What the preview shows.
	target : Previews.State, Session, Packs -> Target
	target = |preview, session, packs| Target.of(State.chosen(preview, session), session, packs.names)

	tabs : Session -> List(Tab)
	tabs = |session| session.tabs().map(|path| tab(session, path, path.split_on("/").last() ?? path))

	text : Session -> Str
	text = |session| session.active().map_ok(|d| d.text) ?? ""

	selection : Session -> Editor.Selection
	selection = |session| session.active().map_ok(|d| d.selection) ?? { anchor: 0, caret: 0 }

	spans : Session -> List(Editor.Span)
	spans = |session| session.active().map_ok(|d| d.spans) ?? []

	marks : Session -> List(Editor.Mark)
	marks = |session| session.active().map_ok(|d| d.problems()) ?? []

	## What the Tab key types: what the file has.
	indent : Session -> Editor.Indent
	indent = |session|
		match session.active() {
			Ok({ items: Items(doc), .. }) =>
				match Doc.unit(doc) {
					Tab => Tabs
					Spaces(n) => Spaces(n.to_u8_wrap())
				}
			_ => Tabs
		}

	## What another program did to the active file.
	outside : Session -> Document.Outside
	outside = |session| session.active().map_ok(|d| d.outside) ?? Same

	outside_text : Session -> Str
	outside_text = |session| if (State.outside(session) == Removed) "This file is gone from the disk. A save writes it again." else "This file changed on the disk, and you have unsaved changes."

	lost_text : List(Lost) -> Str
	lost_text = |lost| "The IDE ended with unsaved changes in ${Str.join_with(lost.map(|l| l.path), ", ")}."

	## The key of a row of `outline`, and that of the selected row.
	row_key : Outline.Row -> Str
	row_key = |row| row.item.to_str()

	selected_row : Session -> Str
	selected_row = |session| session.selected().map_ok(|at| at.item.to_str()) ?? ""

	## Changes when `outline` does.
	outline_key : Session -> Str
	outline_key = |session| session.active().map_ok(|d| "${d.path} ${d.revision.to_str()}") ?? ""

	outline : Session -> List(Outline.Row)
	outline = |session| session.active().map_ok(|d| d.outline) ?? []

	## The problems of the open files, then those of `boink check` in other files, then those of the
	## game that runs which the check did not find.
	problems : Session, List(Check.Report), List(Check.Report) -> List(Problem)
	problems = |session, others, faults| {
		var $rows = []
		for d in session.documents() {
			reader = d.reader.len()
			var $i = 0
			for mark in d.problems() {
				at = d.position(mark.start)
				is_old = $i >= reader and d.checked != d.text
				$rows = $rows.append({ key: "", path: d.path, line: at.line, col: at.col, len: mark.end - mark.start, message: mark.message, is_error: mark.kind == Error, is_old })
				$i = $i + 1
			}
		}
		for r in others.concat(faults) {
			row = { key: "", path: r.path, line: r.line, col: r.col, len: r.len, message: "${r.title}: ${r.text}", is_error: r.is_error, is_old: Bool.False }
			if !$rows.any(|other| other.path == row.path and other.line == row.line and other.message == row.message) {
				$rows = $rows.append(row)
			}
		}
		$rows.take_first(most_problems).map_with_index(|r, i| { ..r, key: i.to_str() })
	}

	## "3 errors", with what `boink check` does.
	summary : Session, List(Check.Report), List(Check.Report), Progress -> Str
	summary = |session, others, faults, progress| {
		count = State.problems(session, others, faults).len()
		found = if (count == 0) "No problems" else if (count == 1) "1 problem" else "${count.to_str()} problems"
		check = match progress {
			NotRun => ""
			Running => " - boink check runs"
			Passed => " - boink check passes"
			Failed(_) => " - boink check failed"
			NotStarted(why) => " - boink check did not run: ${why}"
		}
		found.concat(check)
	}

	## "Yard.rocl:3:5  type mismatch: ...", with the first line of the message. A problem of the
	## whole game has the path `""` and shows no place.
	problem_text : Problem -> Str
	problem_text = |p| "${if (p.path == "") "" else "${p.path}:${p.line.to_str()}:${p.col.to_str()}  "}${if (p.is_old) "(before your last edit) " else ""}${p.message.split_on("\n").first() ?? ""}"

	## The file, the line and the column of the caret.
	place : Session -> Str
	place = |session|
		match session.active() {
			Ok(d) => {
				at = d.position(d.selection.caret)
				"${d.path}:${at.line.to_str()}:${at.col.to_str()}"
			}
			Err(_) => ""
		}
}

# More rows help nobody, and each one costs time at each key.
most_problems : U64
most_problems = 200

tab : Session, Str, Str -> State.Tab
tab = |session, path, name| {
	path,
	name,
	is_active: path == session.active_path(),
	is_unsaved: session.document(path).map_ok(|d| d.is_unsaved()) ?? Bool.False,
}
