## Raw DEFLATE streams (RFC 1951): read those of PNG files, and write the sections of a pack.
Flate :: [].{

	## The bytes of a stream, which must be `size` bytes long. A broken stream gives an error, and
	## the work ends at `size`, so a small file cannot fill the memory.
	inflate : List(U8), U64 -> Try(List(U8), [Broken])
	inflate = |bytes, size| {
		var $out = List.with_capacity(size)
		var $bits = { word: 0, count: 0, at: 0 }
		var $last = Bool.False
		while !$last {
			head = fill(bytes, $bits)
			if head.count < 3 {
				return Err(Broken)
			}
			$last = head.word.bitwise_and(1) == 1
			kind = head.word.shr_zf_wrap(1).bitwise_and(3)
			start = drop(head, 3)
			(out, bits) = match kind {
				0 => stored(bytes, start, $out, size)?
				1 => coded(bytes, start, $out, size, fixed)?
				2 => {
					(tables, after) = read_tables(bytes, start)?
					coded(bytes, after, $out, size, tables)?
				}
				_ => return Err(Broken)
			}
			$out = out
			$bits = bits
		}
		if ($out.len() == size) Ok($out) else Err(Broken)
	}

	## A stream that `inflate` turns into `bytes`.
	deflate : List(U8) -> List(U8)
	deflate = |bytes| {
		var $out = List.with_capacity(bytes.len() // 2 + 64)
		var $bits = { word: 0, count: 0 }
		var $heads = List.repeat(0, 32768)
		var $from = 0.U64
		var $more = Bool.True
		while $more {
			found = find(bytes, $from, $heads)
			$heads = found.heads
			$from = found.at
			$more = $from < bytes.len()
			(out, bits) = put_block($out, $bits, found.tokens, !$more)
			$out = out
			$bits = bits
		}
		flush($out, $bits)
	}
}

# ---- Reading

# Bits that were read from the stream and not used yet, the next one lowest. `at` is the next byte.
Bits : { word : U64, count : U64, at : U64 }

fill : List(U8), Bits -> Bits
fill = |bytes, { word, count, at }|
	if count >= 32 {
		{ word, count, at }
	} else {
		match U32.from_le_bytes(bytes, at) {
			Ok(next) => { word: word.bitwise_or(next.to_u64().shl_wrap(count.to_u8_wrap())), count: count + 32, at: at + 4 }
			Err(_) => fill_end(bytes, { word, count, at })
		}
	}

fill_end : List(U8), Bits -> Bits
fill_end = |bytes, { word, count, at }| match bytes.get(at) {
	Ok(b) if count < 56 => fill_end(bytes, { word: word.bitwise_or(b.to_u64().shl_wrap(count.to_u8_wrap())), count: count + 8, at: at + 1 })
	_ => { word, count, at }
}

drop : Bits, U64 -> Bits
drop = |b, n| { word: b.word.shr_zf_wrap(n.to_u8_wrap()), count: b.count - n, at: b.at }

stored : List(U8), Bits, List(U8), U64 -> Try((List(U8), Bits), [Broken])
stored = |bytes, bits, out, size| {
	# The bytes that `bits` holds go back to the stream.
	at = bits.at - bits.count // 8
	len = U16.from_le_bytes(bytes, at) ? |_| Broken
	check = U16.from_le_bytes(bytes, at + 2) ? |_| Broken
	count = len.to_u64()
	if check != 65535 - len or at + 4 + count > bytes.len() or out.len() + count > size {
		return Err(Broken)
	}
	Ok((out.append_sublist(bytes, { start: at + 4, len: count }), { word: 0, count: 0, at: at + 4 + count }))
}

# A code: `quick` has the symbol and the length of each code of at most `quick_bits` bits, by
# the next bits of the stream, as symbol * 16 + length. A longer code has 0 there. `counts` and
# `symbols` give the codes by their lengths.
Code : { quick : List(U32), counts : List(U32), symbols : List(U32) }

Tables : { literals : Code, distances : Code }

quick_bits : U64
quick_bits = 10

# The code of a list of lengths. Codes that do not fit are an error. A code with unused bit
# patterns is allowed, and reading such a pattern is an error.
code_of : List(U32) -> Try(Code, [Broken])
code_of = |lengths| {
	var $counts = List.repeat(0.U32, 16)
	for length in lengths {
		$counts = add_at($counts, length.to_u64(), 1)
	}
	var $left = 1.I64
	var $offsets = [0.U32, 0]
	var $length = 1.U64
	while $length < 16 {
		n = $counts.get($length) ?? 0
		$left = $left * 2 - n.to_i64()
		if $left < 0 {
			return Err(Broken)
		}
		$offsets = $offsets.append(($offsets.get($length) ?? 0) + n)
		$length = $length + 1
	}
	var $symbols = List.repeat(0.U32, lengths.len())
	var $symbol = 0.U32
	for length in lengths {
		if length > 0 {
			$symbols = put_at($symbols, ($offsets.get(length.to_u64()) ?? 0).to_u64(), $symbol)
			$offsets = add_at($offsets, length.to_u64(), 1)
		}
		$symbol = $symbol + 1
	}
	symbols = $symbols
	counts = $counts
	Ok({ quick: quick_of(counts, symbols), counts, symbols })
}

quick_of : List(U32), List(U32) -> List(U32)
quick_of = |counts, symbols| {
	var $quick = List.repeat(0.U32, 1024)
	var $code = 0.U32
	var $place = 0.U64
	var $length = 1.U64
	while $length <= quick_bits {
		$code = $code * 2
		var $left = counts.get($length) ?? 0
		while $left > 0 {
			entry = (symbols.get($place) ?? 0) * 16 + $length.to_u32_wrap()
			var $slot = turned($code, $length).to_u64()
			while $slot < 1024 {
				$quick = put_at($quick, $slot, entry)
				$slot = $slot + (1.U64).shl_wrap($length.to_u8_wrap())
			}
			$code = $code + 1
			$place = $place + 1
			$left = $left - 1
		}
		$length = $length + 1
	}
	$quick
}

# The lowest `n` bits in the other order. A code starts with its highest bit.
turned : U32, U64 -> U32
turned = |code, n| {
	var $from = code
	var $out = 0.U32
	var $i = 0.U64
	while $i < n {
		$out = $out.shl_wrap(1).bitwise_or($from.bitwise_and(1))
		$from = $from.shr_zf_wrap(1)
		$i = $i + 1
	}
	$out
}

put_at : List(U32), U64, U32 -> List(U32)
put_at = |list, at, n| if (at < list.len()) list.set(at, n) ?? [] else list

add_at : List(U32), U64, U32 -> List(U32)
add_at = |list, at, n| {
	old = list.get(at) ?? 0
	put_at(list, at, old + n)
}

# The next symbol as symbol * 16 + length. 0 for bits that are no code.
symbol_of : Code, U64 -> U32
symbol_of = |code, word| {
	entry = code.quick.get(word.bitwise_and(1023)) ?? 0
	if (entry != 0) entry else slow_symbol(code, word)
}

slow_symbol : Code, U64 -> U32
slow_symbol = |{ counts, symbols, quick: _ }, word| {
	var $code = 0.U32
	var $first = 0.U32
	var $place = 0.U32
	var $rest = word
	var $length = 1.U64
	while $length < 16 {
		$code = $code * 2 + $rest.bitwise_and(1).to_u32_wrap()
		$rest = $rest.shr_zf_wrap(1)
		n = counts.get($length) ?? 0
		$first = $first * 2
		if $code < $first + n {
			return (symbols.get(($place + $code - $first).to_u64()) ?? 0) * 16 + $length.to_u32_wrap()
		}
		$first = $first + n
		$place = $place + n
		$length = $length + 1
	}
	0
}

# A symbol has at most 15 bits, a length 5 more bits, and a distance 13. `fill` gives 32 or more,
# so one is enough for a literal or a length, and another for its distance.
coded : List(U8), Bits, List(U8), U64, Tables -> Try((List(U8), Bits), [Broken])
coded = |bytes, start, before, size, { literals, distances }| {
	var $out = before
	var $bits = start
	while Bool.True {
		b1 = fill(bytes, $bits)
		entry = symbol_of(literals, b1.word)
		used = entry.bitwise_and(15).to_u64()
		if used == 0 or used > b1.count {
			return Err(Broken)
		}
		b2 = drop(b1, used)
		symbol = entry.shr_zf_wrap(4)
		if symbol < 256 {
			if $out.len() >= size {
				return Err(Broken)
			}
			$out = $out.append(symbol.to_u8_wrap())
			$bits = b2
		} else if symbol == 256 {
			return Ok(($out, b2))
		} else {
			(length, b3) = extra(b2, length_starts, length_bits, symbol - 257)?
			b4 = fill(bytes, b3)
			far = symbol_of(distances, b4.word)
			far_used = far.bitwise_and(15).to_u64()
			if far_used == 0 or far_used > b4.count {
				return Err(Broken)
			}
			(distance, b5) = extra(drop(b4, far_used), distance_starts, distance_bits, far.shr_zf_wrap(4))?
			have = $out.len()
			if distance > have or have + length > size {
				return Err(Broken)
			}
			$out = $out.append_range_within(have - distance, length) ?? []
			$bits = b5
		}
	}
}

# A number that starts at `starts[i]` and goes on with `more[i]` bits of the stream.
extra : Bits, List(U32), List(U32), U32 -> Try((U64, Bits), [Broken])
extra = |bits, starts, more, i| {
	first = starts.get(i.to_u64()) ? |_| Broken
	n = (more.get(i.to_u64()) ?? 0).to_u64()
	if n > bits.count {
		return Err(Broken)
	}
	mask = (1.U64).shl_wrap(n.to_u8_wrap()) - 1
	Ok((first.to_u64() + bits.word.bitwise_and(mask), drop(bits, n)))
}

read_tables : List(U8), Bits -> Try((Tables, Bits), [Broken])
read_tables = |bytes, start| {
	head = fill(bytes, start)
	if head.count < 14 {
		return Err(Broken)
	}
	literal_count = head.word.bitwise_and(31) + 257
	distance_count = head.word.shr_zf_wrap(5).bitwise_and(31) + 1
	length_count = head.word.shr_zf_wrap(10).bitwise_and(15) + 4
	var $bits = drop(head, 14)
	var $lengths = List.repeat(0.U32, 19)
	var $i = 0.U64
	while $i < length_count {
		b = fill(bytes, $bits)
		if b.count < 3 {
			return Err(Broken)
		}
		$lengths = put_at($lengths, (length_order.get($i) ?? 0).to_u64(), b.word.bitwise_and(7).to_u32_wrap())
		$bits = drop(b, 3)
		$i = $i + 1
	}
	code = code_of($lengths)?
	total = literal_count + distance_count
	var $all = List.with_capacity(total)
	while $all.len() < total {
		b = fill(bytes, $bits)
		entry = symbol_of(code, b.word)
		used = entry.bitwise_and(15).to_u64()
		if used == 0 or used > b.count {
			return Err(Broken)
		}
		rest = drop(b, used)
		symbol = entry.shr_zf_wrap(4)
		if symbol < 16 {
			$all = $all.append(symbol)
			$bits = rest
		} else {
			(bits_more, fewest) = if (symbol == 16) (2, 3) else if (symbol == 17) (3, 3) else (7, 11)
			if rest.count < bits_more or (symbol == 16 and $all.is_empty()) {
				return Err(Broken)
			}
			again = if (symbol == 16) $all.last() ?? 0 else 0
			var $times = rest.word.bitwise_and((1.U64).shl_wrap(bits_more.to_u8_wrap()) - 1) + fewest
			if $all.len() + $times > total {
				return Err(Broken)
			}
			while $times > 0 {
				$all = $all.append(again)
				$times = $times - 1
			}
			$bits = drop(rest, bits_more)
		}
	}
	lengths = $all
	literals = code_of(lengths.take_first(literal_count))?
	distances = code_of(lengths.drop_first(literal_count))?
	Ok(({ literals, distances }, $bits))
}

no_code : Code
no_code = { quick: [], counts: [], symbols: [] }

fixed : Tables
fixed = {
	literals: code_of(List.repeat(8, 144).concat(List.repeat(9, 112)).concat(List.repeat(7, 24)).concat(List.repeat(8, 8))) ?? no_code,
	distances: code_of(List.repeat(5, 30)) ?? no_code,
}

length_order : List(U32)
length_order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

length_starts : List(U32)
length_starts = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]

