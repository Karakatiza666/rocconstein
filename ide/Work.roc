import core.Codec
import core.Ctx
import core.Editor
import core.Io
import core.Stored
import pf.Desktop
import pf.File
import pf.Process
import pf.Task
import preview.Target
import session.Check
import session.Play
import session.Session
import Command
import Packs
import State

## What the IDE does with the disk, `boink` and the stored state, and the commands.
Work :: [].{

	## Opens the folder of the arguments, else the folder of the last run.
	start! : Str, Ctx(State.Model) => {}
	start! = |args, ctx|
		ctx.run!(
			|io| {
				given = args.split_on("\n").first() ?? ""
				root = if (given == "") io.load!(last_root).map_err(|_| None) ?? "" else given
				if (root == "") Ok({}) else open_root!(io, root)
			},
		)

	run! : Command, State.Model, Ctx(State.Model) => State.Model
	run! = |command, s, ctx| {
		match command {
			OpenFolder => {
				ctx.run!(pick_root!)
				s
			}
			Save => {
				ctx.run!(|io| save!(io, [s.session.active_path()]))
				s
			}
			SaveAll => {
				ctx.run!(|io| save!(io, s.session.unsaved().map(|d| d.path)))
				s
			}
			CloseTab => { ..s, session: s.session.close_tab(s.session.active_path()) }
			Undo => moved(s, "Undo", s.session.undo())
			Redo => moved(s, "Redo", s.session.redo())
			NextTab => tab_beside(s, 1)
			PreviousTab => tab_beside(s, s.session.tabs().len() - 1)
			NextProblem => {
				ctx.run!(|io| go_to_problem!(io, Forward))
				s
			}
			PreviousProblem => {
				ctx.run!(|io| go_to_problem!(io, Back))
				s
			}
			Check => {
				ctx.latest!("check", check!)
				s
			}
			Run => {
				# One key: a second Run cannot start a second server.
				if s.play.is_on() {
					ctx.run!(show_page!)
				} else {
					ctx.first!("play", play!)
				}
				s
			}
			Stop => {
				ctx.cancel!("play")
				if (s.play.is_on()) stopped(s) else s
			}
			ShowWorld => { ..s, side: "world" }
			ShowPreview => { ..s, side: "preview" }
			ShowTable => { ..s, side: "table" }
		}
	}

	## Shows a text in the editor, and reads it when it is not open. An asset goes to the preview.
	open! : Str, Ctx(State.Model) => {}
	open! = |path, ctx| {
		is_asset = Target.kind_of(path).is_ok()
		if !is_asset {
			ctx.focus!("#editor")
		}
		ctx.run!(
			|io|
				if is_asset {
					io.write!(|s| { ..s, side: "preview", preview: { ..s.preview, chosen: { path, beside: State.beside(s.session) }, model: "", motion: "" } })
					Ok({})
				} else {
					io.write!(|s| { ..s, preview: { ..s.preview, chosen: { path: "", beside: "" } } })
					open_file!(io, path)
				},
		)
	}

	## Shows a place that a problem names.
	go_to! : State.Problem, Ctx(State.Model) => {}
	go_to! = |problem, ctx| {
		ctx.focus!("#editor")
		ctx.run!(|io| go_to_place!(io, problem))
	}

	## Brings back the unsaved texts of the last run.
	restore! : Ctx(State.Model) => {}
	restore! = |ctx| ctx.run!(restore_lost!)

	## Writes the file of the map after a drag, for the game that runs. No check runs: the panel and the game
	## tell the faults of a map, and a check of the whole game would slow the picture down.
	save_map! : Ctx(State.Model) => {}
	save_map! = |ctx|
		ctx.first!(
			"save map",
			|io| {
				(path, saves) = io.read!(|s| (s.world.plan.path, s.world.plan.saves))
				_ = save_files!(io, [path])?
				# The last write: the block of the timer goes, and this task with it.
				io.write!(|s| { ..s, world: { ..s.world, plan: s.world.plan.ended(saves) } })
				Ok({})
			},
		)

	## Stores the unsaved texts and the layout.
	keep! : Ctx(State.Model) => {}
	keep! = |ctx| ctx.first!("keep", store!)

	## The same before the IDE ends, when no task runs any more.
	keep_now! : State.Model, Ctx(State.Model) => {}
	keep_now! = |s, ctx| {
		if s.root != "" {
			ctx.store!(kept_of(s.root), State.kept(s), |_| |m| m)
		}
	}
}

