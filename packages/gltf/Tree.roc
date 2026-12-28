## A JSON text as a value. glTF names extensions and `extras` by keys that a Roc record cannot
## have, so the typed JSON reader does not fit.
Tree := [Null, Truth(Bool), Number(F64), Text(Str), Items(List(Tree)), Fields(List({ name : Str, value : Tree }))].{

	max_bytes : U64
	max_bytes = 16_777_216

	## Lists and objects inside each other.
	max_depth : U64
	max_depth = 64

	## Read a whole text. Broken JSON gives a message with the byte, never a crash.
	parse : List(U8) -> Try(Tree, [BadJson(Str)])
	parse = |bytes| {
		if bytes.len() > Tree.max_bytes {
			return Err(BadJson("the JSON part has more than 16 MiB"))
		}
		(tree, at) = value(bytes, skip(bytes, 0), 0)?
		if (skip(bytes, at) == bytes.len()) Ok(tree) else Err(broken(at))
	}

	## The value of a field, or `Null` when there is no such field.
	get : Tree, Str -> Tree
	get = |tree, name| match tree {
		Fields(list) => match list.find_first(|f| f.name == name) {
			Ok(f) => f.value
			Err(_) => Null
		}
		_ => Null
	}

	## The items of a list. Another value has none.
	items : Tree -> List(Tree)
	items = |tree| match tree {
		Items(list) => list
		_ => []
	}

	fields : Tree -> List({ name : Str, value : Tree })
	fields = |tree| match tree {
		Fields(list) => list
		_ => []
	}

	text : Tree -> Try(Str, [Missing])
	text = |tree| match tree {
		Text(t) => Ok(t)
		_ => Err(Missing)
	}

	number : Tree -> Try(F64, [Missing])
	number = |tree| match tree {
		Number(n) => Ok(n)
		_ => Err(Missing)
	}

	## A whole number from 0 to 2^32 - 1, so sums and products of two of them fit a U64.
	whole : Tree -> Try(U64, [Missing])
	whole = |tree| match tree {
		Number(n) if n >= 0 and n <= 4294967295 and n.to_u64_wrap().to_f64() == n => Ok(n.to_u64_wrap())
		_ => Err(Missing)
	}

	## `true`, or a number that is not 0, as tools write a check box.
	is_true : Tree -> Bool
	is_true = |tree| match tree {
		Truth(b) => b
		Number(n) => n > 0 or n < 0
		_ => Bool.False
	}

	is_null : Tree -> Bool
	is_null = |tree| match tree {
		Null => Bool.True
		_ => Bool.False
	}
}

max_fields : U64
max_fields = 4096

broken : U64 -> [BadJson(Str)]
broken = |at| BadJson("the JSON part is broken at byte ${at.to_str()}")

byte_at : List(U8), U64 -> U8
byte_at = |bytes, at| bytes.get(at) ?? 0

skip : List(U8), U64 -> U64
skip = |bytes, from| {
	var $at = from
	while is_space(byte_at(bytes, $at)) {
		$at = $at + 1
	}
	$at
}

is_space : U8 -> Bool
is_space = |b| b == ' ' or b == '\n' or b == '\t' or b == '\r'

value : List(U8), U64, U64 -> Try((Tree, U64), [BadJson(Str)])
value = |bytes, at, depth| {
	if depth > Tree.max_depth {
		return Err(BadJson("the JSON part has more than 64 levels"))
	}
	match byte_at(bytes, at) {
		'{' => object(bytes, at + 1, depth)
		'[' => list_of(bytes, at + 1, depth)
		'"' => {
			(t, end) = string(bytes, at + 1)?
			Ok((Text(t), end))
		}
		't' => word(bytes, at, "true", Truth(Bool.True))
		'f' => word(bytes, at, "false", Truth(Bool.False))
		'n' => word(bytes, at, "null", Null)
		_ => numeral(bytes, at)
	}
}

word : List(U8), U64, Str, Tree -> Try((Tree, U64), [BadJson(Str)])
word = |bytes, at, name, tree| {
	want = name.to_utf8()
	if (bytes.sublist({ start: at, len: want.len() }) == want) Ok((tree, at + want.len())) else Err(broken(at))
}

