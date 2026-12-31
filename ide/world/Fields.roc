import core.Editor
import phys.Phys
import rocl.Doc
import rocl.Lex
import rocl.Words
import session.Session
import Spot

## The values in the text of the selected item, for the inspector: numbers, colors and tags. A
## change of a value goes through `Session.edit` and replaces the bytes of that value only.
##
## All else is code. It is shown, and the author changes it in the text.
Fields := {
	of : At,
	name : Str,
	groups : List(Group),
	draft : [NoDraft, Draft({ place : Place, text : Str })],
	drag : [NoDrag, Drag(Scrub)],
	open : [Closed, Open(Place)],
	trouble : Str,
	jumps : U64,
	edits : U64,
	is_painting : Bool,
}.{

	## An item of a file.
	At : { path : Str, item : U64 }

	## A field: the item, and the number of the field in it.
	Place : { of : At, index : U64 }

	## | Field | Meaning |
	## |---|---|
	## | `index` | Its number in the item, from 0 |
	## | `at`, `text` | Its byte in the file, and what the file has there |
	## | `line` | Its line in the file, from 1 |
	Field : { index : U64, name : Str, at : U64, text : Str, line : U64, value : Value }

	## `Number`: with the call that it is in, which decides the step of a drag. `Tag`: with the tags
	## that can take its place.
	Value : [Number(F64), Color(U32), Tag(List(Str)), Code]

	## The values of one call, as `at` with x, y and z.
	Group : { key : Str, name : Str, fields : List(Field) }

	Scrub : { place : Place, x : F64, from : F64, text : Str, step : F64, places : U64 }

	none : Fields
	none = { of: { path: "", item: 0 }, name: "", groups: [], draft: NoDraft, drag: NoDrag, open: Closed, trouble: "", jumps: 0, edits: 0, is_painting: False }

	## Changes when the fields do.
	key : Session -> Str
	key = |session|
		match (session.selected(), session.active()) {
			(Ok(at), Ok(d)) => "${at.path} ${at.item.to_str()} ${d.revision.to_str()}"
			_ => ""
		}

	## The fields of the selected item.
	follow : Fields, Session -> Fields
	follow = |f, session|
		match session.selected() {
			Ok(at) => {
				name = item_name(session, at)
				groups = Fields.read(session, at)
				if (at == f.of) { ..f, name, groups } else { ..f, of: at, name, groups, trouble: "" }
			}
			Err(NoItem) => { ..Fields.none, draft: f.draft, jumps: f.jumps, edits: f.edits, is_painting: f.is_painting }
		}

	## The values of an item in the order of the text. An item with an open bracket or text has none.
	read : Session, At -> List(Group)
	read = |session, at|
		match found(session, at) {
			Ok({ doc, item }) => groups_of(doc, item)
			Err(NoField) => []
		}

	## What the input of a field shows: what the author types, else the text of the file.
	shown : Fields, Field -> Str
	shown = |f, field|
		match f.draft {
			Draft({ place, text }) if place == { of: f.of, index: field.index } => text
			_ => field.text
		}

	is_open : Fields, Field -> Bool
	is_open = |f, field| f.open == Open({ of: f.of, index: field.index })

	## Shows or hides the color picker of a field.
	toggled : Fields, Field -> Fields
	toggled = |f, field| { ..f, open: if (f.is_open(field)) Closed else Open({ of: f.of, index: field.index }) }

	## The author types. The text of the file changes at `entered`.
	drafted : Fields, Field, Str -> Fields
	drafted = |f, field, text| { ..f, draft: Draft({ place: { of: f.of, index: field.index }, text }), trouble: "" }

	## Enter, or the focus left the input.
	entered : Fields, Session -> (Fields, Session)
	entered = |f, session|
		match f.draft {
			NoDraft => (f, session)
			Draft({ place, text }) => {
				clean = { ..f, draft: NoDraft, edits: f.edits + 1 }
				match (field_at(session, place), Fields.number(text)) {
					(Ok({ value: Number(old), .. }), Ok(new)) => if (old == new) (clean, session) else (clean, write(session, place, text.trim(), Alone))
					(Ok({ value: Number(_), .. }), Err(NoNumber)) => ({ ..clean, trouble: "`${text}` is not a number." }, session)
					_ => (clean, session)
				}
			}
		}

	## A press on the name of a number. `grid` is that of the world panel, 0 for none.
	grabbed : Fields, Session, Field, F64, F64 -> Fields
	grabbed = |f, session, field, x, grid| {
		place = { of: f.of, index: field.index }
		match (field_at(session, place), f.groups.find_first(|g| g.fields.any(|o| o.index == field.index))) {
			(Ok({ value: Number(from), text, .. }), Ok(group)) => {
				step = step_of(group.name, text, grid)
				{ ..f, drag: Drag({ place, x, from, text, step, places: U64.max(decimals(text), decimals(Spot.number(step))) }), edits: f.edits + 1, draft: NoDraft, trouble: "" }
			}
			_ => f
		}
	}

	is_dragging : Fields -> Bool
	is_dragging = |f|
		match f.drag {
			Drag(_) => True
			NoDrag => False
		}

	## The pointer moved: one step for each 4 points.
	dragged : Fields, Session, F64 -> Session
	dragged = |f, session, x|
		match f.drag {
			Drag(d) => {
				steps = ((x - d.x) / 4).to_i64_wrap()
				text = if (steps == 0) d.text else Fields.written(d.from + steps.to_f64() * d.step, d.places)
				write(session, d.place, text, Drag("field ${f.edits.to_str()}"))
			}
			NoDrag => session
		}

	released : Fields -> Fields
	released = |f| { ..f, drag: NoDrag }

	## Another tag in the place of the old one.
	picked : Fields, Session, Field, Str -> Session
	picked = |f, session, field, tag|
		match field_at(session, { of: f.of, index: field.index }) {
			Ok({ value: Tag(tags), .. }) if tags.contains(tag) => write(session, { of: f.of, index: field.index }, tag, Alone)
			_ => session
		}

	## Another color, `#rrggbbaa` as the picker gives it. The transparency of the file stays. All
	## colors of one press are one step to undo (`painted`).
	colored : Fields, Session, Field, Str -> Session
	colored = |f, session, field, picked_color|
		match (field_at(session, { of: f.of, index: field.index }), hex_of(picked_color.drop_prefix("#").to_utf8())) {
			(Ok({ value: Color(old), .. }), Ok(c)) => {
				part = |by| c.shr_zf_wrap(by).bitwise_and(255)
				new = U32.bitwise_or(old.bitwise_and(0xFF00_0000), U32.bitwise_or(part(8) * 65536, U32.bitwise_or(part(16) * 256, part(24))))
				if (new == old) session else write(session, { of: f.of, index: field.index }, hex(new), Drag("color ${f.edits.to_str()}"))
			}
			_ => session
		}

	## A press in the picker. Its first color comes before it.
	painting : Fields -> Fields
	painting = |f| { ..f, is_painting: True }

	## The press in the picker ended. A release outside of the picker is known only when the pointer
	## comes back with no button down.
	painted : Fields -> Fields
	painted = |f| if (f.is_painting) { ..f, edits: f.edits + 1, is_painting: False } else f

	## The caret goes to a field that is code.
	gone : Fields, Session, Field -> (Fields, Session)
	gone = |f, session, field| ({ ..f, jumps: f.jumps + 1 }, session.select(f.of.path, { anchor: field.at, caret: field.at }))

	## A number as Roc reads it: `-0.5`, `12`, `1_000`.
	number : Str -> Try(F64, [NoNumber])
	number = |text| {
		src = text.trim().to_utf8()
		match value_of(src, Words.tokens(src, 0, src.len())) {
			Number(n) => Ok(n)
			_ => Err(NoNumber)
		}
	}

	## A number with at most `places` digits after the point.
	written : F64, U64 -> Str
	written = |value, places| {
		scale = List.repeat({}, U64.min(places, 9)).fold(1.F64, |s, _| s * 10)
		parts = (value.abs() * scale + 0.5).to_u64_wrap()
		whole = parts // scale.to_u64_wrap()
		rest = parts % scale.to_u64_wrap()
		sign = if (value < 0 and parts > 0) "-" else ""
		digits = (scale.to_u64_wrap() + rest).to_str().drop_prefix("1").to_utf8()
		kept = digits.take_first(digits.find_last_index(|d| d != '0').map_ok(|i| i + 1) ?? 0)
		if (kept.is_empty() or places == 0) "${sign}${whole.to_str()}" else "${sign}${whole.to_str()}.${Str.from_utf8_lossy(kept)}"
	}
}