last_root : Stored(Str)
last_root = Stored.local("folder", Codec.text)

# One value, so that a write that began earlier cannot put an old half on a new one.
kept_of : Str -> Stored(State.Kept)
kept_of = |root| Stored.local("session ${root}", Codec.json({}))

say! : Io(State.Model), Str => {}
say! = |io, message| io.write!(|s| { ..s, message })

restore_lost! : Io(State.Model) => Try({}, [Canceled])
restore_lost! = |io| {
	for lost in io.read!(|s| s.lost) {
		match read!(io, lost.path) {
			Ok(_) => {}
			Err(Canceled) => return Err(Canceled)
			# A file that is gone comes back with its text unsaved.
			Err(_) => io.write!(|s| { ..s, session: s.session.open(lost.path, "", Writable) })
		}
		io.write!(|s| { ..s, session: s.session.restore(lost), lost: s.lost.drop_if(|other| other.path == lost.path), message: "Restored ${lost.path}" })
	}
	Ok({})
}

# ---------------------------------------------------------------- the folder

pick_root! : Io(State.Model) => Try({}, [Canceled])
pick_root! = |io|
	match File.pick_dir!(io, "Open the folder of a game") {
		Ok(Picked(root)) => open_root!(io, root)
		Ok(Dismissed) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			say!(io, "The folder chooser failed: ${why(e)}")
			Ok({})
		}
	}

open_root! : Io(State.Model), Str => Try({}, [Canceled])
open_root! = |io, given| {
	root = if (given.ends_with("/") and given != "/") given.drop_suffix("/") else given
	# The texts of the folder that was open are stored before it goes.
	store!(io)?
	# The game of that folder ends.
	io.cancel!("play")
	found = scan!(io, root)?
	kept = io.load!(kept_of(root)) ?? State.kept(State.new({}))
	layout = kept.layout
	var $state = { ..State.new({}), root, files: found.files, dirs: found.dirs, lost: kept.lost, panes: layout.panes, side: layout.side, message: found.message }
	for path in layout.tabs {
		match File.read!(io, join_path(root, path)) {
			Ok(bytes) => {
				$state = with_file($state, path, bytes)
			}
			Err(Canceled) => return Err(Canceled)
			# The file is gone since the last run.
			Err(_) => {}
		}
	}
	# One write: a copy of a folder that is half open would lose the other tabs.
	opened = $state
	io.write!(|_| { ..opened, session: opened.session.show(layout.active) })
	_ = io.store!(last_root, root)
	io.latest!("watch", watch!)
	io.latest!("packs", Packs.load!)
	Ok({})
}

# More folders than a game has: the author opened a wrong folder.
most_dirs : U64
most_dirs = 400

is_source : Str -> Bool
is_source = |name| [".rocl", ".roc", ".wgsl"].any(|end| name.ends_with(end)) or Target.kind_of(name).is_ok()

# Folders of tools and of built files.
is_skipped : Str -> Bool
is_skipped = |name| name.starts_with(".") or ["node_modules", "zig-out", "target", "dist"].contains(name)

join_path : Str, Str -> Str
join_path = |dir, name| if (dir == "") name else "${dir}/${name}"

