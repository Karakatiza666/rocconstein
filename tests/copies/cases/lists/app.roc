app [Model, main] {
	pf: platform "../../platform/main.roc",
	roc: "nightly-2026-12-28-23ebd0a",
}

import pf.App

# The examples of "Change lists in place" in the README of the repository, one case each, and
# one program in refused/. tests/docs.py fails when an example of the README is in neither.
# Each function changes one item of one row. A row has `n` items, so a copy of a row shows in
# the counts.

Rows : { rows : List(List(U64)), pen : List(U64) }

second_owner : Rows -> Rows
second_owner = |{ rows, pen }| {
	row = rows.get(0) ?? []
	{ rows: rows.set(0, row.set(0, 7) ?? []) ?? [], pen }
}

one_owner : Rows -> Rows
one_owner = |{ rows, pen }| {
	rows1 = match rows.replace(0, []) {
		Ok({ list, prev }) => list.set(0, prev.set(0, 7) ?? []) ?? []
		Err(_) => []
	}
	{ rows: rows1, pen }
}

pair_after_return : Rows -> Rows
pair_after_return = |{ rows, pen }| {
	if rows.is_empty() {
		return { rows, pen }
	}
	pen1 = match (rows.get(1), rows.get(2)) {
		(Ok(a), Ok(b)) => pen.set(0, a.len() + b.len()) ?? []
		_ => pen
	}
	{ rows: one_owner({ rows, pen: [] }).rows, pen: pen1 }
}

nested_after_return : Rows -> Rows
nested_after_return = |{ rows, pen }| {
	if rows.is_empty() {
		return { rows, pen }
	}
	pen1 = match rows.get(1) {
		Ok(a) => match rows.get(2) {
			Ok(b) => pen.set(0, a.len() + b.len()) ?? []
			Err(_) => pen
		}
		Err(_) => pen
	}
	{ rows: one_owner({ rows, pen: [] }).rows, pen: pen1 }
}

Held : [Off, Rows(Rows)]

tag_payload : Held -> Held
tag_payload = |held|
	match held {
		Rows({ rows, pen }) => Rows(one_owner({ rows, pen }))
		Off => Off
	}

Model : { plain : Rows, held : Held }

main : App(Model)
main = App.{ cases: 5, init, turn }

init : U64, U64 -> Model
init = |_, n| {
	make = |k| { rows: [List.repeat(k, n), List.repeat(k, n), List.repeat(k, n)], pen: [0] }
	{ plain: make(1), held: Rows(make(2)) }
}

turn : Model, U64 -> Model
turn = |{ plain, held }, case|
	match case {
		0 => { plain: second_owner(plain), held }
		1 => { plain: one_owner(plain), held }
		2 => { plain: pair_after_return(plain), held }
		3 => { plain: nested_after_return(plain), held }
		_ => { plain, held: tag_payload(held) }
	}
