import core.Editor
import rocl.Doc
import Document
import Outline

## The open game: its documents, the one selection and the one history.
##
## - The selection is the caret of the active document. The selected item is the item at the caret.
## - A step of the history changes one file or more. `undo` first shows a step that is in a file
##   that the author does not look at, and takes it back at the second call.
## - A document stays in the session when its tab is closed, so no text is lost and each step of
##   the history has its text.
Session :: { docs : List(Document), tabs : List(Str), active : Str, past : List(Step), future : List(Step), limit_bytes : U64 }.{

	Change : { path : Str, edit : Editor.Edit }

	## Whether a change joins the step before it. `Typed`: letters up to the end of a word, as
	## `Editor.History`. `Drag(key)`: all changes with this key, until `pause`. `Alone`: never.
	Joins : [Typed, Drag(Str), Alone]

	## What `undo` or `redo` did: `Showed` a step in another file and changed nothing, or `Did` it.
	Moved : { session : Session, did : [Nothing, Showed(Str), Did(Str)] }

	new : {} -> Session
	new = |{}| Session.with_limit(64 * 1024 * 1024)

	## A session whose history holds at most about `limit_bytes` of text. The oldest steps go first.
	with_limit : U64 -> Session
	with_limit = |limit_bytes| { docs: [], tabs: [], active: "", past: [], future: [], limit_bytes }

	documents : Session -> List(Document)
	documents = |s| s.docs

	document : Session, Str -> Try(Document, [NotOpen])
	document = |s, path| s.docs.find_first(|d| d.path == path).map_err(|_| NotOpen)

	active : Session -> Try(Document, [NotOpen])
	active = |s| s.document(s.active)

	tabs : Session -> List(Str)
	tabs = |s| s.tabs

	## The selected item: its file and its number in `Doc.items`.
	selected : Session -> Try({ path : Str, item : U64 }, [NoItem])
	selected = |s| {
		d = s.active() ? |_| NoItem
		d.item().map_ok(|item| { path: d.path, item })
	}

	## Adds a file that was just read and shows it. A file that is open keeps its text.
	open : Session, Str, Str, { is_read_only : Bool } -> Session
	open = |s, path, text, how| {
		docs = if (s.document(path).is_ok()) s.docs else s.docs.append(Document.open(path, text, how))
		{ ..s, docs }.show(path)
	}

	## Makes an open document the active one, in a tab.
	show : Session, Str -> Session
	show = |s, path|
		if s.document(path).is_ok() {
			{ ..s, active: path, tabs: if (s.tabs.contains(path)) s.tabs else s.tabs.append(path) }
		} else {
			s
		}

	## Closes the tab. The document stays, with its text.
	close_tab : Session, Str -> Session
	close_tab = |s, path| {
		at = s.tabs.find_first_index(|t| t == path) ?? 0
		left = s.tabs.drop_if(|t| t == path)
		next = left.get(at) ?? (left.last() ?? "")
		{ ..s, tabs: left, active: if (s.active == path) next else s.active }
	}

	select : Session, Str, Editor.Selection -> Session
	select = |s, path, selection| s.update(path, |d| { ..d, selection })

	## Shows the file and puts the caret at the start of an item.
	select_item : Session, Str, U64 -> Session
	select_item = |s, path, item|
		match s.document(path) {
			Ok({ items: Items(doc), .. }) =>
				match Outline.start(doc, item) {
					Ok(caret) => s.show(path).select(path, { anchor: caret, caret })
					Err(NoItem) => s
				}
			_ => s
		}

	## An edit of the author in the code editor.
	typed : Session, Str, Editor.Edit -> Session
	typed = |s, path, change| s.edit("typing in ${path}", [{ path, edit: change }], Typed) ?? s

	## One step of the history. The files must be open. The edits are in order: each one is at a
	## place of the text that the edits before it made. `label` says what the step did, as
	## "moved `lamp` in Yard.rocl".
	edit : Session, Str, List(Session.Change), Session.Joins -> Try(Session, [NotOpen(Str), ReadOnly(Str)])
	edit = |s, label, changes, joins| {
		kept = changes.drop_if(|c| c.edit.removed == c.edit.added)
		for c in kept {
			d = s.document(c.path) ? |_| NotOpen(c.path)
			if d.is_read_only {
				return Err(ReadOnly(c.path))
			}
		}
		if kept.is_empty() {
			return Ok(s)
		}
		before = place(s, kept)
		changed = apply(s, kept)
		step = { label, changes: kept, joins, before, after: place(changed, kept) }
		past = match s.past.last() {
			Ok(last) =>
				match join(last, step) {
					Ok(joined) => s.past.drop_last(1).append(joined)
					Err(Apart) => s.past.append(step)
				}
			Err(_) => s.past.append(step)
		}
		Ok({ ..changed, past: within(past, s.limit_bytes), future: [] })
	}

	## Ends the step: the next edit starts a new one. Call it at the end of a drag and at a save.
	pause : Session -> Session
	pause = |s|
		match s.past.last() {
			Ok(last) => { ..s, past: s.past.drop_last(1).append({ ..last, joins: Alone }) }
			Err(_) => s
		}

	undo : Session -> Session.Moved
	undo = |s|
		match s.past.last() {
			Ok(step) =>
				if is_in_view(s, step) {
					back = step.changes.fold([], |list, c| list.prepend({ ..c, edit: Editor.invert(c.edit) }))
					undone = apply({ ..s.pause(), past: s.past.drop_last(1), future: s.future.append({ ..step, joins: Alone }) }, back)
					{ session: undone.select(step.before.path, step.before.selection), did: Did(step.label) }
				} else {
					{ session: s.reveal(step.after), did: Showed(step.label) }
				}
			Err(_) => { session: s, did: Nothing }
		}

	redo : Session -> Session.Moved
	redo = |s|
		match s.future.last() {
			Ok(step) =>
				if is_in_view(s, step) {
					redone = apply({ ..s, past: s.past.append(step), future: s.future.drop_last(1) }, step.changes)
					{ session: redone.select(step.after.path, step.after.selection), did: Did(step.label) }
				} else {
					{ session: s.reveal(step.before), did: Showed(step.label) }
				}
			Err(_) => { session: s, did: Nothing }
		}

	## The file on the disk has `text` now. A document without unsaved text takes it, as a step.
	## One with unsaved text keeps its own until `take_disk` or `keep_mine`.
	disk_changed : Session, Str, Str -> Session
	disk_changed = |s, path, text|
		match s.document(path) {
			Ok(d) =>
				if text == d.disk or text == d.text {
					s.update(path, |old| { ..old, disk: text, outside: Same })
				} else if d.is_unsaved() {
					s.update(path, |old| { ..old, outside: Changed(text) })
				} else {
					s.replace("${path} changed on the disk", path, text)
				}
			Err(NotOpen) => s
		}

	disk_removed : Session, Str -> Session
	disk_removed = |s, path| s.update(path, |d| { ..d, outside: Removed })

	## Answers `outside`: the text of the disk comes into the document, as a step.
	take_disk : Session, Str -> Session
	take_disk = |s, path|
		match s.document(path) {
			Ok({ outside: Changed(text), .. }) => s.replace("took the text of ${path} from the disk", path, text)
			_ => s
		}

	## Answers `outside`: the document stays as it is, and the next save writes it.
	keep_mine : Session, Str -> Session
	keep_mine = |s, path|
		s.update(
			path,
			|d|
				match d.outside {
					Changed(text) => { ..d, disk: text, outside: Same }
					Removed => { ..d, disk: "", outside: Same }
					Same => d
				},
		)

	## The file on the disk has `text` after a save. The author may have typed since.
	saved : Session, Str, Str -> Session
	saved = |s, path, text| s.pause().update(path, |d| { ..d, disk: text, outside: Same })

	## Brings back a text that was not saved when the IDE ended. `disk` is what the file had then.
	restore : Session, { path : Str, disk : Str, text : Str } -> Session
	restore = |s, lost|
		match s.document(lost.path) {
			Ok(d) => {
				now = d.disk
				restored = s.edit("restored ${lost.path}", [{ path: lost.path, edit: Editor.change(d.text, lost.text) }], Alone) ?? s
				if (now == lost.disk) restored else restored.update(lost.path, |r| { ..r, disk: lost.disk, outside: Changed(now) })
			}
			Err(NotOpen) => s
		}

	## The unsaved texts, for the copy that survives a crash.
	unsaved : Session -> List({ path : Str, disk : Str, text : Str })
	unsaved = |s| s.docs.keep_if(|d| d.is_unsaved()).map(|d| { path: d.path, disk: d.disk, text: d.text })

	## The session with a change of one document that is no step of the history.
	update : Session, Str, (Document -> Document) -> Session
	update = |s, path, change| { ..s, docs: s.docs.map(|d| if (d.path == path) change(d) else d) }

	## Shows a place.
	reveal : Session, Session.Place -> Session
	reveal = |s, at| s.show(at.path).select(at.path, at.selection)

	Place : { path : Str, selection : Editor.Selection }

	# A step that makes the document and the disk the same.
	replace : Session, Str, Str, Str -> Session
	replace = |s, label, path, text|
		match s.document(path) {
			Ok(d) => {
				changed = s.edit(label, [{ path, edit: Editor.change(d.text, text) }], Alone) ?? s
				changed.update(path, |now| { ..now, disk: text, outside: Same })
			}
			Err(NotOpen) => s
		}
}

