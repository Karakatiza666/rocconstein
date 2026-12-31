import Check

## The game that runs beside the IDE: what `boink dev --stdio` says, line by line.
Play := { state : State, page : Str, good : U64, lines : List(Str) }.{

	is_eq : _

	## | State | Meaning |
	## |---|---|
	## | `Stopped` | no server runs |
	## | `Starts` | the server runs, and no build is good yet |
	## | `Runs` | the game has the saved text |
	## | `Broken` | the last build failed, or the game crashed. The next save can repair it |
	## | `Failed` | the server ended by itself |
	State : [Stopped, Starts, Runs, Broken, Failed]

	## What the IDE does after a line.
	##
	## | News | Meaning |
	## |---|---|
	## | `Built` | A build ended, with its reports. `open`: the page that the author sees first now, else `""` |
	## | `Crashed` | The game crashed with this message |
	## | `Closed` | The author closed the window of the game |
	News : [Nothing, Built({ reports : List(Check.Report), is_good : Bool, open : Str }), Packed, Crashed(Str), Closed]

	stopped : Play
	stopped = { state: Stopped, page: "", good: 0, lines: [] }

	started : Play
	started = { ..Play.stopped, state: Starts }

	## Whether a server of the IDE runs.
	is_on : Play -> Bool
	is_on = |p|
		match p.state {
			Starts => True
			Runs => True
			Broken => True
			Stopped => False
			Failed => False
		}

	## The text of the button.
	label : Play -> Str
	label = |p|
		match p.state {
			Stopped => "Run"
			Starts => "Stop (starts)"
			Runs => "Stop (runs)"
			Broken => "Stop (failed)"
			Failed => "Run (failed)"
		}

	## The IDE gives only such an address to the system to open.
	is_web : Str -> Bool
	is_web = |url| url.starts_with("http://") or url.starts_with("https://")

	read : Play, Str -> (Play, News)
	read = |p, line|
		match line.drop_prefix("boink dev: ") {
			said if said != line => told(p, said)
			_ =>
				match crash_of_host(line) {
					Ok(text) => ({ ..p, state: Broken }, Crashed(text))
					# A game can print without end.
					Err(NoCrash) => ({ ..p, lines: (if (p.lines.len() >= most_lines) p.lines.drop_first(most_lines // 2) else p.lines).append(line) }, Nothing)
				}
		}

	## The server ended by itself. With why, from its last line.
	ended : Play -> (Play, Str)
	ended = |p| ({ ..p, state: Failed, lines: [] }, p.lines.drop_if(|l| l.trim() == "").last() ?? "")

	## A crash as a problem, with the place of `crash "text"` in the files of the game. roc does not tell
	## where a crash is, so any other crash, as an overflow, has no place.
	report : Str, List({ path : Str, text : Str }) -> Check.Report
	report = |text, files| {
		none = { path: "", line: 0, col: 0, len: 0, is_error: True, title: "The game crashed", text }
		code = "crash \"${text}\""
		match files.find_first(|f| f.text.contains(code)) {
			Ok({ path, text: whole }) => {
				before = whole.split_first(code).map_ok(|s| s.before) ?? ""
				lines = before.split_on("\n")
				{ ..none, path, line: lines.len(), col: (lines.last() ?? "").count_utf8_bytes() + 1, len: code.count_utf8_bytes() }
			}
			Err(_) => none
		}
	}
}

most_lines : U64
most_lines = 4000

told : Play, Str -> (Play, Play.News)
told = |p, said| {
	built = |is_good, open| {
		reports = Check.reports(Str.join_with(p.lines, "\n"))
		({ ..p, state: if (is_good) Runs else Broken, lines: [] }, Built({ reports, is_good, open }))
	}
	match said.split_on(" ") {
		[url, "(watching", ..] if Play.is_web(url) => ({ ..p, page: url }, Nothing)
		["build", n, "ok", ..] => {
			(next, news) = built(True, if (p.good == 0) p.page else "")
			({ ..next, good: U64.from_str(n) ?? 0 }, news)
		}
		["build", _, "failed", ..] => built(False, "")
		["build", _, "did", "not", "run:", ..] => built(False, "")
		# A build that is not the last one ends because the new one starts.
		["build", n, "ended", how, code] if U64.from_str(n) == Ok(p.good) =>
			if how == "(exit" and code == "0)" {
				(p, Closed)
			} else if p.state == Broken {
				(p, Nothing)
			} else {
				({ ..p, state: Broken }, Crashed("The game ended: ${how.drop_prefix("(")} ${code.drop_suffix(")")}"))
			}
		["values", "with", "no", "build", ..] => built(True, "")
		["markup", _, "with", "no", "build", ..] => built(True, "")
		["assets", "with", "no", "build", ..] => (p, Packed)
		["the", "app", "crashed:", .. as text] => ({ ..p, state: Broken }, Crashed(Str.join_with(text, " ")))
		# The rest can be the reason of an end.
		_ => ({ ..p, lines: p.lines.append(said) }, Nothing)
	}
}

# A native host tells a crash of its game itself.
crash_of_host : Str -> Try(Str, [NoCrash])
crash_of_host = |line| {
	text = line.drop_prefix("[host] crashed on the main stack: ").drop_prefix("[host] task crashed: ")
	if (text == line) Err(NoCrash) else Ok(text.split_on(" (live allocations ").first() ?? text)
}

# ---------------------------------------------------------------- the tests

reads : List(Str) -> (Play, List(Play.News))
reads = |lines|
	lines.fold(
		(Play.started, []),
		|(p, all), line| {
			(next, news) = p.read(line)
			(next, if (news == Nothing) all else all.append(news))
		},
	)

page_line : Str
page_line = "boink dev: http://127.0.0.1:8789/ (watching .)"

good : { reports : List(Check.Report), is_good : Bool, open : Str }
good = { reports: [], is_good: True, open: "" }

# The page opens at the first good build, and only once.
expect {
	(p, news) = reads(["boink dev: using app.roc of the working directory", "boink dev: port 8788 is in use: serving on 8789", page_line, "boink dev: build 1 ok in 900 ms", "boink dev: build 2 ok in 9 ms: the pages are new, the app is the same", "boink dev: values with no build in 80 ms", "boink dev: markup 1 with no build (level 2) in 5 ms"])
	news == [Built({ ..good, open: "http://127.0.0.1:8789/" }), Built(good), Built(good), Built(good)] and p.state == Runs and p.is_on()
}

expect reads(["boink dev: file:///a (watching .)", "boink dev: build 1 ok in 9 ms"]).1 == [Built(good)]
expect ["http://a", "https://a", "file:///a", "a http://b", ""].map(Play.is_web) == [True, True, False, False, False]

# A build that fails has its reports, and the page opens when a later one is good.
expect {
	error = ["── ✗ type mismatch ──── Yard.rocl:3:5", "", "No.", "── 1 error and 0 warnings ──── app.roc", "boink dev: build 1 failed in 40 ms; the page keeps the last good build"]
	(p, news) = reads([page_line].concat(error))
	(q, later) = p.read("boink dev: build 2 ok in 9 ms")
	news == [Built({ reports: Check.reports("── ✗ type mismatch ──── Yard.rocl:3:5\n\nNo."), is_good: False, open: "" })] and p.state == Broken
		and later == Built({ ..good, open: "http://127.0.0.1:8789/" }) and q.state == Runs and q.lines == []
}
expect reads(["boink dev: build 1 did not run: FileNotFound"]).0.state == Broken

# A desktop game: no page, a new build ends the old one, and the author closes the window.
expect {
	built = ["boink dev: dvui, level 2 (watching .; state /a/dev-state)", "boink dev: build 1 ok in 9 ms", "boink dev: started build 1", "hello", "boink dev: build 2 ok in 9 ms", "boink dev: build 1 ended (exit 0)", "boink dev: started build 2"]
	closed = reads(built.append("boink dev: build 2 ended (exit 0)"))
	killed = reads(built.append("boink dev: build 2 ended (signal 11)"))
	refused = reads(built.append("boink dev: build 2 ended (exit 1)"))
	crashed = reads(built.concat(["[host] crashed on the main stack: Integer overflow (live allocations 12)", "boink dev: build 2 ended (signal 6)"]))
	(reads(built).1 == [Built(good), Built(good)] and reads(built).0.page == "")
		and closed.1.last() == Ok(Closed)
		and refused.1.last() == Ok(Crashed("The game ended: exit 1"))
		and killed.1.last() == Ok(Crashed("The game ended: signal 11")) and killed.0.state == Broken
		and crashed.1.drop_first(2) == [Crashed("Integer overflow")] and crashed.0.state == Broken
}
expect reads(["[host] task crashed: a (b) (live allocations 2)"]).1 == [Crashed("a (b)")]
expect {
	(p, news) = reads([page_line, "boink dev: build 1 ok in 9 ms", "boink dev: the app crashed: the crates are gone", "boink dev: assets with no build in 3 ms"])
	news.drop_first(1) == [Crashed("the crates are gone"), Packed] and p.state == Broken and p.read("boink dev: build 2 ok in 9 ms").0.state == Runs
}

# A server that ends by itself says why in its last line.
expect {
	(p, _) = reads(["boink dev: ports 8788 to 8807 are all in use: give a free one with --port=N", ""])
	(q, why) = p.ended()
	why == "ports 8788 to 8807 are all in use: give a free one with --port=N" and q.state == Failed and !q.is_on() and Play.started.ended().1 == ""
}

expect {
	many = List.repeat("a", most_lines + 10).fold(Play.started, |p, l| p.read(l).0)
	many.lines.len() == most_lines // 2 + 10
}

expect {
	files = [{ path: "Yard.rocl", text: "a" }, { path: "Place.roc", text: "é = 1\n\tb = if c crash \"no crates\" else 2\n" }]
	found = Play.report("no crates", files)
	lost = Play.report("Integer overflow", files)
	(found.path, found.line, found.col, found.len) == ("Place.roc", 2, 11, 17) and found.text == "no crates" and (lost.path, lost.line, lost.is_error) == ("", 0, True)
}

expect [Play.stopped, Play.started, { ..Play.started, state: Runs }, { ..Play.started, state: Broken }, { ..Play.started, state: Failed }].map(|p| (p.label(), p.is_on())) == [("Run", False), ("Stop (starts)", True), ("Stop (runs)", True), ("Stop (failed)", True), ("Run (failed)", False)]