length_bits : List(U32)
length_bits = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]

distance_starts : List(U32)
distance_starts = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]

distance_bits : List(U32)
distance_bits = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

# ---- Writing

# A literal is its byte. A copy is length * 65536 + distance, so at least 3 * 65536.
block_tokens : U64
block_tokens = 32768

# The tokens of the next block, from byte `from`. `heads` has the place behind the last three
# bytes with each hash, 0 for none.
find : List(U8), U64, List(U32) -> { tokens : List(U32), heads : List(U32), at : U64 }
find = |bytes, from, before| {
	var $heads = before
	var $tokens = List.with_capacity(block_tokens)
	var $at = from
	while $at < bytes.len() and $tokens.len() < block_tokens {
		match U32.from_le_bytes(bytes, $at) {
			Err(_) => {
				$tokens = $tokens.append((bytes.get($at) ?? 0).to_u32())
				$at = $at + 1
			}
			Ok(four) => {
				hash = four.times_wrap(0x9E37_79B1).shr_zf_wrap(17).to_u64()
				old = ($heads.get(hash) ?? 0).to_u64()
				$heads = put_at($heads, hash, $at.to_u32_wrap() + 1)
				is_near = old > 0 and $at + 1 - old <= 32768
				if is_near and U32.from_le_bytes(bytes, old - 1) == Ok(four) {
					length = same(bytes, old - 1, $at, 4)
					$tokens = $tokens.append((length * 65536 + $at + 1 - old).to_u32_wrap())
					$at = $at + length
				} else {
					$tokens = $tokens.append(four.bitwise_and(255))
					$at = $at + 1
				}
			}
		}
	}
	{ tokens: $tokens, heads: $heads, at: $at }
}