Step : { label : Str, changes : List(Session.Change), joins : Session.Joins, before : Session.Place, after : Session.Place }

is_in_view : Session, Step -> Bool
is_in_view = |s, step| step.changes.any(|c| c.path == s.active)

# The texts after `changes`, each with the caret at the end of its last change.
apply : Session, List(Session.Change) -> Session
apply = |s, changes|
	changes.fold(
		s,
		|now, c| {
			caret = c.edit.at + c.edit.added.count_utf8_bytes()
			now.update(c.path, |d| { ..d.edit(c.edit), selection: { anchor: caret, caret } })
		},
	)

# The selection in the active file when a change is there, else in the file of the first change.
place : Session, List(Session.Change) -> Session.Place
place = |s, changes| {
	path = if (changes.any(|c| c.path == s.active)) s.active else changes.first().map_ok(|c| c.path) ?? ""
	{ path, selection: s.document(path).map_ok(|d| d.selection) ?? { anchor: 0, caret: 0 } }
}

join : Step, Step -> Try(Step, [Apart])
join = |last, step|
	match (last.joins, step.joins, last.changes, step.changes) {
		(Typed, Typed, [a], [b]) =>
			if a.path == b.path {
				edit = Editor.join(a.edit, b.edit)?
				Ok({ ..last, changes: [{ ..a, edit }], after: step.after })
			} else {
				Err(Apart)
			}
		(Drag(a), Drag(b), _, _) => if (a == b) Ok({ ..last, label: step.label, changes: squeezed(last.changes, step.changes), after: step.after }) else Err(Apart)
		_ => Err(Apart)
	}