# ---------------------------------------------------------------- the text

found : Session, Fields.At -> Try({ doc : Doc, item : Doc.Item }, [NoField])
found = |session, at|
	match session.document(at.path) {
		Ok({ items: Items(doc), .. }) => {
			item = Doc.items(doc).get(at.item).map_err(|_| NoField)?
			if (item.piece.faults.is_empty() and (item.piece.kind == Item or item.piece.kind == Define)) Ok({ doc, item }) else Err(NoField)
		}
		_ => Err(NoField)
	}

item_name : Session, Fields.At -> Str
item_name = |session, at| found(session, at).map_ok(|f| Words.label(f.doc, f.item)) ?? ""

field_at : Session, Fields.Place -> Try(Fields.Field, [NoField])
field_at = |session, place| Fields.read(session, place.of).join_map(|g| g.fields).find_first(|f| f.index == place.index).map_err(|_| NoField)

# The only place that writes.
write : Session, Fields.Place, Str, Session.Joins -> Session
write = |session, place, text, joins|
	match field_at(session, place) {
		Ok(field) if field.text != text => {
			of = if (field.name == "") "" else "${field.name} of "
			session.edit("changed ${of}`${item_name(session, place.of)}` in ${place.of.path}", [{ path: place.of.path, edit: { at: field.at, removed: field.text, added: text } }], joins).map_ok(|after| if (session.selected() == Ok(place.of)) after else back_to(session, after, place.of.path, field, text)) ?? session
		}
		_ => session
	}