# How many bytes from `a` and `b` are the same, at most 258. The first `known` are.
same : List(U8), U64, U64, U64 -> U64
same = |bytes, a, b, known| {
	most = (bytes.len() - b).min(258)
	var $n = known
	while $n < most and bytes.get(a + $n) == bytes.get(b + $n) {
		$n = $n + 1
	}
	$n
}

# Each length from 3 to 258 has a place in `length_starts`, and each distance one in
# `distance_starts`: the last start that is not larger.
slot_of : List(U32), U32 -> U64
slot_of = |starts, n| {
	var $low = 0.U64
	var $high = starts.len()
	while $high - $low > 1 {
		middle = ($low + $high) // 2
		if (starts.get(middle) ?? 0) <= n {
			$low = middle
		} else {
			$high = middle
		}
	}
	$low
}

Out : { word : U64, count : U64 }

put_bits : List(U8), Out, U32, U64 -> (List(U8), Out)
put_bits = |out, { word, count }, value, n| {
	full = word.bitwise_or(value.to_u64().shl_wrap(count.to_u8_wrap()))
	have = count + n
	if have >= 32 {
		w = full.to_u32_wrap()
		(
			out.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap()),
			{ word: full.shr_zf_wrap(32), count: have - 32 },
		)
	} else {
		(out, { word: full, count: have })
	}
}