# The changes of a drag, which writes the same places again and again: a change of what the last
# change of the same number wrote takes its place.
squeezed : List(Session.Change), List(Session.Change) -> List(Session.Change)
squeezed = |old, new| {
	is_same = |(a, b)| a.path == b.path and a.edit.at == b.edit.at and a.edit.added == b.edit.removed
	if old.len() == new.len() and old.len() == 1 and List.map2(old, new, |a, b| (a, b)).all(is_same) {
		List.map2(old, new, |a, b| { ..b, edit: { ..b.edit, removed: a.edit.removed } })
	} else {
		old.concat(new)
	}
}

# The bytes of a step besides its texts, about.
step_bytes : U64
step_bytes = 200

size_bytes : Step -> U64
size_bytes = |step| step.changes.fold(step_bytes, |sum, c| sum + c.edit.removed.count_utf8_bytes() + c.edit.added.count_utf8_bytes())

# The newest steps that fit the limit, at least one.
within : List(Step), U64 -> List(Step)
within = |steps, limit_bytes| {
	var $bytes = 0
	for step in steps {
		$bytes = $bytes + size_bytes(step)
	}
	var $drop = 0
	while $bytes > limit_bytes and $drop + 1 < steps.len() {
		$bytes = $bytes - (steps.get($drop).map_ok(size_bytes) ?? 0)
		$drop = $drop + 1
	}
	steps.drop_first($drop)
}

items_of : Document -> Doc
items_of = |d|
	match d.items {
		Items(doc) => doc
		NoItems => Doc.read(d.text)
	}

count : U64 -> List(U64)
count = |n| List.repeat({}, n).map_with_index(|_, i| i)

writable : { is_read_only : Bool }
writable = { is_read_only: Bool.False }

two : Session
two = Session.new({}).open("a.rocl", "a = 1\n", writable).open("b.roc", "b = 1\n", writable)

insert : U64, Str -> Editor.Edit
insert = |at, added| { at, removed: "", added }

text_of : Session, Str -> Str
text_of = |s, path| s.document(path).map_ok(|d| d.text) ?? "not open"

# The step is in another file: the first undo shows it, the second takes it back. The same for redo.
expect {
	typed = two.typed("b.roc", insert(5, "2")).typed("b.roc", insert(6, "3")).show("a.rocl")
	first = typed.undo()
	second = first.session.undo()
	away = second.session.show("a.rocl")
	again = away.redo()
	last = again.session.redo()
	(first.did, first.session.active, text_of(first.session, "b.roc")) == (Showed("typing in b.roc"), "b.roc", "b = 123\n")
		and (second.did, text_of(second.session, "b.roc")) == (Did("typing in b.roc"), "b = 1\n")
		and (again.did, text_of(again.session, "b.roc")) == (Showed("typing in b.roc"), "b = 1\n")
		and (last.did, text_of(last.session, "b.roc")) == (Did("typing in b.roc"), "b = 123\n")
}

