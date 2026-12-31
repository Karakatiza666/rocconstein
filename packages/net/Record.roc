import Reader

## The bytes of a replay: the start of a match, then what happened, in the order of the turns.
## `n` is the number of `Reader.number`, a text that of `Reader.text`.
##
## | Part | Bytes |
## | --- | --- |
## | head | "RLST", contract 1, U64 rules, U8 the seat that recorded, U8 count of the seats, for each: U8 seat, U32 pick, name (text). n length and the bytes of the start |
## | orders | 1, n turns since the last record, U8 seat, n length, the orders |
## | left | 2, n turns, U8 seat |
## | hashes | 3, n turns, U16 for each part of the world |
## | parts | 4, U8 count, the names (text). Once, before the first hashes |
## | end | 5, n turns |
Record :: [].{
	Player : { seat : U64, pick : U32, name : Str }

	Head : { rules : U64, me : U64, players : List(Record.Player), start : List(U8) }

	## Where a reader is: the byte, the turn of the last record, and the parts of a hash.
	Cursor : { at : U64, turn : U64, parts : U64 }

	Entry : [Orders({ seat : U64, orders : List(U8) }), Left(U64), Hashes(List(U16)), Parts(List(Str)), End, Bad]

	head : Record.Head -> List(U8)
	head = |h| {
		seats = h.players.fold(Reader.put_u64(['R', 'L', 'S', 'T', 1], h.rules).append(h.me.to_u8_wrap()).append(h.players.len().to_u8_wrap()), |out, p| Reader.put_text(Reader.put_u32(out.append(p.seat.to_u8_wrap()), p.pick), p.name, 255))
		Reader.put_number(seats, h.start.len()).concat(h.start)
	}

	## `since`: the turns since the last record. The next record counts from this one.
	orders : List(U8), U64, U64, List(U8) -> List(U8)
	orders = |out, since, seat, bytes| Reader.put_number(Reader.put_number(out.append(1), since).append(seat.to_u8_wrap()), bytes.len()).append_sublist(bytes, { start: 0, len: bytes.len() })

	left : List(U8), U64, U64 -> List(U8)
	left = |out, since, seat| Reader.put_number(out.append(2), since).append(seat.to_u8_wrap())

	hashes : List(U8), U64, List(U16) -> List(U8)
	hashes = |out, since, all| all.fold(Reader.put_number(out.append(3), since), |acc, h| acc.append(h.to_u8_wrap()).append((h // 256).to_u8_wrap()))

	parts : List(U8), List(Str) -> List(U8)
	parts = |out, names| names.fold(out.append(4).append(names.len().to_u8_wrap()), |acc, n| Reader.put_text(acc, n, 255))

	end : List(U8), U64 -> List(U8)
	end = |out, since| Reader.put_number(out.append(5), since)

	## The head, where the records start, and the last turn. It walks all records, so a reader of the
	## same bytes with `next` meets no `Bad`.
	open : List(U8) -> Try({ head : Record.Head, first : Record.Cursor, last : U64 }, [BadReplay])
	open = |bytes| {
		(h, at) = head_of(bytes)?
		first = { at, turn: 0, parts: 0 }
		Ok({ head: h, first, last: last_of(bytes, first)? })
	}

	next : List(U8), Record.Cursor -> (Record.Entry, Record.Cursor)
	next = |bytes, cursor| {
		(kind, r0) = Reader.{ bytes, at: cursor.at, bad: False }.u8()
		if kind == 4 {
			(count, r1) = r0.u8()
			(names, r2) = texts(r1, count.to_u64(), [])
			return if (r2.bad or count == 0 or count > 32 or cursor.parts > 0) (Bad, cursor) else (Parts(names), { ..cursor, at: r2.at, parts: names.len() })
		}
		(since, r1) = r0.number()
		turn = cursor.turn + since
		(entry, r2) = match kind {
			1 => {
				(seat, a) = r1.u8()
				(len, b) = a.number()
				(some, c) = b.take(len)
				(if (seat < 8) Orders({ seat: seat.to_u64(), orders: some }) else Bad, c)
			}
			2 => {
				(seat, a) = r1.u8()
				(if (seat < 8) Left(seat.to_u64()) else Bad, a)
			}
			3 => {
				(some, a) = r1.take(2 * cursor.parts)
				(if (cursor.parts > 0) Hashes(pairs(some)) else Bad, a)
			}
			5 => (End, r1)
			_ => (Bad, r1)
		}
		# A turn beyond 2^32 is no turn of a match, and the sum of many of them could overflow.
		if (r2.bad or entry == Bad or turn > 0xFFFF_FFFF) (Bad, cursor) else (entry, { ..cursor, at: r2.at, turn })
	}
}

head_of : List(U8) -> Try((Record.Head, U64), [BadReplay])
head_of = |bytes| {
	if !bytes.starts_with(['R', 'L', 'S', 'T', 1]) {
		return Err(BadReplay)
	}
	(rules, r1) = Reader.{ bytes, at: 5, bad: False }.u64()
	(me, r2) = r1.u8()
	(count, r3) = r2.u8()
	(players, r4) = players_of(r3, count.to_u64().min(9), [])
	(len, r5) = r4.number()
	(start, r6) = r5.take(len)
	fits = players.fold(0.U16, |seen, p| if (p.seat < 8) seen.bitwise_or((1.U16).shl_wrap(p.seat.to_u8_wrap())) else 0xFFFF)
	# A seat that comes twice, or is no seat, gives another number of bits.
	bits = List.repeat({}, 8).fold_with_index(0.U64, |n, _, i| n + fits.shr_zf_wrap(i.to_u8_wrap()).bitwise_and(1).to_u64())
	if r6.bad or players.is_empty() or fits == 0xFFFF or bits != players.len() or !players.any(|p| p.seat == me.to_u64()) {
		Err(BadReplay)
	} else {
		Ok(({ rules, me: me.to_u64(), players, start }, r6.at))
	}
}

players_of : Reader, U64, List(Record.Player) -> (List(Record.Player), Reader)
players_of = |r, count, out|
	if count == 0 or r.bad {
		(out, r)
	} else {
		(seat, r1) = r.u8()
		(pick, r2) = r1.u32()
		(name, r3) = r2.text()
		players_of(r3, count - 1, out.append({ seat: seat.to_u64(), pick, name }))
	}

texts : Reader, U64, List(Str) -> (List(Str), Reader)
texts = |r, count, out|
	if count == 0 or r.bad {
		(out, r)
	} else {
		(name, r1) = r.text()
		texts(r1, count - 1, out.append(name))
	}

pairs : List(U8) -> List(U16)
pairs = |bytes| {
	var $out = List.with_capacity(bytes.len() // 2)
	var $i = 0.U64
	while $i + 1 < bytes.len() {
		$out = $out.append((bytes.get($i) ?? 0).to_u16() + 256 * (bytes.get($i + 1) ?? 0).to_u16())
		$i = $i + 2
	}
	$out
}

last_of : List(U8), Record.Cursor -> Try(U64, [BadReplay])
last_of = |bytes, cursor|
	match Record.next(bytes, cursor) {
		(Bad, _) => Err(BadReplay)
		(End, c) => if (c.at == bytes.len()) Ok(c.turn) else Err(BadReplay)
		(_, c) => last_of(bytes, c)
	}

# ------------------------------------------------------------ tests

sample : List(U8)
sample =
	Record.head({ rules: 5, me: 1, players: [{ seat: 0, pick: 3, name: "Ana" }, { seat: 1, pick: 4, name: "Bo" }], start: [9, 9] })
		|> Record.parts(["units", "gold"])
		|> Record.hashes(1, [1, 0xABCD])
		|> Record.orders(0, 1, [7, 8, 9])
		|> Record.left(300, 0)
		|> Record.end(4)

entries : List(U8), Record.Cursor, List((U64, Record.Entry)) -> List((U64, Record.Entry))
entries = |bytes, cursor, out|
	match Record.next(bytes, cursor) {
		(End, c) => out.append((c.turn, End))
		(Bad, _) => out.append((0, Bad))
		(e, c) => entries(bytes, c, out.append((c.turn, e)))
	}

expect
	match Record.open(sample) {
		Ok({ head, first, last }) =>
			last == 305 and head == { rules: 5, me: 1, players: [{ seat: 0, pick: 3, name: "Ana" }, { seat: 1, pick: 4, name: "Bo" }], start: [9, 9] }
				and entries(sample, first, []) == [(0, Parts(["units", "gold"])), (1, Hashes([1, 0xABCD])), (1, Orders({ seat: 1, orders: [7, 8, 9] })), (301, Left(0)), (305, End)]
		Err(_) => False
	}

# Every cut of a replay is refused, and so are more bytes after its end.
expect List.repeat({}, sample.len()).map_with_index(|_, i| sample.take_first(i)).all(|b| Record.open(b).is_err())
expect Record.open(sample.append(0)).is_err()

# A seat twice, a recorder that does not play, a seat 9, hashes with no parts.
expect {
	p = |seat| { seat, pick: 0, name: "" }
	h = |me, players| Record.end(Record.head({ rules: 0, me, players, start: [] }), 0)
	Record.open(h(0, [p(0)])).is_ok() and [h(0, [p(0), p(0)]), h(0, [0, 1, 2, 3, 4, 5, 6, 9].map(p)), h(1, [p(0)]), h(9, [p(9)]), h(0, []), Record.end(Record.hashes(Record.head({ rules: 0, me: 0, players: [p(0)], start: [] }), 1, []), 0)].all(|b| Record.open(b).is_err())
}
