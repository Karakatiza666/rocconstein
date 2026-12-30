import core.Editor
import math.Quat
import math.Vec3
import rocl.Doc
import rocl.Lex
import rocl.Words

## The numbers in the text of an item that say where it is: those of its last `.at(x, y, z)` and
## of its last `.turn(axis, angle)`. A drag changes these numbers and no other byte.
##
## Only the calls of the item itself count, not those inside of brackets such as
## `.edit(&lamp, |t| t.at(0, 2, 0))`.
Spot := { place : [NoPlace, Place(Place)], turn : [NoTurn, Turn(Turn)] }.{

	## A number of the text, or other code. `at` is its byte in the file.
	Arg : { at : U64, len : U64, value : [Number(F64), Code(Str)] }

	Place : { x : Arg, y : Arg, z : Arg }

	## `about`: the axis relative to the owner. It is unknown when a turn before this one is no
	## number. `around`: the turn moves an item around its place only when it comes after `.at`.
	Turn : { axis : [X, Y, Z], about : [About(Vec3.Vec3), Unknown], angle : Arg, around : [Place, Item] }

	read : Doc, U64 -> Spot
	read = |doc, index|
		match Doc.items(doc).get(index) {
			Ok(item) => of_calls(calls(Doc.bytes(doc), Words.tokens(Doc.bytes(doc), item.at + item.piece.expr, item.at + item.piece.end)))
			Err(_) => { place: NoPlace, turn: NoTurn }
		}

	## The arguments in the order x, y, z.
	args : Place -> List(Arg)
	args = |p| [p.x, p.y, p.z]

	## The edit that writes new numbers in the place of old ones, in the order of the text. An
	## argument that has its number already keeps its text.
	edit : Doc, List({ arg : Arg, to : F64 }) -> Try(Editor.Edit, [NoChange])
	edit = |doc, numbers| {
		changed = numbers.keep_if(|n| n.arg.value != Number(n.to))
		first = changed.first() ? |_| NoChange
		last = changed.last() ? |_| NoChange
		src = Doc.bytes(doc)
		text = |from, end| Str.from_utf8_lossy(src.sublist({ start: from, len: end - from }))
		(added, _) = changed.fold(("", first.arg.at), |(out, from), n| ("${out}${text(from, n.arg.at)}${number(n.to)}", n.arg.at + n.arg.len))
		Ok({ at: first.arg.at, removed: text(first.arg.at, last.arg.at + last.arg.len), added })
	}

	## A number as an author writes it, with at most 4 decimals.
	number : F64 -> Str
	number = |value| {
		parts = (value.abs() * 10000 + 0.5).to_u64_wrap()
		whole = parts // 10000
		rest = parts % 10000
		sign = if (value < 0 and parts > 0) "-" else ""
		if rest == 0 {
			"${sign}${whole.to_str()}"
		} else {
			digits = (10000 + rest).to_str().drop_prefix("1").to_utf8()
			kept = digits.take_first(digits.find_last_index(|d| d != '0').map_ok(|i| i + 1) ?? 0)
			"${sign}${whole.to_str()}.${Str.from_utf8_lossy(kept)}"
		}
	}

	unit : [X, Y, Z] -> Vec3.Vec3
	unit = |axis|
		match axis {
			X => { x: 1, y: 0, z: 0 }
			Y => { x: 0, y: 1, z: 0 }
			Z => { x: 0, y: 0, z: 1 }
		}
}

Call : { name : Str, args : List(Arg), first : Str }

# The method calls outside of brackets, in order.
calls : List(U8), List(Lex.Token) -> List(Call)
calls = |src, tokens| {
	var $calls = []
	var $i = 0
	while $i < tokens.len() {
		match tokens.drop_first($i).take_first(3) {
			[dot, name, open] if dot.kind == Op and dot.depth == 0 and word(src, dot) == "." and name.kind == Word and open.kind == Open and open.depth == 0 and word(src, open) == "(" => {
				inside = tokens.drop_first($i + 3).keep_until(|t| t.kind == Close and t.depth == 0)
				args = split(src, inside)
				$calls = $calls.append({ name: word(src, name), args: args.map(|a| arg(src, a)), first: inside.first().map_ok(|t| word(src, t)) ?? "" })
				$i = $i + 3 + inside.len()
			}
			_ => {
				$i = $i + 1
			}
		}
	}
	$calls
}

