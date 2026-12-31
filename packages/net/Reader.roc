## Reads numbers from bytes that can come from anywhere. A read past the end gives 0 and sets
## `bad`, so a caller reads all that it wants and asks `bad` once, before it uses the values.
Reader := { bytes : List(U8), at : U64, bad : Bool }.{

	of : List(U8) -> Reader
	of = |bytes| { bytes, at: 0, bad: False }

	u8 : Reader -> (U8, Reader)
	u8 = |r| match r.bytes.get(r.at) {
		Ok(b) => (b, { ..r, at: r.at + 1 })
		Err(_) => (0, { ..r, bad: True })
	}

	u32 : Reader -> (U32, Reader)
	u32 = |r| match U32.from_le_bytes(r.bytes, r.at) {
		Ok(n) => (n, { ..r, at: r.at + 4 })
		Err(_) => (0, { ..r, bad: True })
	}

	u64 : Reader -> (U64, Reader)
	u64 = |r| {
		(low, r1) = r.u32()
		(high, r2) = r1.u32()
		(low.to_u64().bitwise_or(high.to_u64().shl_wrap(32)), r2)
	}

	## An unsigned LEB128 number of at most 5 bytes and 32 bits.
	number : Reader -> (U64, Reader)
	number = |r| {
		var $n = 0.U64
		var $r = r
		var $i = 0.U8
		var $more = True
		while $more {
			(b, r1) = $r.u8()
			$r = r1
			$n = $n.bitwise_or(b.bitwise_and(0x7F).to_u64().shl_wrap(7 * $i))
			$i = $i + 1
			$more = b >= 0x80 and $i < 5
			if (b >= 0x80 and $i == 5) or $n > 0xFFFF_FFFF {
				$r = { ..$r, bad: True }
			}
		}
		($n, $r)
	}

	## The next `len` bytes. They share the memory of the whole message.
	take : Reader, U64 -> (List(U8), Reader)
	take = |r, len|
		if len <= r.left() {
			(r.bytes.sublist({ start: r.at, len }), { ..r, at: r.at + len })
		} else {
			([], { ..r, bad: True })
		}

	left : Reader -> U64
	left = |r| r.bytes.len() - r.at

	## A text of a byte count and the bytes. Bytes that are no UTF-8 are bad.
	text : Reader -> (Str, Reader)
	text = |r| {
		(len, r1) = r.u8()
		(bytes, r2) = r1.take(len.to_u64())
		match Str.from_utf8(bytes) {
			Ok(s) => (s, r2)
			Err(_) => ("", { ..r2, bad: True })
		}
	}

	# ---- the other direction

	put_u32 : List(U8), U32 -> List(U8)
	put_u32 = |out, n| n.to_u64().append_le_bytes_to(out, 4) ?? []

	put_u64 : List(U8), U64 -> List(U8)
	put_u64 = |out, n| n.append_le_bytes_to(out, 8) ?? []

	## `number` reads it. `n` has at most 32 bits.
	put_number : List(U8), U64 -> List(U8)
	put_number = |out, n| {
		var $out = out
		var $n = n
		while $n >= 0x80 {
			$out = $out.append($n.to_u8_wrap().bitwise_or(0x80))
			$n = $n // 128
		}
		$out.append($n.to_u8_wrap())
	}

	## `text` reads it: the first `most` bytes of the text, at most 255, cut between two characters.
	put_text : List(U8), Str, U64 -> List(U8)
	put_text = |out, s, most| {
		bytes = s.to_utf8()
		var $len = bytes.len().min(most).min(255)
		# A byte 0b10xx_xxxx continues a character.
		while $len > 0 and $len < bytes.len() and (bytes.get($len) ?? 0).bitwise_and(0xC0) == 0x80 {
			$len = $len - 1
		}
		out.append($len.to_u8_wrap()).append_sublist(bytes, { start: 0, len: $len })
	}
}

expect [0, 1, 127, 128, 300, 0xFFFF_FFFF].all(
	|n| {
		(got, r) = Reader.of(Reader.put_number([], n)).number()
		got == n and !r.bad and r.left() == 0
	},
)

# Cut, too long, and more than 32 bits.
expect [[], [0x80], [0x80, 0x80, 0x80, 0x80, 0x80, 1], [0xFF, 0xFF, 0xFF, 0xFF, 0x1F]].all(|b| Reader.of(b).number().1.bad)

expect {
	(a, r1) = Reader.of(Reader.put_u64(Reader.put_u32([], 0x0102_0304), 0x1122_3344_5566_7788)).u32()
	(b, r2) = r1.u64()
	(_, r3) = r2.u8()
	a == 0x0102_0304 and b == 0x1122_3344_5566_7788 and !r2.bad and r3.bad
}

# A text is cut between two characters, and bad UTF-8 is refused.
expect Reader.put_text([], "aé", 2) == [1, 'a'] and Reader.put_text([], "aé", 3) == [3, 'a', 0xC3, 0xA9] and Reader.put_text([], "", 9) == [0]
expect Reader.of([2, 0xC3, 0x28]).text().1.bad and Reader.of([3, 'a']).text().1.bad and Reader.of([1, 'a']).text().0 == "a"

expect {
	(part, r) = Reader.of([1, 2, 3]).take(2)
	part == [1, 2] and r.left() == 1 and r.take(2).1.bad
}