# The focus can leave an input because of a click on another item. An edit moves the caret, and here it
# goes back to where the click put it.
back_to : Session, Session, Str, Fields.Field, Str -> Session
back_to = |before, after, path, field, text|
	match before.active() {
		Ok(d) => {
			moved = |at| if (d.path == path and at > field.at) at - field.text.count_utf8_bytes() + text.count_utf8_bytes() else at
			after.show(d.path).select(d.path, { anchor: moved(d.selection.anchor), caret: moved(d.selection.caret) })
		}
		Err(_) => after
	}

groups_of : Doc, Doc.Item -> List(Fields.Group)
groups_of = |doc, item| {
	src = Doc.bytes(doc)
	tokens = Words.tokens(src, item.at + item.piece.body, item.at + item.piece.end).keep_if(|t| t.kind != Comment)
	alone = argument(doc, "", tokens)
	found_groups = chain(doc, tokens) ?? [{ name: "", fields: alone.fields }].concat(alone.groups)
	first = item.at + item.piece.head
	var $index = 0
	var $out = []
	for g in found_groups {
		if !g.fields.is_empty() {
			start = $index
			fields = g.fields.map_with_index(
				|f, i| {
					index: start + i,
					name: f.name,
					at: f.at,
					text: f.text,
					value: f.value,
					line: item.line + src.sublist({ start: first, len: f.at - first }).count_if(|b| b == '\n'),
				},
			)
			$index = $index + fields.len()
			$out = $out.append({ key: "${item.at.to_str()} ${start.to_str()}", name: g.name, fields })
		}
	}
	$out
}

# A field before it has its number and its line.
Raw : { name : Str, at : U64, text : Str, value : Fields.Value }

RawGroup : { name : Str, fields : List(Raw) }

span : List(U8), List(Lex.Token) -> { at : U64, text : Str }
span = |src, tokens| {
	at = tokens.first().map_ok(|t| t.at) ?? 0
	end = tokens.last().map_ok(|t| t.at + t.len) ?? at
	{ at, text: Str.from_utf8_lossy(src.sublist({ start: at, len: end - at })) }
}

word : List(U8), Lex.Token -> Str
word = |src, t| Str.from_utf8_lossy(Lex.bytes(src, t))

is_op : List(U8), Lex.Token, Str -> Bool
is_op = |src, t, op| t.kind == Op and word(src, t) == op

# The tokens between the commas outside of brackets.
split : List(U8), List(Lex.Token) -> List(List(Lex.Token))
split = |src, tokens| {
	depth = tokens.first().map_ok(|t| t.depth) ?? 0
	(done, last) = tokens.fold(
		([], []),
		|(all, part), t| if (t.depth == depth and is_op(src, t, ",")) (all.append(part), []) else (all, part.append(t)),
	)
	if (last.is_empty()) done else done.append(last)
}

# What is between the first bracket and its partner, when the last token is that partner.
inside : List(U8), List(Lex.Token), Str -> Try(List(Lex.Token), [NoBrackets])
inside = |src, tokens, open|
	match (tokens.first(), tokens.last()) {
		(Ok(a), Ok(z)) if tokens.len() > 1 and a.kind == Open and word(src, a) == open and z.kind == Close and z.depth == a.depth and tokens.count_if(|t| t.kind == Close and t.depth == a.depth) == 1 => Ok(tokens.drop_first(1).drop_last(1))
		_ => Err(NoBrackets)
	}

# The calls `Thing.wall(1, 2, 3).at(0, 1, 0)` with their values. `NoChain`: the code has another form.
chain : Doc, List(Lex.Token) -> Try(List(RawGroup), [NoChain])
chain = |doc, tokens| {
	src = Doc.bytes(doc)
	var $rest = tokens
	var $name = ""
	var $groups = []
	var $is_name_next = True
	while !$rest.is_empty() {
		t = $rest.first().map_err(|_| NoChain)?
		if $is_name_next and (t.kind == Word or t.kind == Upper) {
			$name = word(src, t)
			$is_name_next = False
			$rest = $rest.drop_first(1)
		} else if !$is_name_next and is_op(src, t, ".") {
			$is_name_next = True
			$rest = $rest.drop_first(1)
		} else if !$is_name_next and $name != "" and t.kind == Open and word(src, t) == "(" {
			args = $rest.drop_first(1).keep_until(|c| c.kind == Close and c.depth == t.depth)
			$groups = $groups.concat(call(doc, $name, split(src, args)))
			$name = ""
			$rest = $rest.drop_first(args.len() + 2)
		} else {
			return Err(NoChain)
		}
	}
	if ($is_name_next or $groups.is_empty() and $name != "") Err(NoChain) else Ok($groups)
}