# The files of the list below `root` and their folders. A link to a folder is not followed.
scan! : Io(State.Model), Str => Try({ files : List(Str), dirs : List(Str), message : Str }, [Canceled])
scan! = |io, root| {
	var $files = []
	var $dirs = []
	var $message = ""
	var $todo = [""]
	while !$todo.is_empty() and $dirs.len() < most_dirs {
		dir = $todo.first() ?? ""
		$todo = $todo.drop_first(1)
		match File.list!(io, join_path(root, dir)) {
			Ok(entries) => {
				$dirs = $dirs.append(dir)
				for e in entries {
					path = join_path(dir, e.name)
					if e.kind == Dir and !is_skipped(e.name) {
						$todo = $todo.append(path)
					} else if e.kind != Dir and is_source(e.name) and !is_skipped(e.name) {
						$files = $files.append(path)
					}
				}
			}
			Err(Canceled) => return Err(Canceled)
			Err(e) => {
				$message = "${join_path(root, dir)} is not readable: ${why(e)}"
			}
		}
	}
	if !$todo.is_empty() {
		$message = "The folder has more than ${most_dirs.to_str()} folders. The files of the others are not in the list."
	}
	Ok({ files: $files, dirs: $dirs, message: $message })
}

# ---------------------------------------------------------------- files

open_file! : Io(State.Model), Str => Try({}, [Canceled])
open_file! = |io, path|
	match read!(io, path) {
		Ok(_) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			say!(io, "${path} did not open: ${why(e)}")
			Ok({})
		}
	}

# Reads a file into the session, if it is not there, and shows it.
read! : Io(State.Model), Str => Try({}, File.Err)
read! = |io, path| {
	if io.read!(|s| s.session.document(path).is_ok()) {
		io.write!(|s| { ..s, session: s.session.show(path) })
		return Ok({})
	}
	bytes = File.read!(io, join_path(io.read!(|s| s.root), path))?
	io.write!(|s| with_file(s, path, bytes))
	Ok({})
}

with_file : State.Model, Str, List(U8) -> State.Model
with_file = |s, path, bytes| {
	(text, access) = match Str.from_utf8(bytes) {
		Ok(t) => (t, Writable)
		Err(_) => (Str.from_utf8_lossy(bytes), ReadOnly)
	}
	mine = |r| r.path == path
	{
		..s,
		session: s.session.open(path, text, access).update(path, |d| d.check(text, s.others.keep_if(mine).map(place_of))),
		others: s.others.drop_if(mine),
		message: if (access == ReadOnly) "${path} is not UTF-8, so it opens read only" else s.message,
	}
}

# Writes files, then runs the check. It never writes over a change that the author has not seen.
save! : Io(State.Model), List(Str) => Try({}, [Canceled])
save! = |io, paths| {
	if save_files!(io, paths)? {
		io.latest!("check", check!)
	}
	Ok({})
}

# Whether a file was written.
save_files! : Io(State.Model), List(Str) => Try(Bool, [Canceled])
save_files! = |io, paths| {
	saved = io.exclusive!(
		"save ${io.read!(|s| s.root)}",
		|c| {
			var $count = 0
			for path in paths {
				$count = $count + (if (save_file!(c, path)?) 1 else 0)
			}
			Ok($count)
		},
	)
	match saved {
		Ok(count) => {
			if count > 0 {
				store!(io)?
			}
			Ok(count > 0)
		}
		Err(Canceled) => Err(Canceled)
		Err(Failed(e)) => {
			say!(io, "Nothing was saved: ${e}")
			Ok(False)
		}
	}
}

# Whether the file was written.
save_file! : Io(State.Model), Str => Try(Bool, [Canceled, Failed(Str)])
save_file! = |io, path| {
	(root, found) = io.read!(|s| (s.root, s.session.document(path)))
	match found {
		Err(NotOpen) => Ok(Bool.False)
		Ok(d) => {
			if d.is_read_only {
				say!(io, "${path} is read only")
				return Ok(Bool.False)
			}
			file = join_path(root, path)
			on_disk = match File.read!(io, file) {
				Ok(bytes) => Str.from_utf8_lossy(bytes)
				Err(NotFound(_)) => d.disk
				Err(Canceled) => return Err(Canceled)
				Err(e) => {
					say!(io, "${path} was not saved: ${why(e)}")
					return Ok(Bool.False)
				}
			}
			if on_disk != d.disk and on_disk != d.text {
				io.write!(|s| { ..s, session: s.session.disk_changed(path, on_disk), message: "${path} was not saved, because it changed on the disk" })
				return Ok(Bool.False)
			}
			match File.write_text!(io, file, d.text) {
				Ok({}) => {
					io.write!(|s| { ..s, session: s.session.saved(path, d.text), message: "Saved ${path}" })
					Ok(Bool.True)
				}
				Err(Canceled) => Err(Canceled)
				Err(e) => {
					say!(io, "${path} was not saved: ${why(e)}")
					Ok(Bool.False)
				}
			}
		}
	}
}

