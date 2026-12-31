import Store

## A hash of the state of a game: 64 bits that two machines compare to see whether their worlds
## are the same. Add the values that the rules read, in one order:
##
##     Hash.start.u32(w.gold).u64(w.next).store(w.units, |h, u| h.f32(u.x).f32(u.z).u32(u.hp))
##
## A number goes in by its bits, so 0 and -0 differ, and every NaN is the same. A change of one
## value always changes the hash. Two different worlds have the same hash by chance once in 2^64.
## It gives the same number on every target. It is no protection against a player who wants two
## worlds with one hash.
Hash :: { bits : U64 }.{
	is_eq : _

	start : Hash
	start = { bits: 0xCBF2_9CE4_8422_2325 }

	## Each step can be undone, so two hashes that differ still differ after the same values.
	u64 : Hash, U64 -> Hash
	u64 = |{ bits }, n| {
		mixed = bits.bitwise_xor(n).times_wrap(0x9E37_79B9_7F4A_7C15)
		{ bits: mixed.bitwise_xor(mixed.shr_zf_wrap(32)) }
	}

	u32 : Hash, U32 -> Hash
	u32 = |h, n| h.u64(n.to_u64())

	i32 : Hash, I32 -> Hash
	i32 = |h, n| h.u64(n.to_u32_wrap().to_u64())

	u8 : Hash, U8 -> Hash
	u8 = |h, n| h.u64(n.to_u64())

	f32 : Hash, F32 -> Hash
	f32 = |h, x| h.u64(x.to_bits().to_u64())

	bool : Hash, Bool -> Hash
	bool = |h, b| h.u64(if (b) 1 else 0)

	id : Hash, Store.Id -> Hash
	id = |h, i| h.u64(i.key())

	## The bytes, and how many there are.
	bytes : Hash, List(U8) -> Hash
	bytes = |h, list| list.fold(h.u64(list.len()), |acc, b| acc.u8(b))

	## The bytes of the text, and how many there are.
	str : Hash, Str -> Hash
	str = |h, text| h.bytes(text.to_utf8())

	## The ids of a store with what `f` adds for each entity, in the order of the store, and their
	## number.
	store : Hash, Store(e), (Hash, e -> Hash) -> Hash
	store = |h, entities, f| entities.fold(h.u64(entities.len()), |acc, who, e| f(acc.id(who), e))

	## The number to compare, to store or to send.
	done : Hash -> U64
	done = |h| h.bits

	## The number in 32 bits, where a chance of one in 2^32 is enough.
	short : Hash -> U32
	short = |h| h.bits.bitwise_xor(h.bits.shr_zf_wrap(32)).to_u32_wrap()
}

# ------------------------------------------------------------ tests

# Computed apart from this code, with Python.
expect Hash.start.u64(1).done() == 0x5A8419103EBE48E4
expect Hash.start.u32(7).f32(1.5).i32(-2).bool(True).u8(9).done() == 0x7284DB3EA239B697
expect Hash.start.str("ab").done() == 0xD934A084F35A4DB3
expect Hash.start.u64(1).short() == 0x643A51F4

# Every single bit of a value reaches the hash and its short form, also when more values follow.
expect {
	of = |n| Hash.start.u64(n).u32(5)
	flips = List.repeat({}, 64).map_with_index(|_, i| (0x1234_5678_9ABC_DEF0.U64).bitwise_xor((1.U64).shl_wrap(i.to_u8_wrap())))
	flips.all(|n| of(n) != of(0x1234_5678_9ABC_DEF0) and of(n).short() != of(0x1234_5678_9ABC_DEF0).short())
}

expect Hash.start.f32(0) != Hash.start.f32(-0.0)
expect Hash.start.f32(0.F32 / 0) == Hash.start.f32(-(0.F32 / 0))

# The order counts, and the lengths keep two lists apart.
expect Hash.start.u8(1).u8(2) != Hash.start.u8(2).u8(1)
expect Hash.start.bytes([1]).bytes([]) != Hash.start.bytes([]).bytes([1])

Dot := { x : F32, on : Bool }.{
	pose : Dot -> Store.Pose
	pose = |d| { x: d.x, y: 0, angle: 0 }

	alive : Dot -> Bool
	alive = |d| d.on
}

dots : List(F32) -> Store(Dot)
dots = |xs| xs.fold(Store.with_capacity(4), |s, x| s.spawn({ x, on: True }).0)

of_dots : Store(Dot) -> Hash
of_dots = |s| Hash.start.store(s, |h, d| h.f32(d.x))

# A store counts by its entities, their ids and their number.
expect of_dots(dots([1, 2])) == of_dots(dots([1, 2])) and of_dots(dots([1, 2])) != of_dots(dots([2, 1]))
expect of_dots(dots([])) != Hash.start
expect {
	# The same entity in a slot that was used before has another id.
	again = dots([1]).drop_if(|_| True).spawn({ x: 1, on: True }).0
	again.len() == 1 and of_dots(again) != of_dots(dots([1]))
}
