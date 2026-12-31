import areas.Areas
import core.Io
import core.Writer
import pf.Desktop
import pf.File
import pf.Process
import rocl.Doc
import rocl.Forms
import rocl.Modules
import rocl.Project
import rocl.Report
import rocl.Words
import save.Save
import session.Session
import world.Panel
import world.Plan
import world.Shown

## The rows of the level of the active file, for the world panel. roc runs the level in a program
## with no window, as `rocl eval` does, with the texts of the editor in place of those on the disk.
Rows :: [].{

	## Changes when the rows can be old.
	key : Session -> Str
	key = |session| Str.join_with([session.active_path()].concat(session.documents().map(|d| "${d.path} ${d.revision.to_str()}")), "\n")

	## Moves the things to the new numbers at once, and asks roc after a pause. The next edit cancels
	## the run.
	read! : Session, Str, Shown.Known, Io({}), Writer(Panel) => Try({}, [Canceled])
	read! = |session, root, known, io, panel| {
		panel.write!(|p| p.follow(session))
		io.sleep!(pause_ms)?
		path = panel.read!(|p| p.path)
		match session.document(path) {
			Ok({ items: Items(doc), .. }) =>
				match level!(io, root, path, doc, session) {
					Ok(rows) => {
						panel.write!(|p| p.arrived(session, { path, doc, rows }, known))
						Ok({})
					}
					Err(Canceled) => Err(Canceled)
					Err(No(why)) => {
						panel.write!(|p| p.failed({ path, note: note_of(session, path, why) }))
						Ok({})
					}
				}
			_ => Ok({})
		}
	}

	## The map of the active file from its text at once, and from roc after a pause when a part of it is code.
	map! : Session, Str, Io({}), Writer(Plan) => Try({}, [Canceled])
	map! = |session, root, io, plan| {
		plan.write!(|p| p.follow(session))
		now = plan.read!(|p| p)
		if !now.is_on or !now.needs_run {
			return Ok({})
		}
		io.sleep!(pause_ms)?
		match map_rows!(io, root, now.path, session) {
			Ok(rows) => plan.write!(|p| p.arrived({ path: now.path, revision: now.seen, rows }))
			Err(Canceled) => return Err(Canceled)
			Err(No(why)) => plan.write!(|p| p.failed({ path: now.path, note: note_of(session, now.path, why) }))
		}
		Ok({})
	}

	## The things of a prefab of the file `path`, alone in a level: `call` is `hut(4)`, and `level`
	## the type of the level.
	prefab! : Session, Str, { path : Str, call : Str, level : Str }, Shown.Known, Io({}) => Try(List(Shown), [Canceled, No(Str)])
	prefab! = |session, root, { path, call, level }, known, io| {
		# At the end of the text, so that the lines of the file keep their numbers.
		own = "preview_of_the_ide"
		added = "\n\n${own} : ${level}\n${own} = Level.new({})\n\t${call}\n"
		with_level = session.update(path, |d| { ..d, text: "${d.text}${added}" })
		match eval!(io, root, path, "${own}.build()", with_level) {
			Ok(rows) => Ok(Shown.of_rows(rows, Doc.read(with_level.document(path).map_ok(|d| d.text) ?? ""), known))
			Err(Canceled) => Err(Canceled)
			Err(No(why)) => Err(No(note_of(session, path, why).text))
		}
	}
}

# A run costs about 150 ms of a processor, so it waits for the end of a word or a drag.
pause_ms : U64
pause_ms = 100

# In the folder of the game, beside what `boink` and `rocl` write.
work : Str
work = ".boink/world"

Why : { text : Str, problem : [At(Report.Problem), Nowhere] }

told : Str -> [Canceled, No(Why)]
told = |text| No({ text, problem: Nowhere })

level! : Io({}), Str, Str, Doc, Session => Try(List(Shown.Row), [Canceled, No(Why)])
level! = |io, root, path, doc, session| {
	name = Panel.level_of(doc) ? |_| told("${path} has no level.")
	eval!(io, root, path, name, session)
}

# `name`: the expression for the built level in the module of the file.
eval! : Io({}), Str, Str, Str, Session => Try(List(Shown.Row), [Canceled, No(Why)])
eval! = |io, root, path, name, session| {
	bytes = bytes!(io, root, path, name, Text, session)?
	Save.read([Save.value("rows", field)], { rows: [] }, bytes).map_ok(|w| w.rows).map_err(|_| told(old_version))
}