# Follows the folders of the game. It starts again when a folder comes or goes.
watch! : Io(State.Model) => Try({}, [Canceled])
watch! = |io| {
	(root, dirs, open) = io.read!(|s| (s.root, s.dirs, s.session.documents().map(|d| d.path)))
	followed = Task.all!(
		io,
		dirs.map(
			|dir| |c|
				File.watch!(
					c,
					join_path(root, dir),
					|change, w|
						match change {
							Modified(name) => reread!(w, root, join_path(dir, name))
							Created(name) => {
								reread!(w, root, join_path(dir, name))?
								rescan!(w, root)
							}
							Removed(name) => {
								reread!(w, root, join_path(dir, name))?
								rescan!(w, root)
							}
							Overflow => rescan!(w, root)
						},
				),
		).append(
			|c| {
				# What changed before the watches started.
				for path in open {
					reread!(c, root, path)?
				}
				Ok({})
			},
		),
	)
	match followed {
		Ok(_) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(WatchErr(e)) => {
			say!(io, "The IDE does not see changes of other programs: ${why(e)}")
			Ok({})
		}
	}
}

rescan! : Io(State.Model), Str => Try({}, [Canceled])
rescan! = |io, root| {
	found = scan!(io, root)?
	is_same = io.read!(|s| s.dirs == found.dirs)
	io.write!(|s| { ..s, files: found.files, dirs: found.dirs })
	if !is_same {
		io.latest!("watch", watch!)
	}
	Ok({})
}

# Tells the session what an open file has on the disk.
reread! : Io(State.Model), Str, Str => Try({}, [Canceled])
reread! = |io, root, path| {
	if Target.kind_of(path).is_ok() {
		io.write!(|s| { ..s, preview: { ..s.preview, stamp: s.preview.stamp + 1 } })
		# The packs have the old file.
		if io.read!(|s| s.packs.names.any(|n| n.from == path)) {
			io.latest!("check", check!)
		}
		return Ok({})
	}
	if io.read!(|s| s.session.document(path).is_err()) {
		return Ok({})
	}
	match File.read!(io, join_path(root, path)) {
		Ok(bytes) => {
			text = Str.from_utf8_lossy(bytes)
			io.write!(|s| { ..s, session: s.session.disk_changed(path, text) })
			Ok({})
		}
		Err(NotFound(_)) => {
			io.write!(|s| { ..s, session: s.session.disk_removed(path) })
			Ok({})
		}
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			say!(io, "${path} changed and is not readable: ${why(e)}")
			Ok({})
		}
	}
}

# ---------------------------------------------------------------- boink check

check! : Io(State.Model) => Try({}, [Canceled])
check! = |io| {
	cmd = boink!(io, ["check"])
	# The check reads the disk, so its places belong to the texts there.
	seen = io.read!(|s| s.session.documents().map(|d| { path: d.path, text: d.disk }))
	io.write!(|s| { ..s, check: Running })
	match Process.run!(io, cmd) {
		Ok(output) => {
			reports = Check.reports(Str.from_utf8_lossy(output.stderr).concat(Str.from_utf8_lossy(output.stdout)))
			io.write!(
				|s| {
					session = seen.fold(s.session, |now, d| now.update(d.path, |old| old.check(d.text, reports.keep_if(|r| r.path == d.path).map(place_of))))
					{
						..s,
						session,
						others: reports.drop_if(|r| seen.any(|d| d.path == r.path)),
						check: if (output.code == 0) Passed else if (reports.is_empty()) NotStarted(last_line(output.stderr)) else Failed(reports.len()),
					}
				},
			)
			io.latest!("packs", Packs.load!)
			Ok({})
		}
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|s| { ..s, check: NotStarted(why_not(cmd, e)) })
			Ok({})
		}
	}
}

