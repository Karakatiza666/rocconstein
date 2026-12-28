## A set of source codes (below 320) as five words, so that it costs no allocation.
Codes :: { a : U64, b : U64, c : U64, d : U64, e : U64 }.{
	none : Codes
	none = { a: 0, b: 0, c: 0, d: 0, e: 0 }

	holds : Codes, U64 -> Bool
	holds = |s, code| {
		word = match code // 64 {
			0 => s.a
			1 => s.b
			2 => s.c
			3 => s.d
			4 => s.e
			_ => 0
		}
		word.shr_zf_wrap((code % 64).to_u8_wrap()).bitwise_and(1) == 1
	}

	add : Codes, U64 -> Codes
	add = |s, code| {
		bit = 1.U64.shl_wrap((code % 64).to_u8_wrap())
		match code // 64 {
			0 => { ..s, a: s.a.bitwise_or(bit) }
			1 => { ..s, b: s.b.bitwise_or(bit) }
			2 => { ..s, c: s.c.bitwise_or(bit) }
			3 => { ..s, d: s.d.bitwise_or(bit) }
			4 => { ..s, e: s.e.bitwise_or(bit) }
			_ => s
		}
	}

	union : Codes, Codes -> Codes
	union = |x, y| { a: x.a.bitwise_or(y.a), b: x.b.bitwise_or(y.b), c: x.c.bitwise_or(y.c), d: x.d.bitwise_or(y.d), e: x.e.bitwise_or(y.e) }
}

expect [0, 63, 64, 255, 319].fold(Codes.none, |s, c| s.add(c)).holds(319)

expect {
	s = Codes.none.add(64).union(Codes.none.add(200))
	s.holds(64) and s.holds(200) and !s.holds(0) and !s.holds(65) and !Codes.none.add(320).holds(320)
}