call : Doc, Str, List(List(Lex.Token)) -> List(RawGroup)
call = |doc, name, args| {
	names = argument_names(doc, name, args.len())
	parts = args.map_with_index(|tokens, i| argument(doc, names.get(i) ?? "", tokens))
	[{ name, fields: parts.join_map(|p| p.fields) }].concat(parts.join_map(|p| p.groups))
}

# An argument has values of its own, as `4` and `{ r: 1 }`, or is a call with its values.
argument : Doc, Str, List(Lex.Token) -> { fields : List(Raw), groups : List(RawGroup) }
argument = |doc, name, tokens| {
	src = Doc.bytes(doc)
	{ at, text } = span(src, tokens)
	field = |value| { fields: [{ name, at, text, value }], groups: [] }
	match value_of(src, tokens) {
		Code =>
			match (tag_of(doc, tokens), record_of(src, tokens), inside(src, tokens, "(")) {
				(Ok({ at: tag_at, tag, tags }), _, _) => { fields: [{ name, at: tag_at, text: tag, value: Tag(tags) }], groups: [] }
				(_, Ok(fields), _) => {
					parts = fields.map(|f| argument(doc, if (name == "") f.name else "${name}.${f.name}", f.tokens))
					{ fields: parts.join_map(|p| p.fields), groups: parts.join_map(|p| p.groups) }
				}
				(_, _, Ok(tuple)) if tokens.any(|t| is_op(src, t, ",")) => {
					parts = split(src, tuple).map_with_index(|part, i| argument(doc, if (name == "") (i + 1).to_str() else "${name}.${(i + 1).to_str()}", part))
					{ fields: parts.join_map(|p| p.fields), groups: parts.join_map(|p| p.groups) }
				}
				_ =>
					match chain(doc, body_of(src, tokens)) {
						Ok(groups) if name == "" or is_lambda(src, tokens) => { fields: [], groups }
						_ => field(Code)
					}
			}
		value => field(value)
	}
}

value_of : List(U8), List(Lex.Token) -> Fields.Value
value_of = |src, tokens| {
	read = |t, sign| F64.from_str(word(src, t).replace_each("_", "")).map_ok(|n| Number(sign * n)) ?? Code
	match tokens {
		[t] if t.kind == Number =>
			match color_of(word(src, t)) {
				Ok(c) => Color(c)
				Err(NoColor) => read(t, 1)
			}
		[minus, t] if is_op(src, minus, "-") and t.kind == Number and t.at == minus.at + 1 => read(t, -1)
		_ => Code
	}
}

# 0xAABB_GGRR: the engine has no other numbers with 8 hex digits.
color_of : Str -> Try(U32, [NoColor])
color_of = |text| {
	digits = text.replace_each("_", "").to_utf8()
	if (digits.take_first(2) == ['0', 'x']) hex_of(digits.drop_first(2)) else Err(NoColor)
}

hex_of : List(U8) -> Try(U32, [NoColor])
hex_of = |digits| if (digits.len() == 8) digits.fold_try(0.U32, |sum, d| digit(d).map_ok(|n| sum * 16 + n)) else Err(NoColor)

digit : U8 -> Try(U32, [NoColor])
digit = |d|
	if d >= '0' and d <= '9' {
		Ok(d.to_u32() - 48)
	} else if d >= 'A' and d <= 'F' {
		Ok(d.to_u32() - 55)
	} else if d >= 'a' and d <= 'f' {
		Ok(d.to_u32() - 87)
	} else {
		Err(NoColor)
	}

hex : U32 -> Str
hex = |c| {
	digits = [28.U8, 24, 20, 16, 12, 8, 4, 0].map(
		|by| {
			n = c.shr_zf_wrap(by).bitwise_and(15).to_u8_wrap()
			if (n < 10) n + 48 else n + 55
		},
	)
	"0x${Str.from_utf8_lossy(digits.take_first(4))}_${Str.from_utf8_lossy(digits.drop_first(4))}"
}

is_lambda : List(U8), List(Lex.Token) -> Bool
is_lambda = |src, tokens|
	match tokens {
		[bar, name, end, ..] => is_op(src, bar, "|") and name.kind == Word and is_op(src, end, "|")
		_ => False
	}

# What a function with one argument gives.
body_of : List(U8), List(Lex.Token) -> List(Lex.Token)
body_of = |src, tokens| if (is_lambda(src, tokens)) tokens.drop_first(3) else tokens