# `boink` with these arguments, in the folder of the game.
boink! : Io(State.Model), List(Str) => Process.Cmd
boink! = |io, args| {
	program: Desktop.env!(io, "BOINK") ?? "boink",
	args: args.concat(Desktop.env!(io, "ROC").map_ok(|path| ["--roc=${path}"]) ?? []),
	cwd: io.read!(|s| s.root),
}

why_not : Process.Cmd, Process.Err -> Str
why_not = |cmd, e|
	match e {
		NotFound(_) => "${cmd.program} is not in PATH (set BOINK)"
		Denied(path) => "${path} is not a program"
		ProcessIo(text) => text
		TooLarge(_) => "its output is too large"
		Canceled => "canceled"
	}

place_of : Check.Report -> { line : U64, col : U64, len : U64, kind : [Error, Warning, Info], message : Str }
place_of = |r| { line: r.line, col: r.col, len: r.len, kind: if (r.is_error) Error else Warning, message: "${r.title}: ${r.text}" }

last_line : List(U8) -> Str
last_line = |output| Str.from_utf8_lossy(output).trim().split_on("\n").last() ?? ""

# ---------------------------------------------------------------- the game that runs

# Saves all, and runs `boink dev` until Stop, or until it ends by itself. The game takes its text from
# the disk, so a file that is not saved would show the author another game than the editor.
play! : Io(State.Model) => Try({}, [Canceled])
play! = |io| {
	if io.read!(|s| s.root) == "" {
		say!(io, "Open the folder of a game to run it")
		return Ok({})
	}
	save!(io, io.read!(|s| s.session.unsaved().map(|d| d.path)))?
	if !io.read!(|s| s.session.unsaved().is_empty()) {
		io.write!(|s| { ..s, message: "The game did not start. ${s.message}" })
		return Ok({})
	}
	io.write!(|s| { ..s, play: Play.started, faults: [], message: "The game starts" })
	cmd = boink!(io, ["dev", "--stdio"])
	match Process.spawn!(io, cmd) {
		Ok(server) => follow!(io, server)
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|s| { ..s, play: Play.started.ended().0, message: "The game did not start: ${why_not(cmd, e)}" })
			Ok({})
		}
	}
}

# Reads what the server says. The end of this task ends the server.
follow! : Io(State.Model), Process.Proc => Try({}, [Canceled])
follow! = |io, server| {
	while True {
		match server.read_line!(io) {
			Ok(line) => {
				(play, news) = io.read!(|s| s.play).read(line)
				io.write!(|s| { ..s, play })
				match news {
					Nothing => {}
					Packed => io.latest!("packs", Packs.load!)
					Built({ reports, is_good, open }) => {
						io.write!(|s| { ..s, faults: if (is_good) [] else reports, message: if (is_good) "The game has the saved text" else "The game did not build. It keeps the last good build" })
						if is_good {
							io.latest!("packs", Packs.load!)
						}
						# Not in this task: the opener can run as long as the browser does.
						if open != "" {
							io.run!(show_page!)
						}
					}
					Crashed(text) => {
						report = Play.report(text, sources!(io)?)
						io.write!(|s| { ..s, faults: s.faults.append(report), message: "The game crashed: ${text}" })
					}
					Closed => {
						io.write!(stopped)
						return Ok({})
					}
				}
			}
			Err(Canceled) => return Err(Canceled)
			Err(_) => {
				(play, reason) = io.read!(|s| s.play).ended()
				io.write!(|s| { ..s, play, message: "The game ended: ${if (reason == "") "boink dev gives no reason" else reason}" })
				return Ok({})
			}
		}
	}
}

stopped : State.Model -> State.Model
stopped = |s| { ..s, play: Play.stopped, faults: [], message: "The game is stopped" }

# Opens the page of the game in the browser. A desktop game has a window and no page.
show_page! : Io(State.Model) => Try({}, [Canceled])
show_page! = |io| {
	play = io.read!(|s| s.play)
	if play.good == 0 or !Play.is_web(play.page) {
		return Ok({})
	}
	match Desktop.open!(io, play.page) {
		Ok({}) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(OpenFailed(e)) => {
			say!(io, "The browser did not open: ${e}. The game is at ${play.page}")
			Ok({})
		}
	}
}