# A drag in two files is one step.
expect {
	move = |s, old, new|
		s.edit("moved a", [{ path: "a.rocl", edit: { at: 4, removed: old, added: new } }, { path: "b.roc", edit: { at: 4, removed: old, added: new } }], Drag("a")) ?? s
	dragged = move(move(two, "1", "2"), "2", "3")
	undone = dragged.undo().session
	(text_of(dragged, "a.rocl"), text_of(undone, "a.rocl"), text_of(undone, "b.roc"), undone.undo().did) == ("a = 3\n", "a = 1\n", "b = 1\n", Nothing)
}

# A drag of one number keeps only its first and last text.
expect {
	dragged = [2.U64, 3, 4].fold(two, |s, n| s.edit("moved a", [{ path: "a.rocl", edit: { at: 4, removed: (n - 1).to_str(), added: n.to_str() } }], Drag("a")) ?? s)
	dragged.past.map(|step| step.changes) == [[{ path: "a.rocl", edit: { at: 4, removed: "1", added: "4" } }]]
}

# The history stays after a save, and the limit drops the oldest steps.
expect two.typed("b.roc", insert(5, "2")).saved("b.roc", "b = 12\n").undo().did == Did("typing in b.roc")
expect {
	s = Session.with_limit(1000).open("b.roc", "", writable)
	full = count(20).fold(s, |now, _| now.pause().typed("b.roc", insert(0, "x")))
	full.past.len() == 4
}

# The disk: a file with no unsaved text takes the new text as a step. One with unsaved text keeps it.
expect {
	taken = two.disk_changed("b.roc", "b = 9\n")
	mine = two.typed("b.roc", insert(5, "2")).disk_changed("b.roc", "b = 9\n")
	asked = mine.active().map_ok(|d| (d.text, d.outside))
	took = mine.take_disk("b.roc")
	kept = mine.keep_mine("b.roc")
	text_of(taken, "b.roc") == "b = 9\n" and text_of(taken.undo().session, "b.roc") == "b = 1\n"
		and asked == Ok(("b = 12\n", Changed("b = 9\n")))
		and text_of(took, "b.roc") == "b = 9\n" and text_of(took.undo().session, "b.roc") == "b = 12\n"
		and kept.unsaved() == [{ path: "b.roc", disk: "b = 9\n", text: "b = 12\n" }]
}

# A text comes back after a crash, also when the file changed since.
expect {
	lost = { path: "b.roc", disk: "b = 0\n", text: "b = 05\n" }
	back = two.restore(lost)
	back.unsaved() == [lost] and back.active().map_ok(|d| d.outside) == Ok(Changed("b = 1\n"))
}

# A click in the outline moves the caret, and the caret says which item is selected.
expect {
	s = Session.new({}).open("y.rocl", "y : A\ny = A.new({})\n\tb = A.at(1)\n\tA.at(2)\n", writable)
	clicked = s.select_item("y.rocl", 3)
	clicked.selected() == Ok({ path: "y.rocl", item: 3 }) and clicked.active().map_ok(|d| d.selection.caret) == Ok(34)
}

# Any edits in two files: undo to the start gives the first texts, redo to the end the last ones.
expect {
	run = |s, move|
		count(200).fold(
			s,
			|now, _| {
				moved = move(now)
				moved.session
			},
		)
	count(40).all(
		|seed| {
			random = |n, i| ((seed * 7919 + i * 104729 + 12345) * 2654435761 // 65536) % n
			edited = count(30).fold(
				two,
				|s, i| {
					path = if (random(3, i) == 0) "a.rocl" else "b.roc"
					size = text_of(s, path).count_utf8_bytes()
					at = random(size + 1, i + 100)
					len = U64.min(random(4, i + 200), size - at)
					removed = Str.from_utf8_lossy(text_of(s, path).to_utf8().sublist({ start: at, len }))
					added = ["x", "\n\t", "(", "", "\"", "= A.b(1)"].get(random(6, i + 300)) ?? ""
					s.typed(path, { at, removed, added })
				},
			)
			start = run(edited, |s| s.undo())
			end = run(start, |s| s.redo())
			same_as_read = end.docs.all(|d| Outline.rows(items_of(d)) == Outline.rows(Doc.read(d.text)))
			(text_of(start, "a.rocl"), text_of(start, "b.roc")) == ("a = 1\n", "b = 1\n")
				and text_of(end, "a.rocl") == text_of(edited, "a.rocl") and text_of(end, "b.roc") == text_of(edited, "b.roc") and same_as_read
		},
	)
}