# `{ ..s, layer: 4 }` and `|s| { ..s, layer: 4 }`: the fields with a value.
record_of : List(U8), List(Lex.Token) -> Try(List({ name : Str, tokens : List(Lex.Token) }), [NoRecord])
record_of = |src, tokens| {
	parts = split(src, inside(src, body_of(src, tokens), "{").map_err(|_| NoRecord)?)
	is_field = |part|
		match part {
			[name] => name.kind == Word
			[name, colon, _, ..] => name.kind == Word and is_op(src, colon, ":")
			[dots, ..] => is_op(src, dots, "..")
			_ => False
		}
	if parts.all(is_field) {
		Ok(
			parts.keep_if(|part| part.first().map_ok(|t| t.kind == Word) ?? False).map(
				|part| {
					name: part.first().map_ok(|t| word(src, t)) ?? "",
					tokens: if (part.len() == 1) part else part.drop_first(2),
				},
			),
		)
	} else {
		Err(NoRecord)
	}
}

# A tag with no payload, and the others of its type: those of the engine, or of a type of the file.
tag_of : Doc, List(Lex.Token) -> Try({ at : U64, tag : Str, tags : List(Str) }, [NoTag])
tag_of = |doc, tokens| {
	src = Doc.bytes(doc)
	of = |t, tags| {
		tag = word(src, t)
		if (tags.contains(tag)) Ok({ at: t.at, tag, tags }) else Err(NoTag)
	}
	match tokens {
		[t] if t.kind == Upper => of(t, engine_tags.find_first(|tags| tags.contains(word(src, t))) ?? [])
		[name, dot, t] if name.kind == Upper and is_op(src, dot, ".") and t.kind == Upper => {
			type_name = word(src, name)
			of(t, if (type_name == "Bool") ["False", "True"] else type_tags(doc, type_name))
		}
		_ => Err(NoTag)
	}
}

# The tags with no payload of the engine: Bool, the axis of `turn`, `Phys.Kind`.
engine_tags : List(List(Str))
engine_tags = [["False", "True"], ["X", "Y", "Z"], ["Static", "Kinematic", "Dynamic", "Character"]]

# A new kind of a body stops the build here.
expect {
	name : Phys.Kind -> Str
	name = |kind|
		match kind {
			Static => "Static"
			Kinematic => "Kinematic"
			Dynamic => "Dynamic"
			Character => "Character"
		}
	engine_tags.contains([Static, Kinematic, Dynamic, Character].map(name))
}

# The tags with no payload of `Kind := [Start, Lamp, Crate({ hp : U32 })]`.
type_tags : Doc, Str -> List(Str)
type_tags = |doc, name| {
	src = Doc.bytes(doc)
	match Doc.items(doc).find_first(|i| i.piece.kind == Type and i.piece.name == name) {
		Ok(item) => {
			tokens = Words.tokens(src, item.at + item.piece.head, item.at + item.piece.end).keep_if(|t| t.kind != Comment)
			union = tokens.drop_first(tokens.find_first_index(|t| t.kind == Open) ?? tokens.len())
			body = union.drop_first(1).keep_until(|t| t.kind == Close and t.depth == 0)
			is_union = union.first().map_ok(|t| word(src, t) == "[") ?? False
			if is_union {
				split(src, body).keep_if(|part| part.len() == 1).join_map(|part| part.keep_if(|t| t.kind == Upper).map(|t| word(src, t)))
			} else {
				[]
			}
		}
		Err(_) => []
	}
}

# The names of the arguments: of calls of the engine, else of a prefab in the file.
argument_names : Doc, Str, U64 -> List(Str)
argument_names = |doc, name, count| {
	known = [
		("at", ["x", "y", "z"]),
		("wall", ["half x", "half y", "half z"]),
		("turn", ["axis", "angle"]),
		("box", ["half x", "half y", "half z", "color"]),
		("ball", ["radius", "color"]),
		("capsule", ["radius", "half", "color"]),
		("copies", ["count", "way"]),
	]
	numbers = || if (count == 1) [""] else List.repeat({}, count).map_with_index(|_, i| (i + 1).to_str())
	match known.find_first(|(n, names)| n == name and names.len() == count) {
		Ok((_, names)) => names
		Err(_) => {
			names = parameters(doc, name)
			if (names.len() == count) names else numbers()
		}
	}
}

# `["h"]` for `hut = |h| ...`.
parameters : Doc, Str -> List(Str)
parameters = |doc, name| {
	src = Doc.bytes(doc)
	match Doc.items(doc).find_first(|i| i.piece.kind == Define and i.piece.name == name) {
		Ok(item) => {
			head = Words.tokens(src, item.at + item.piece.expr, item.at + item.piece.body).keep_if(|t| t.kind != Comment)
			names = head.keep_if(|t| t.kind == Word).map(|t| word(src, t))
			if (head.all(|t| t.kind == Word or t.kind == Op)) names else []
		}
		Err(_) => []
	}
}