word : List(U8), Lex.Token -> Str
word = |src, t| Str.from_utf8_lossy(Lex.bytes(src, t))

split : List(U8), List(Lex.Token) -> List(List(Lex.Token))
split = |src, tokens| {
	var $args = []
	var $arg = []
	for t in tokens {
		if t.depth == 1 and t.kind == Op and word(src, t) == "," {
			$args = $args.append($arg)
			$arg = []
		} else if t.kind != Comment {
			$arg = $arg.append(t)
		}
	}
	if ($arg.is_empty()) $args else $args.append($arg)
}

arg : List(U8), List(Lex.Token) -> Arg
arg = |src, tokens| {
	at = tokens.first().map_ok(|t| t.at) ?? 0
	len = tokens.last().map_ok(|t| t.at + t.len) ?? at
	text = Str.from_utf8_lossy(src.sublist({ start: at, len: len - at }))
	read = |t, sign|
		match F64.from_str(word(src, t).replace_each("_", "")) {
			Ok(n) => Number(sign * n)
			Err(_) => Code(text)
		}
	value = match tokens {
		[t] if t.kind == Number => read(t, 1)
		[minus, t] if word(src, minus) == "-" and t.kind == Number => read(t, -1)
		_ => Code(text)
	}
	{ at, len: len - at, value }
}

of_calls : List(Call) -> Spot
of_calls = |all| {
	# `copies` makes a group around the item. What comes after it is about the group.
	group = all.find_last_index(|c| c.name == "copies").map_ok(|i| i + 1) ?? 0
	outer = all.drop_first(group)
	if outer.any(|c| c.name == "at" or c.name == "turn") {
		spot_of(outer)
	} else if group == 0 {
		{ place: NoPlace, turn: NoTurn }
	} else {
		{ place: spot_of(all.take_first(group)).place, turn: NoTurn }
	}
}

spot_of : List(Call) -> Spot
spot_of = |list| {
	is_at = |c| c.name == "at" and c.args.len() == 3
	last = list.find_last_index(is_at)
	place = match last.map_ok(|i| list.get(i)) {
		Ok(Ok({ args: [x, y, z], .. })) => Place({ x, y, z })
		_ => NoPlace
	}
	turns = |calls_of| calls_of.keep_if(|c| c.name == "turn")
	turn = match last {
		Err(_) => turn_of(turns(list), Item)
		Ok(i) => {
			after = turns(list.drop_first(i + 1))
			if !after.is_empty() {
				turn_of(after, Place)
			} else {
				before = list.take_first(i)
				from = before.find_last_index(is_at).map_ok(|n| n + 1) ?? 0
				turn_of(turns(before.drop_first(from)), Item)
			}
		}
	}
	{ place, turn }
}

# The last one of the turns at one place.
turn_of : List(Call), [Place, Item] -> [NoTurn, Turn(Spot.Turn)]
turn_of = |turns, around| {
	axis_of = |c|
		match (c.first, c.args.len()) {
			("X", 2) => Ok(X)
			("Y", 2) => Ok(Y)
			("Z", 2) => Ok(Z)
			_ => Err(NoAxis)
		}
	angle_of = |c| c.args.get(1) ?? { at: 0, len: 0, value: Code("") }
	match turns.last().map_ok(|c| (axis_of(c), angle_of(c))) {
		Ok((Ok(axis), angle)) => {
			before = turns.drop_last(1).fold(
				Ok(Quat.identity),
				|so_far, c|
					match (so_far, axis_of(c), angle_of(c).value) {
						(Ok(q), Ok(a), Number(n)) => Ok(Quat.mul(q, Quat.from_axis_angle(Spot.unit(a), n.to_f32_wrap())))
						_ => Err(Unknown)
					},
			)
			about = match before {
				Ok(q) => About(Quat.rotate(Spot.unit(axis), q))
				Err(Unknown) => Unknown
			}
			Turn({ axis, about, angle, around })
		}
		_ => NoTurn
	}
}