# The code and the levels of the game, as the server has them.
sources! : Io(State.Model) => Try(List({ path : Str, text : Str }), [Canceled])
sources! = |io| {
	(root, files) = io.read!(|s| (s.root, s.files.keep_if(|f| f.ends_with(".roc") or f.ends_with(".rocl"))))
	var $texts = []
	for path in files {
		match File.read!(io, join_path(root, path)) {
			Ok(bytes) => {
				$texts = $texts.append({ path, text: Str.from_utf8_lossy(bytes) })
			}
			Err(Canceled) => return Err(Canceled)
			# It is gone since the build.
			Err(_) => {}
		}
	}
	Ok($texts)
}

# ---------------------------------------------------------------- the stored state

store! : Io(State.Model) => Try({}, [Canceled])
store! = |io| {
	(root, kept, key) = io.read!(|s| (s.root, State.kept(s), State.kept_key(s.session, s.panes, s.side, s.lost)))
	if root == "" {
		return Ok({})
	}
	is_written = io.store!(kept_of(root), kept).is_ok()
	io.write!(|s| { ..s, stored: key, message: if (is_written) s.message else "The copy of the unsaved text was not written. Save your files." })
	Ok({})
}

# ---------------------------------------------------------------- commands

moved : State.Model, Str, Session.Moved -> State.Model
moved = |s, name, m| {
	message = match m.did {
		Nothing => "Nothing to ${name.with_ascii_lowercased()}"
		Showed(label) => "${name}: ${label}. Press again to ${name.with_ascii_lowercased()}"
		Did(label) => "${name}: ${label}"
	}
	{ ..s, session: m.session, message }
}

tab_beside : State.Model, U64 -> State.Model
tab_beside = |s, by| {
	tabs = s.session.tabs()
	if tabs.is_empty() {
		s
	} else {
		at = tabs.find_first_index(|t| t == s.session.active_path()) ?? 0
		{ ..s, session: s.session.show(tabs.get((at + by) % tabs.len()) ?? "") }
	}
}

go_to_problem! : Io(State.Model), [Forward, Back] => Try({}, [Canceled])
go_to_problem! = |io, way| {
	(problems, active, at) = io.read!(
		|s| {
			d = s.session.active()
			(State.problems(s.session, s.others, s.faults), s.session.active_path(), d.map_ok(|doc| doc.position(doc.selection.caret)) ?? { line: 0, col: 0 })
		},
	)
	is_after = |p| p.line > at.line or (p.line == at.line and p.col > at.col)
	is_before = |p| p.line < at.line or (p.line == at.line and p.col < at.col)
	placed = problems.drop_if(|p| p.path == "")
	here = placed.keep_if(|p| p.path == active)
	elsewhere = placed.drop_if(|p| p.path == active)
	# The rest of this file, then the other files, then this file from its other end.
	order = if (way == Forward) here.keep_if(is_after).concat(elsewhere).concat(here) else here.concat(elsewhere).concat(here.keep_if(is_before))
	match if (way == Forward) order.first() else order.last() {
		Ok(problem) => go_to_place!(io, problem)
		Err(_) => {
			say!(io, if (problems.is_empty()) "No problems" else "No problem has a place in a file")
			Ok({})
		}
	}
}

go_to_place! : Io(State.Model), State.Problem => Try({}, [Canceled])
go_to_place! = |io, problem| {
	if problem.path == "" {
		return Ok({})
	}
	open_file!(io, problem.path)?
	io.write!(
		|s|
			match s.session.document(problem.path) {
				Ok(d) => {
					start = d.offset({ line: problem.line, col: problem.col })
					{ ..s, session: s.session.select(problem.path, { anchor: start + problem.len, caret: start }) }
				}
				Err(NotOpen) => s
			},
	)
	Ok({})
}

why : File.Err -> Str
why = |e|
	match e {
		NotFound(path) => "${path} is not there"
		Denied(path) => "no permission for ${path}"
		FileIo(text) => text
		TooLarge(_) => "it is too large"
		BadUtf8 => "it is not UTF-8"
		Canceled => "canceled"
	}