# ---------------------------------------------------------------- the step of a drag

# The numbers of `at` and `turn` have the grid of the world panel. Another number changes in its last digit, so
# a whole number stays one: it can be an integer of the game.
step_of : Str, Str, F64 -> F64
step_of = |group, text, grid|
	if group == "at" {
		if (grid > 0) grid else 0.01
	} else if group == "turn" {
		if (grid > 0) 0.2618 else 0.01
	} else {
		List.repeat({}, U64.min(decimals(text), 6)).fold(1.F64, |s, _| s / 10)
	}

decimals : Str -> U64
decimals = |text|
	match text.split_first(".") {
		Ok({ after, .. }) => after.replace_each("_", "").count_utf8_bytes()
		Err(_) => 0
	}

# ---------------------------------------------------------------- the tests

path_ : Str
path_ = "Yard.rocl"

# A file with one item, on line 9.
file_of : Str -> Str
file_of = |item|
	Str.join_with(
		[
			"Kind := [Start, Lamp, # é",
			"\tCrate({ hp : U32 })]",
			"Size : F32",
			"hut : F32, F32 -> Thing(Kind)",
			"hut = |h, wide| Thing.wall(wide, h / 2, 2)",
			"open = |{ h }| Thing.new({})",
			"y : Level(Kind)",
			"y = Level.new({})",
			"\t${item}",
			"",
		],
		"\n",
	)

session_with : Str -> Session
session_with = |item| {
	session = Session.new({}).open(path_, file_of(item), Writable).show(path_)
	index = match session.document(path_) {
		Ok({ items: Items(doc), .. }) => Doc.items(doc).find_first_index(|i| i.line == 9) ?? 999
		_ => 999
	}
	session.select_item(path_, index)
}

fields_with : Str -> (Fields, Session)
fields_with = |item| {
	session = session_with(item)
	(Fields.none.follow(session), session)
}

# One field in a line, as `at.x 0 number`.
listed : Str -> List(Str)
listed = |item|
	fields_with(item).0.groups.join_map(
		|g|
			g.fields.map(
				|f| {
					kind = match f.value {
						Number(_) => "number"
						Color(_) => "color"
						Tag(tags) => Str.join_with(tags, "/")
						Code => "code ${f.line.to_str()}"
					}
					"${g.name}.${f.name} ${f.text} ${kind}"
				},
			),
	)

text_of : Session -> Str
text_of = |session| session.document(path_).map_ok(|d| d.text) ?? ""

field_ : Fields, U64 -> Fields.Field
field_ = |f, index| f.groups.join_map(|g| g.fields).find_first(|o| o.index == index) ?? { index: 999, name: "", at: 0, text: "", line: 0, value: Code }

# The text of the item after the author typed into a field and pressed Enter.
typing : Str, U64, Str -> Str
typing = |item, index, text| {
	(f, session) = fields_with(item)
	after = f.drafted(field_(f, index), text).entered(session).1
	text_of(after)
}

expect listed("bench = Thing.wall(1.2, 0.5, 0.9).at(-6, h, 6).turn(Y, 0) # at(1, 2, 3)") == ["wall.half x 1.2 number", "wall.half y 0.5 number", "wall.half z 0.9 number", "at.x -6 number", "at.y h code 9", "at.z 6 number", "turn.axis Y X/Y/Z", "turn.angle 0 number"]
expect listed("Thing.prop(Capsule({ r: 0.1, half: 2 * h })).paint(0xFF30_70A0)") == ["Capsule.r 0.1 number", "Capsule.half 2 * h code 9", "paint. 0xFF30_70A0 color"]
expect listed("Thing.new({}).tune(|s| { ..s, kind: Character, report: Bool.True, size: { x: 1_000, y: -2 } })") == ["tune.kind Character Static/Kinematic/Dynamic/Character", "tune.report True False/True", "tune.size.x 1_000 number", "tune.size.y -2 number"]
expect listed("hut(4, 2).is(Kind.Crate({ hp: 3 }))") == ["hut.h 4 number", "hut.wide 2 number", "Crate.hp 3 number"]
expect listed("Thing.spawn(Kind.Lamp).copies(8, (2, 0, i))") == ["spawn. Lamp Start/Lamp", "copies.count 8 number", "copies.way.1 2 number", "copies.way.2 0 number", "copies.way.3 i code 9"]
expect listed("Thing.prop(Box({\n\t\thx: 0.5, # é (\n\n\t\thy: a.b(1) + 2,\n\t}))\n\t\t\t.at(0.U64, 1, 2)") == ["Box.hx 0.5 number", "Box.hy a.b(1) + 2 code 12", "at.x 0.U64 code 14", "at.y 1 number", "at.z 2 number"]
# A tag that no known type has, a tag of a type in another file, a text, a list, and a call as an argument with a name.
expect listed("own(Odd, Other.Lamp, \"a, (b\", [1, 2]).at(f(1), 0, 0)") == ["own.1 Odd code 9", "own.2 Other.Lamp code 9", "own.3 \"a, (b\" code 9", "own.4 [1, 2] code 9", "at.x f(1) code 9", "at.y 0 number", "at.z 0 number"]
# The names of a prefab with a record or with another number of arguments are not known.
expect listed("open(4)") == ["open. 4 number"] and listed("hut(4)") == ["hut. 4 number"]
expect listed("a = b + hut(1, 2)") == [". b + hut(1, 2) code 9"] and listed("a = b") == [". b code 9"] and listed("a = b(1).c") == ["b. 1 number"]
expect listed("hut(3).edit(&lamp, |t| t.at(0, i, 0))") == ["hut. 3 number", "edit.1 &lamp code 9", "at.x 0 number", "at.y i code 9", "at.z 0 number"] and listed("a(|t| t)") == ["a. |t| t code 9"]
expect listed("a({ r, half: 1 })") == ["a.r r code 9", "a.half 1 number"] and listed("a({ b + 1 })") == ["a. { b + 1 } code 9"]
# A constant has a value with no call.
expect listed("half = -0.5") == [". -0.5 number"] and listed("sky = 0xFF30_70A0") == [". 0xFF30_70A0 color"] and typing("half = -0.5", 0, "2") == file_of("half = 2")
expect listed("Thing.new({})") == [] and listed("a = Thing.wall(1, 2") == [] and listed("for i in [1, 2]") == [] and listed("let x = 4") == [] and listed("") == []
# A minus of a subtraction or with a space is code, and a color has 8 digits.
expect listed("a(1 - 2, - 3, 0xFF30_70A, 0xff30_70a0, 0xFF30_70G0)").map(|l| l.split_on(" ").last() ?? "") == ["9", "9", "number", "color", "9"]

