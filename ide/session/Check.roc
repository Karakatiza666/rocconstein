## The reports of `boink check`, which has no output for programs:
##
##     ── ✗ type mismatch ───────────────── Place.roc:58:5
##
##     This string literal is being used where a non-string type is needed.
Check :: [].{

	## `line` and `col` count from 1, `col` and `len` in bytes. A report with no place in a file
	## has the path `""` and the line 0.
	Report : { path : Str, line : U64, col : U64, len : U64, is_error : Bool, title : Str, text : Str }

	## All reports, in the order of the output.
	reports : Str -> List(Check.Report)
	reports = |output| {
		var $reports = []
		var $head = Err(NoHead)
		var $body = []
		for line in output.split_on("\n") {
			if line.starts_with("── ") {
				$reports = add($reports, $head, $body)
				$head = head(line)
				$body = []
			} else {
				$body = $body.append(line)
			}
		}
		add($reports, $head, $body)
	}
}

Head : { path : Str, line : U64, col : U64, is_error : Bool, title : Str }

head : Str -> Try(Head, [NoHead])
head = |line| {
	parts = line.split_on("─").map(|p| p.trim()).drop_if(|p| p == "")
	named = parts.first() ?? ""
	title = named.drop_prefix("✗").drop_prefix("●").drop_prefix("○").trim()
	# `●` is a warning of roc, but an error of boink, which writes its titles in capitals.
	is_of_boink = title.to_utf8().all(|b| b < 'a' or b > 'z')
	is_error = named.starts_with("✗") or (named.starts_with("●") and is_of_boink)
	# The last line of roc, with the counts, has no mark.
	no_place = if (title == named) Err(NoHead) else Ok({ path: "", line: 0, col: 0, is_error, title })
	match (parts.last() ?? "").split_on(":") {
		[.. as path, line_text, col_text] =>
			match (U64.from_str(line_text), U64.from_str(col_text)) {
				(Ok(line_number), Ok(col)) => Ok({ path: Str.join_with(path, ":").drop_prefix("./"), line: line_number, col, is_error, title })
				_ => no_place
			}
		_ => no_place
	}
}

add : List(Check.Report), Try(Head, [NoHead]), List(Str) -> List(Check.Report)
add = |reports, found, body|
	match found {
		Ok(h) => {
			underline = body.find_first(|l| l.contains("^") and l.trim().to_utf8().all(|b| b == '^'))
			len = underline.map_ok(|l| l.trim().count_utf8_bytes()) ?? 1
			reports.append({ path: h.path, line: h.line, col: h.col, len, is_error: h.is_error, title: h.title, text: Str.join_with(body, "\n").trim() })
		}
		Err(NoHead) => reports
	}

expect {
	output = "boink check: using app.roc\n── ✗ type mismatch ───── a b/Place.roc:58:5\n\nThis is text.\n\nx = \"a\"\n    ^^^\n\n── ● unused ──── Yard.rocl:1:2\n\nno mark\n── 1 error and 1 warning ───── app.roc\n"
	Check.reports(output).map(|r| (r.path, r.line, r.col, r.len, r.is_error, r.title)) == [("a b/Place.roc", 58, 5, 3, Bool.True, "type mismatch"), ("Yard.rocl", 1, 2, 1, Bool.False, "unused")]
}

# The errors and the warnings of boink.
expect Check.reports("── ● ASSET ── art/kit.glb:1:1\n\nThe file is cut.\n── ○ EFFECT CYCLE ── A.boink:2:3\n\nThis effect\n").map(|r| (r.title, r.is_error)) == [("ASSET", True), ("EFFECT CYCLE", False)]

# An error of the whole game has no place, and the last line with the counts is no report.
expect {
	output = "── ✗ absolute platform path ─────────\n\nAbsolute paths are not allowed.\n\n    /a/main.roc\n\n── ✗ missing header ──── app.roc\n\nNo header.\n── 2 errors and 0 warnings ──── app.roc\n"
	Check.reports(output).map(|r| (r.path, r.line, r.is_error, r.title, r.text)) == [("", 0, Bool.True, "absolute platform path", "Absolute paths are not allowed.\n\n    /a/main.roc"), ("", 0, Bool.True, "missing header", "No header.")]
}