# For the tests: the item in a level, and its spot.
sample : Str -> (Doc, Spot)
sample = |line| {
	doc = Doc.read("y : Level({})\ny = Level.new({})\n\t${line}\n")
	(doc, Spot.read(doc, 2))
}

values : Spot -> List([Number(F64), Code(Str)])
values = |s|
	match s.place {
		Place(p) => Spot.args(p).map(|a| a.value)
		NoPlace => []
	}

expect values(sample("a = Thing.wall(1, 1, 1).at(-6, 0.5, 1_000)").1) == [Number(-6), Number(0.5), Number(1000)]
expect values(sample("a = hut(4).at(2 * i, h, 0).edit(&lamp, |t| t.at(0, 2, 0))").1) == [Code("2 * i"), Code("h"), Number(0)]
expect values(sample("a = Thing.wall(1, 1, 1).at(1, 2, 3).at(4, 5, 6)").1) == [Number(4), Number(5), Number(6)]
expect values(sample("a = crate.at(-7, 0.5, 0).copies(8, (2, 0, 0))").1) == [Number(-7), Number(0.5), Number(0)]
expect values(sample("a = Thing.wall(1, 1, 1)").1) == [] and values(sample("a = near.at(3)").1) == []

expect {
	turn = |line|
		match sample(line).1.turn {
			Turn(t) => (Str.inspect(t.axis), t.angle.value, t.around)
			NoTurn => ("", Code(""), Item)
		}
	turn("a = hut(3).at(1, 0, 0).turn(Y, 0.5)") == ("Y", Number(0.5), Place)
		and turn("a = hut(3).turn(X, -1).at(1, 0, 0)") == ("X", Number(-1), Item)
		and turn("a = hut(3).turn(X, 1).turn(Z, 2).at(1, 0, 0)") == ("Z", Number(2), Item)
		and turn("a = hut(3).turn(X, 1).at(0, 0, 0).at(1, 0, 0)").0 == ""
		and turn("a = hut(3).at(1, 0, 0).turn(Y, 1).copies(2, (1, 0, 0))").0 == ""
}

# A turn before another one turns its axis along.
expect
	match sample("a = b.turn(X, 1.5707964).turn(Y, 1)").1.turn {
		Turn({ about: About(v), .. }) => Vec3.length(Vec3.sub(v, { x: 0, y: 0, z: 1 })) < 0.001
		_ => False
	}
expect
	match sample("a = b.turn(X, i).turn(Y, 1)").1.turn {
		Turn({ about: Unknown, .. }) => True
		_ => False
	}

# The edit has only the changed numbers and what is between them.
expect {
	(doc, spot) = sample("a = Thing.wall(1, 1, 1).at(-6,  h, 8.0).paint(1) # at(1, 2, 3)")
	moved = |x, z|
		match spot.place {
			Place(p) => Spot.edit(doc, [{ arg: p.x, to: x }, { arg: p.z, to: z }]).map_ok(|e| (e.removed, e.added))
			NoPlace => Err(NoChange)
		}
	moved(-5.5, 7) == Ok(("-6,  h, 8.0", "-5.5,  h, 7"))
		and moved(-6, 7.25) == Ok(("8.0", "7.25"))
		and moved(2, 8) == Ok(("-6", "2"))
		and moved(-6, 8) == Err(NoChange)
}

expect [0, -0.00001, 6, -6, 0.5, -0.25, 1.00004, 12.0305, 0.0001].map(Spot.number) == ["0", "0", "6", "-6", "0.5", "-0.25", "1", "12.0305", "0.0001"]