# A change writes the bytes of its value and no other.
expect {
	item = |x, hp| "crate = Thing.prop(Box({ hx: ${x} })).at(0.50,  1, 2).is(Kind.Crate({ hp: ${hp} })) # é 3"
	typing(item("0.5", "3"), 0, " 0.75 ") == file_of(item("0.75", "3"))
		and typing(item("0.5", "3"), 4, "12") == file_of(item("0.5", "12"))
		and typing(item("0.5", "3"), 0, "-1_000.123456") == file_of(item("-1_000.123456", "3"))
}
# The same number in another form, and what is no number, change nothing.
expect ["0.5", "0.50", " 0.5", "", "a", "1 2", "1, 2", "1)", "- 1", "1.5.2", "0xFF30_70A0", ".5"].all(|text| typing("a(0.5)", 0, text) == file_of("a(0.5)"))
expect {
	(f, session) = fields_with("a(0.5)")
	bad = f.drafted(field_(f, 0), "1x").entered(session).0
	good = f.drafted(field_(f, 0), "2").entered(session).0
	bad.trouble == "`1x` is not a number." and good.trouble == "" and bad.shown(field_(bad, 0)) == "0.5" and bad.drafted(field_(f, 0), "2").trouble == ""
}
# The draft is that of one field, and it goes to its own item when another one is selected since.
expect {
	(f, session) = fields_with("a(0.5, 0.5)\n\tb(7, 8)")
	draft = f.drafted(field_(f, 1), " 3")
	other = session.select_item(path_, 8)
	moved = draft.follow(other)
	draft.shown(field_(f, 1)) == " 3" and draft.shown(field_(f, 0)) == "0.5"
		and field_(moved, 1).text == "8" and moved.shown(field_(moved, 1)) == "8"
		and text_of(moved.entered(other).1) == file_of("a(0.5, 3)\n\tb(7, 8)")
		and moved.entered(other).1.selected() == other.selected()
}
# The caret stays where the click put it, also when the text before it grows.
expect {
	(f, session) = fields_with("a(1)\n\tb(7, 8)")
	click = |by| {
		at = (Str.split_first(file_of("a(1)\n\tb(7, 8)"), "7").map_ok(|p| p.before.count_utf8_bytes()) ?? 0) + by
		after = f.drafted(field_(f, 0), "1.25").entered(session.select(path_, { anchor: at, caret: at + 1 })).1
		after.document(path_).map_ok(|d| (d.text, d.selection.anchor - at, d.selection.caret - at))
	}
	click(0) == Ok((file_of("a(1.25)\n\tb(7, 8)"), 3, 4))
}
# A field of code takes no text.
expect typing("a(h)", 0, "4") == file_of("a(h)") and typing("a(0.5)", 7, "4") == file_of("a(0.5)")