object : List(U8), U64, U64 -> Try((Tree, U64), [BadJson(Str)])
object = |bytes, from, depth| {
	var $fields = []
	var $at = skip(bytes, from)
	if byte_at(bytes, $at) == '}' {
		return Ok((Fields([]), $at + 1))
	}
	while Bool.True {
		if byte_at(bytes, $at) != '"' {
			return Err(broken($at))
		}
		(name, after_name) = string(bytes, $at + 1)?
		colon = skip(bytes, after_name)
		if byte_at(bytes, colon) != ':' {
			return Err(broken(colon))
		}
		(tree, after) = value(bytes, skip(bytes, colon + 1), depth + 1)?
		$fields = $fields.append({ name, value: tree })
		# `get` looks at each field.
		if $fields.len() > max_fields {
			return Err(BadJson("an object of the JSON part has more than 4096 fields"))
		}
		end = skip(bytes, after)
		match byte_at(bytes, end) {
			',' => {
				$at = skip(bytes, end + 1)
			}
			'}' => return Ok((Fields($fields), end + 1))
			_ => return Err(broken(end))
		}
	}
}

list_of : List(U8), U64, U64 -> Try((Tree, U64), [BadJson(Str)])
list_of = |bytes, from, depth| {
	var $items = []
	var $at = skip(bytes, from)
	if byte_at(bytes, $at) == ']' {
		return Ok((Items([]), $at + 1))
	}
	while Bool.True {
		(tree, after) = value(bytes, $at, depth + 1)?
		$items = $items.append(tree)
		end = skip(bytes, after)
		match byte_at(bytes, end) {
			',' => {
				$at = skip(bytes, end + 1)
			}
			']' => return Ok((Items($items), end + 1))
			_ => return Err(broken(end))
		}
	}
}

numeral : List(U8), U64 -> Try((Tree, U64), [BadJson(Str)])
numeral = |bytes, at| {
	var $end = at
	while is_numeral(byte_at(bytes, $end)) {
		$end = $end + 1
	}
	digits = Str.from_utf8(bytes.sublist({ start: at, len: $end - at })) ?? ""
	match F64.from_str(digits) {
		Ok(n) if n.is_finite() => Ok((Number(n), $end))
		_ => Err(broken(at))
	}
}

is_numeral : U8 -> Bool
is_numeral = |b| (b >= '0' and b <= '9') or b == '-' or b == '+' or b == '.' or b == 'e' or b == 'E'

# The text from behind its first quote, and the place behind its last one.
string : List(U8), U64 -> Try((Str, U64), [BadJson(Str)])
string = |bytes, from| {
	var $end = from
	while $end < bytes.len() and byte_at(bytes, $end) != '"' and byte_at(bytes, $end) != '\\' {
		$end = $end + 1
	}
	plain = bytes.sublist({ start: from, len: $end - from })
	if byte_at(bytes, $end) == '"' {
		match Str.from_utf8(plain) {
			Ok(t) => Ok((t, $end + 1))
			Err(_) => Err(broken(from))
		}
	} else {
		escaped(bytes, $end, plain)
	}
}

# The rest of a text that has a backslash.
escaped : List(U8), U64, List(U8) -> Try((Str, U64), [BadJson(Str)])
escaped = |bytes, from, start| {
	var $out = List.with_capacity(start.len() + 16).append_sublist(start, { start: 0, len: start.len() })
	var $at = from
	while $at < bytes.len() {
		match byte_at(bytes, $at) {
			'"' => match Str.from_utf8($out) {
				Ok(t) => return Ok((t, $at + 1))
				Err(_) => return Err(broken(from))
			}
			'\\' => {
				kind = byte_at(bytes, $at + 1)
				if kind == 'u' {
					high = hex4(bytes, $at + 2)?
					is_pair = high >= 0xD800 and high < 0xDC00 and byte_at(bytes, $at + 6) == '\\' and byte_at(bytes, $at + 7) == 'u'
					low = if (is_pair) hex4(bytes, $at + 8)? else 0
					if is_pair and low >= 0xDC00 and low < 0xE000 {
						$out = put_code($out, 0x10000 + (high - 0xD800) * 1024 + (low - 0xDC00))
						$at = $at + 12
					} else {
						# A half pair stands for no character.
						$out = put_code($out, if (high >= 0xD800 and high < 0xE000) 0xFFFD else high)
						$at = $at + 6
					}
				} else {
					plain = match kind {
						'n' => '\n'
						't' => '\t'
						'r' => '\r'
						'b' => 8
						'f' => 12
						'"' => '"'
						'\\' => '\\'
						'/' => '/'
						_ => return Err(broken($at))
					}
					$out = $out.append(plain)
					$at = $at + 2
				}
			}
			b => {
				$out = $out.append(b)
				$at = $at + 1
			}
		}
	}
	Err(broken(from))
}