old_version : Str
old_version = "The rows of the level are not readable. Is its rocconstein another version than that of the IDE?"

map_rows! : Io({}), Str, Str, Session => Try(List(Plan.Row), [Canceled, No(Why)])
map_rows! = |io, root, path, session| {
	doc = match session.document(path) {
		Ok({ items: Items(d), .. }) => d
		_ => return Ok([])
	}
	authored = Forms.map_name(doc) ? |_| told("${path} has no map.")
	name = match Doc.items(doc).find_first(|i| i.depth == 0 and i.piece.kind == Annotation and Words.whole(doc, i).contains(": Areas.Built(")) {
		Ok(item) => item.piece.name
		Err(_) => "${authored}.build()"
	}
	bytes = bytes!(io, root, path, name, MapText(authored), session)?
	none : Areas.Rows(Str)
	none = { side: 1, below: "", areas: [] }
	{ rows } = Save.read([Save.value("rows", field)], { rows: none }, bytes) ? |_| told(old_version)
	built = Areas.of_rows(rows) ? |Bad(why)| told(why)
	Ok(Plan.rows_of(rows, built))
}

# What the program for the constant `name` printed.
bytes! : Io({}), Str, Str, Str, [Typed, Text, Map(Str), MapText(Str)], Session => Try(List(U8), [Canceled, No(Why)])
bytes! = |io, root, path, name, kinds, session| {
	parts = path.split_on("/")
	dir = Str.join_with([root].concat(parts.drop_last(1)), "/")
	inside = Str.join_with(parts.drop_last(1).map(|p| "${p}/"), "")
	modules = collect!(io, dir, inside, path, session)?
	match Modules.own_problems(modules).find_first(|p| p.severity == Error) {
		Ok(problem) => return Err(No({ text: problem.title, problem: At(problem) }))
		Err(_) => {}
	}
	packages = header!(io, dir, inside, session)?
	if !packages.any(|p| p.name == "save") {
		return Err(told("The world needs the package `save` of rocconstein in the header of app.roc."))
	}
	program = Project.eval_text({ module: Modules.name_of(path), name, kinds }, packages)
	folder = "${dir}/${work}"
	files = modules.map(|m| { file: "${m.name}.roc", text: m.roc }).append({ file: "eval.roc", text: program })
	make_dir!(io, "${dir}/.boink")?
	make_dir!(io, folder)?
	for f in files {
		write!(io, "${folder}/${f.file}", f.text)?
	}
	output = run!(io, folder, [])?
	# A constant that crashed before can crash the compiler (roc-lang/roc #15281).
	last = if (output.is_crash) run!(io, folder, ["--no-cache"])? else output
	bytes = Project.from_hex(last.stdout) ?? []
	if bytes.is_empty() {
		problem = Modules.eval_problems(modules, path, name, last).first()
		Err(
			match problem {
				Ok(p) => No({ text: p.title, problem: At(p) })
				Err(_) => told("roc gave no rows.")
			},
		)
	} else {
		Ok(bytes)
	}
}

# The place of the rows in the result, as `Save` wants it.
field = |w, b, f| {
	(a, c) = f(w.rows, b)
	({ rows: a }, c)
}

make_dir! : Io({}), Str => Try({}, [Canceled, No(Why)])
make_dir! = |io, dir|
	match File.make_dir!(io, dir) {
		Err(Canceled) => Err(Canceled)
		# It is there already, else the write of the files fails and says so.
		_ => Ok({})
	}

write! : Io({}), Str, Str => Try({}, [Canceled, No(Why)])
write! = |io, file, text| {
	# The same text keeps its time.
	is_there = match File.read!(io, file) {
		Ok(bytes) => bytes == text.to_utf8()
		Err(Canceled) => return Err(Canceled)
		Err(_) => False
	}
	if is_there {
		Ok({})
	} else {
		match File.write_text!(io, file, text) {
			Ok({}) => Ok({})
			Err(Canceled) => Err(Canceled)
			Err(_) => Err(told("${file} cannot be written."))
		}
	}
}