# A drag: one step for each 4 points, one step to undo, and back at its start the old text.
expect {
	(f, session) = fields_with("a(0.50).at(1, -2, 0).turn(Y, 0)")
	pull = |index, grid, ways| {
		held = f.grabbed(session, field_(f, index), 100, grid)
		ways.fold(session, |s, way| held.dragged(s, 100 + way))
	}
	line = |s| text_of(s).split_on("\n").get(8) ?? ""
	far = pull(0, 0.5, [4, 40, -13])
	line(far) == "\ta(0.47).at(1, -2, 0).turn(Y, 0)" and text_of(far.undo().session) == text_of(session)
		and line(pull(0, 0.5, [40, 3])) == "\ta(0.50).at(1, -2, 0).turn(Y, 0)"
		and line(pull(1, 0.5, [12])) == "\ta(0.50).at(2.5, -2, 0).turn(Y, 0)"
		and line(pull(2, 0, [8])) == "\ta(0.50).at(1, -1.98, 0).turn(Y, 0)"
		and line(pull(5, 0.5, [-4])) == "\ta(0.50).at(1, -2, 0).turn(Y, -0.2618)"
		and line(pull(5, 0, [4])) == "\ta(0.50).at(1, -2, 0).turn(Y, 0.01)"
}
# A whole number stays whole. Two drags are two steps. A tag has no drag.
expect {
	(f, session) = fields_with("a(3, Y)")
	first = f.grabbed(session, field_(f, 0), 0, 0.5)
	once = first.dragged(session, 41)
	second = first.released().grabbed(once, field_(f, 0), 0, 0.5)
	twice = second.dragged(once, -4)
	text_of(once) == file_of("a(13, Y)") and text_of(twice) == file_of("a(12, Y)") and text_of(twice.undo().session) == file_of("a(13, Y)")
		and first.is_dragging() and !first.released().is_dragging() and !f.grabbed(session, field_(f, 1), 0, 0).is_dragging()
		and text_of(first.released().dragged(session, 40)) == text_of(session)
}

expect {
	(f, session) = fields_with("a(Kind.Lamp).turn(X, 1)")
	text_of(f.picked(session, field_(f, 0), "Start")) == file_of("a(Kind.Start).turn(X, 1)")
		and text_of(f.picked(session, field_(f, 1), "Z")) == file_of("a(Kind.Lamp).turn(Z, 1)")
		and text_of(f.picked(session, field_(f, 0), "Crate")) == text_of(session)
		and text_of(f.picked(session, field_(f, 2), "Z")) == text_of(session)
}

# A color keeps its first two digits. All colors of one press are one step.
expect {
	(f, session) = fields_with("a.paint(0x8030_70A0)")
	red = f.colored(session, field_(f, 0), "#ff0001ff")
	both = f.colored(red, field_(f, 0), "#0a0B0c00")
	next = f.painting().painted().colored(red, field_(f, 0), "#0a0B0c00")
	text_of(red) == file_of("a.paint(0x8001_00FF)") and text_of(both) == file_of("a.paint(0x800C_0B0A)")
		and text_of(both.undo().session) == text_of(session) and text_of(next.undo().session) == text_of(red)
		and text_of(f.colored(session, field_(f, 0), "#a07030ff")) == text_of(session)
		and text_of(f.colored(session, field_(f, 0), "@primary")) == text_of(session)
}

# The picker is open for one field, and closes with another item.
expect {
	(f, session) = fields_with("a.paint(0xFF30_70A0)\n\tb(0xFF30_70A0)")
	open = f.toggled(field_(f, 0))
	open.is_open(field_(f, 0)) and !open.toggled(field_(f, 0)).is_open(field_(f, 0)) and !f.is_open(field_(f, 0))
		and open.follow(session).is_open(field_(f, 0)) and !open.follow(session.select_item(path_, 8)).is_open(field_(f, 0))
}

expect {
	(f, session) = fields_with("a(1, h)")
	(after, moved) = f.gone(session, field_(f, 1))
	after.jumps == 1 and moved.document(path_).map_ok(|d| d.selection.caret) == Ok(field_(f, 1).at) and f.name == "a(1, h)" and field_(f, 1).name == "2"
}
# The names of a change, for the undo.
expect {
	(f, session) = fields_with("crate = a(1).at(1, 2, 3)")
	did = |index| f.drafted(field_(f, index), "9").entered(session).1.undo().did
	did(1) == Did("changed x of `crate` in Yard.rocl") and did(0) == Did("changed `crate` in Yard.rocl")
}
expect Fields.key(session_with("a(1)")) != Fields.key(session_with("a(1)").edit("b", [{ path: path_, edit: { at: 0, removed: "", added: "# b\n" } }], Alone) ?? Session.new({})) and Fields.key(Session.new({})) == ""
expect Fields.none.follow(Session.new({})).groups == []

expect [(0.5, 2), (-0.004, 2), (12.0, 0), (1.25, 1), (-3.1, 3), (0.1 + 0.2, 6)].map(|(n, places)| Fields.written(n, places)) == ["0.5", "0", "12", "1.3", "-3.1", "0.3"]