flush : List(U8), Out -> List(U8)
flush = |out, { word, count }| if (count == 0) out else flush(out.append(word.to_u8_wrap()), { word: word.shr_zf_wrap(8), count: count.minus_saturated(8) })

put_block : List(U8), Out, List(U32), Bool -> (List(U8), Out)
put_block = |before, bits_before, tokens, is_last| {
	# One symbol more in each alphabet, so that each code has at least two symbols.
	var $literal_uses = List.repeat(0.U32, 286).set(0, 1) ?? []
	$literal_uses = put_at($literal_uses, 256, 1)
	var $distance_uses = List.repeat(0.U32, 30).set(0, 1) ?? []
	$distance_uses = put_at($distance_uses, 1, 1)
	for t in tokens {
		if t < 256 {
			$literal_uses = add_at($literal_uses, t.to_u64(), 1)
		} else {
			$literal_uses = add_at($literal_uses, 257 + slot_of(length_starts, t.shr_zf_wrap(16)), 1)
			$distance_uses = add_at($distance_uses, slot_of(distance_starts, t.bitwise_and(0xFFFF)), 1)
		}
	}
	literals = codes_of(lengths_for($literal_uses))
	distances = codes_of(lengths_for($distance_uses))
	var $out = before
	var $bits = bits_before
	# The lengths are written with a code in which each length from 0 to 15 has 4 bits.
	header = [(if (is_last) 5 else 4, 3), (29, 5), (29, 5), (15, 4)]
		.concat(length_order.map(|n| (if (n < 16) 4.U32 else 0, 3.U64)))
		.concat(literals.concat(distances).map(|c| (turned(c.bitwise_and(15), 4), 4)))
	for (value, n) in header {
		(out, bits) = put_bits($out, $bits, value, n)
		$out = out
		$bits = bits
	}
	for t in tokens {
		if t < 256 {
			(out, bits) = put_code($out, $bits, literals, t.to_u64())
			$out = out
			$bits = bits
		} else {
			(length, distance) = (t.shr_zf_wrap(16), t.bitwise_and(0xFFFF))
			(l, d) = (slot_of(length_starts, length), slot_of(distance_starts, distance))
			(o1, b1) = put_code($out, $bits, literals, 257 + l)
			(o2, b2) = put_bits(o1, b1, length - (length_starts.get(l) ?? 0), (length_bits.get(l) ?? 0).to_u64())
			(o3, b3) = put_code(o2, b2, distances, d)
			(o4, b4) = put_bits(o3, b3, distance - (distance_starts.get(d) ?? 0), (distance_bits.get(d) ?? 0).to_u64())
			$out = o4
			$bits = b4
		}
	}
	put_code($out, $bits, literals, 256)
}