# The text of a file of the game: that of the editor when it is open.
text_of! : Io({}), Session, Str, Str => Try([Text(Str), Missing], [Canceled, No(Why)])
text_of! = |io, session, path, file|
	match session.document(path) {
		Ok(d) => Ok(Text(d.text))
		Err(NotOpen) =>
			match File.read!(io, file) {
				Ok(bytes) => Ok(Text(Str.from_utf8_lossy(bytes)))
				Err(Canceled) => Err(Canceled)
				Err(_) => Ok(Missing)
			}
	}

# The file and all modules of the game that it imports, directly or not. roc reports one that is
# missing.
collect! : Io({}), Str, Str, Str, Session => Try(List(Modules.Module), [Canceled, No(Why)])
collect! = |io, dir, inside, path, session| {
	text = session.document(path).map_ok(|d| d.text) ?? ""
	var $modules = [Modules.rocl({ ref: ref_module, name: Modules.name_of(path), file: path }, text)]
	var $next = 0
	while $next < $modules.len() {
		for name in Project.local_imports($modules.get($next).map_ok(|m| m.roc) ?? "") {
			if !$modules.any(|m| m.name == name) {
				match find_module!(io, dir, inside, name, session)? {
					Found(m) => {
						$modules = $modules.append(m)
					}
					Missing => {}
				}
			}
		}
		$next = $next + 1
	}
	Ok($modules)
}

find_module! : Io({}), Str, Str, Str, Session => Try([Found(Modules.Module), Missing], [Canceled, No(Why)])
find_module! = |io, dir, inside, name, session| {
	for (file, kind) in [("${name}.rocl", Rocl), ("${name}.roc", Roc), (".boink/app/${name}.roc", Roc)] {
		match text_of!(io, session, "${inside}${file}", "${dir}/${file}")? {
			Text(text) => {
				at = { name, file: "${inside}${file}" }
				return Ok(Found(if (kind == Rocl) Modules.rocl({ ref: ref_module, name, file: at.file }, text) else Modules.roc(at, text)))
			}
			Missing => {}
		}
	}
	Ok(Missing)
}

# The packages of the header beside the file.
header! : Io({}), Str, Str, Session => Try(List(Project.Dependency), [Canceled, No(Why)])
header! = |io, dir, inside, session| {
	for file in ["app.roc", "main.roc"] {
		match text_of!(io, session, "${inside}${file}", "${dir}/${file}")? {
			Text(text) =>
				match Project.dependencies(text) {
					Ok(list) => return Ok(list.map(|d| Project.absolute(d, dir)))
					Err(NoHeader) => {}
				}
			Missing => {}
		}
	}
	Err(told("The world needs app.roc or main.roc beside the level, with the packages of the game."))
}

run! : Io({}), Str, List(Str) => Try({ stdout : Str, text : Str, is_crash : Bool }, [Canceled, No(Why)])
run! = |io, folder, more| {
	roc = Desktop.env!(io, "ROC") ?? "roc"
	match Process.run!(io, { program: roc, args: ["--no-color"].concat(more).append("eval.roc"), cwd: folder, max_output: most_output }) {
		Ok(output) => {
			stdout = Str.from_utf8_lossy(output.stdout)
			text = "${stdout}\n${Str.from_utf8_lossy(output.stderr)}"
			Ok({ stdout, text, is_crash: Modules.is_crash(Exited(output.code), text) })
		}
		Err(Canceled) => Err(Canceled)
		Err(NotFound(_)) => Err(told("${roc} is not in PATH. Set ROC to the path of the Roc compiler."))
		Err(TooLarge(_)) => Err(told("The level has too many things for the world panel."))
		Err(_) => Err(told("${roc} did not start."))
	}
}

# About 200,000 things.
most_output : U64
most_output = 67108864

# The module with the type of `&name`, as `boink check` gives it.
ref_module : Str
ref_module = "scene.Ref"

# The line and the byte of a problem. In another file it is only text.
note_of : Session, Str, Why -> Panel.Note
note_of = |session, path, why|
	match why.problem {
		At(p) => {
			at = session.document(p.file).map_ok(|d| d.offset({ line: p.line.to_u64(), col: p.col.to_u64() })) ?? 0
			{ text: "${p.file}, line ${p.line.to_str()}: ${why.text}.", path: p.file, at }
		}
		Nowhere => { text: why.text, path, at: 0 }
	}