hex4 : List(U8), U64 -> Try(U32, [BadJson(Str)])
hex4 = |bytes, at| {
	var $code = 0.U32
	var $i = 0.U64
	while $i < 4 {
		b = byte_at(bytes, at + $i)
		digit = if b >= '0' and b <= '9' {
			b - '0'
		} else if b >= 'a' and b <= 'f' {
			b - 'a' + 10
		} else if b >= 'A' and b <= 'F' {
			b - 'A' + 10
		} else {
			return Err(broken(at))
		}
		$code = $code * 16 + digit.to_u32()
		$i = $i + 1
	}
	Ok($code)
}

put_code : List(U8), U32 -> List(U8)
put_code = |out, code| {
	tail = |shift| (0x80 + code.shr_zf_wrap(shift).bitwise_and(0x3F)).to_u8_wrap()
	if code < 0x80 {
		out.append(code.to_u8_wrap())
	} else if code < 0x800 {
		out.append((0xC0 + code.shr_zf_wrap(6)).to_u8_wrap()).append(tail(0))
	} else if code < 0x10000 {
		out.append((0xE0 + code.shr_zf_wrap(12)).to_u8_wrap()).append(tail(6)).append(tail(0))
	} else {
		out.append((0xF0 + code.shr_zf_wrap(18)).to_u8_wrap()).append(tail(12)).append(tail(6)).append(tail(0))
	}
}

# Tests.

read : Str -> Try(Tree, [BadJson(Str)])
read = |t| Tree.parse(t.to_utf8())

expect {
	tree = read(" { \"a\" : [1, -2.5e2, true, null], \"b\":{\"KHR_x\":\"q\"}, \"c\": [], \"d\": {} } ") ?? Null
	list = tree.get("a").items()
	list.map(|t| t.number() ?? 0) == [1, -250, 0, 0]
		and list.map(|t| t.is_true()) == [Bool.True, Bool.True, Bool.True, Bool.False]
		and tree.get("b").get("KHR_x").text() == Ok("q")
		and tree.get("c").items().is_empty()
		and tree.fields().map(|f| f.name) == ["a", "b", "c", "d"]
		and tree.get("nope").is_null()
}

# Escapes, with a pair of surrogates and half of one.
expect (read("\"a\\n\\u00e9\\u20AC\\ud83d\\ude00\\ud83dz\\\"\\/\"") ?? Null).text() == Ok("a\né€😀\u(FFFD)z\"/")

# Every cut of a text is an error.
expect {
	whole = "{\"a\":[1,{\"b\":\"c\\u0041\"},false]}".to_utf8()
	var $all = Tree.parse(whole).is_ok()
	var $len = 0.U64
	while $len < whole.len() {
		$all = $all and Tree.parse(whole.take_first($len)).is_err()
		$len = $len + 1
	}
	$all
}

expect ["", "1 2", "[1,]", "{\"a\"}", "{\"a\":}", "{a:1}", "nul", "1e999", "--1", "\"\\x\"", "\"\\u12g4\"", "[1}", "\"abc"].all(|t| read(t).is_err())

# Lists inside each other stop at the limit.
expect read(Str.repeat("[", 64).concat(Str.repeat("]", 64))).is_ok() and read(Str.repeat("[", 100000)).is_err()

expect [Number(3), Number(-1), Number(1.5), Number(4294967296), Null].map(|t| Tree.whole(t).is_ok()) == [Bool.True, Bool.False, Bool.False, Bool.False, Bool.False]