put_code : List(U8), Out, List(U32), U64 -> (List(U8), Out)
put_code = |out, bits, codes, symbol| {
	c = codes.get(symbol) ?? 0
	put_bits(out, bits, c.shr_zf_wrap(4), c.bitwise_and(15).to_u64())
}

# The length of the code of each symbol, at most 15, from how often each is used. Symbols that
# are not used get 0.
lengths_for : List(U32) -> List(U32)
lengths_for = |uses| {
	leaves = uses
		.map_with_index(|n, i| n.to_u64() * 1024 + i)
		.keep_if(|k| k >= 1024)
		.sort()
	depths = depths_of(leaves.map(|k| k // 1024))
	if depths.fold(0.U32, |most, d| most.max(d)) > 15 {
		# Uses that lie closer together give a flatter tree.
		lengths_for(uses.map(|n| if (n == 0) 0 else n // 2 + 1))
	} else {
		var $lengths = List.repeat(0.U32, uses.len())
		var $i = 0.U64
		while $i < leaves.len() {
			$lengths = put_at($lengths, (leaves.get($i) ?? 0) % 1024, depths.get($i) ?? 0)
			$i = $i + 1
		}
		$lengths
	}
}

# The depths of the leaves in the Huffman tree of these weights, which grow. The joined nodes
# also come in the order of their weights, so the two smallest are at the front of two queues.
depths_of : List(U64) -> List(U32)
depths_of = |weights| {
	n = weights.len()
	var $weights = weights
	var $parents = List.repeat(0.U32, 2 * n)
	var $leaf = 0.U64
	var $joined = n
	while $weights.len() + 1 < 2 * n {
		(a, leaf1, joined1) = smaller($weights, n, $leaf, $joined)
		(b, leaf2, joined2) = smaller($weights, n, leaf1, joined1)
		node = $weights.len()
		sum = ($weights.get(a) ?? 0) + ($weights.get(b) ?? 0)
		$weights = $weights.append(sum)
		$parents = put_at($parents, a, node.to_u32_wrap())
		$parents = put_at($parents, b, node.to_u32_wrap())
		$leaf = leaf2
		$joined = joined2
	}
	var $depths = List.repeat(0.U32, 2 * n)
	var $i = (2 * n).minus_saturated(2)
	while $i > 0 {
		$i = $i - 1
		up = ($depths.get(($parents.get($i) ?? 0).to_u64()) ?? 0) + 1
		$depths = put_at($depths, $i, up)
	}
	$depths.take_first(n)
}

smaller : List(U64), U64, U64, U64 -> (U64, U64, U64)
smaller = |weights, n, leaf, joined| {
	is_leaf = leaf < n and (joined >= weights.len() or (weights.get(leaf) ?? 0) <= (weights.get(joined) ?? 0))
	if (is_leaf) (leaf, leaf + 1, joined) else (joined, leaf, joined + 1)
}

# The code of each symbol, its first bit lowest, as code * 16 + length.
codes_of : List(U32) -> List(U32)
codes_of = |lengths| {
	var $next = [0.U32]
	var $code = 0.U32
	var $length = 1.U32
	while $length < 16 {
		$next = $next.append($code)
		size = $length
		$code = ($code + lengths.count_if(|l| l == size).to_u32_wrap()) * 2
		$length = $length + 1
	}
	var $codes = List.with_capacity(lengths.len())
	for l in lengths {
		code = $next.get(l.to_u64()) ?? 0
		$codes = $codes.append(if (l == 0) 0 else turned(code, l.to_u64()) * 16 + l)
		$next = add_at($next, l.to_u64(), 1)
	}
	$codes
}

# Tests.

# Some bytes that look like data: runs, copies and noise.
noise : U64 -> List(U8)
noise = |n| {
	var $out = List.with_capacity(n)
	var $seed = 1.U32
	while $out.len() < n {
		$seed = $seed.times_wrap(1664525).plus_wrap(1013904223)
		pick = $seed.shr_zf_wrap(24)
		have = $out.len()
		$out = if (pick < 40 and have > 300) $out.append_range_within(have - 1 - pick.to_u64() * 7, 3 + pick.to_u64() * 7) ?? [] else $out.append((pick % 23).to_u8_wrap())
	}
	$out.take_first(n)
}

expect [0, 1, 2, 3, 4, 5, 100, 5000, 200000].all(|n| Flate.inflate(Flate.deflate(noise(n)), n) == Ok(noise(n)))

expect Flate.inflate(Flate.deflate(List.repeat(7, 100000)), 100000) == Ok(List.repeat(7, 100000)) and Flate.deflate(List.repeat(7, 100000)).len() < 1000

# Streams of zlib: "hello hello hello hello" with the fixed code, and stored "abc".
expect Flate.inflate([0xCB, 0x48, 0xCD, 0xC9, 0xC9, 0x57, 0xC8, 0x40, 0x27, 0x01], 23) == Ok("hello hello hello hello".to_utf8())

expect Flate.inflate([1, 3, 0, 0xFC, 0xFF, 'a', 'b', 'c'], 3) == Ok("abc".to_utf8())

# A stream with another size, a cut stream and a changed stream do not crash.
expect {
	stream = Flate.deflate(noise(3000))
	var $all = Flate.inflate(stream, 2999) == Err(Broken) and Flate.inflate(stream, 3001) == Err(Broken)
	var $at = 0.U64
	while $at < stream.len() {
		$all = $all and Flate.inflate(stream.take_first($at), 3000) == Err(Broken)
		changed = stream.set($at, (stream.get($at) ?? 0).bitwise_xor(0x55)) ?? []
		$all = $all and (Flate.inflate(changed, 3000) ?? noise(3000)).len() == 3000
		$at = $at + 37
	}
	$all
}

# Uses like the Fibonacci numbers make the deepest tree.
expect {
	uses = List.repeat(0, 30).fold([1.U32, 1], |l, _| l.append((l.get(l.len() - 1) ?? 0) + (l.get(l.len() - 2) ?? 0)))
	lengths = lengths_for(uses)
	lengths.all(|l| l >= 1 and l <= 15) and code_of(lengths).is_ok()
}

expect code_of([1, 1, 1]) == Err(Broken)
