import Reader

## The bytes between a game and the relay, contracts 1 and 2. Numbers are little-endian. `n` is an unsigned
## LEB128 number of at most 32 bits, `text` a byte count and UTF-8.
##
## The relay (`relay/` of the repository) gives each message of a room a number and sends it to all
## seats of the room, also to the sender. So all seats read the same messages in the same order, and
## each decides from them alone who is in the match. The relay does not know the game: it copies what
## a seat says.
##
## | From a seat | Bytes |
## | --- | --- |
## | hello, the first message | "RL", contract, 1 make a room, 2 join it, 3 come back, seats (1 to 8, for a new room), U32 the next number to get (3 only), key (16, zero but for 3), room (text) |
## | say | 0, the payload |
## | shut | 1: no new seat from now on. Only from the lowest seat of the room |
## | leave | 2 |
## | still here | 3 |
## | words, contract 2 only | 4, U32 the next number to get, then for each word: seat, n length, payload |
##
## | From the relay | Bytes |
## | --- | --- |
## | welcome | 0, seat, seats of the room, bits of the seats that are taken, 1 when the room is shut, key (16), U32 the next number |
## | message | 1, U32 number, seat (255: the relay), the payload |
## | still here | 2 |
## | no | 3, the reason (`Relay.Why`). The relay then closes the line |
## | word, contract 2 only | 4, seat, the payload |
## | welcome of contract 2 | 5, seat, seats of the room, U16 bits of the seats that are taken, key (16), U32 the next number |
##
## Contract 2 is for a room with an owner, its first seat: up to 16 seats, players join while the match
## runs, and the room ends when the owner leaves. The owner and each other seat send each other words. A
## word has no number, no other seat gets it, and a new one replaces one that still waits in the relay.
## The relay drops a word for a seat whose player joined after the message that the sender waits for.
## A program of contract 1 gets `OtherContract` for a room of contract 2, and the other way round.
##
## What the relay says in a message, 2 bytes: 0 joined, 1 line lost, 2 line back, 3 left, 4 shut, and
## the seat.
##
## | From a seat to the seats, the first byte | Bytes |
## | --- | --- |
## | 1 card | U64 rules, 1 when ready, U32 pick, name (text) |
## | 2 start | the bytes of the game |
## | 3 to 15 | other parts of `net` (`Split`) |
## | 16 and more | the package of the type, such as `lockstep` |
Relay :: [].{
	contract : U8
	contract = 1

	max_seats : U64
	max_seats = 8

	## The contract of a room with an owner, and its most seats.
	hosted_contract : U8
	hosted_contract = 2

	max_hosted : U64
	max_hosted = 16

	## The longest payload that a seat can say.
	max_payload : U64
	max_payload = 16000

	max_room : U64
	max_room = 32

	max_name : U64
	max_name = 32

	## Why the relay refuses or ends a line.
	Why : [BadHello, NameTaken, NoRoom, Full, Shut, TooOld, Busy, OtherContract, TooLong]

	Hello : { how : [Make(U8), Join, Back({ key : List(U8), next : U32 })], room : Str }

	Heard : [
		Welcome({ seat : U8, seats : U8, taken : U16, shut : Bool, key : List(U8), next : U32 }),
		Word({ from : U64, payload : List(U8) }),
		Message({ number : U32, from : [Seat(U64), Relay(Relay.Event)], payload : List(U8) }),
		Still,
		No(Relay.Why),
		Bad,
	]

	Event : [Joined(U64), Lost(U64), Back(U64), Left(U64), Shut, Unknown]

	Said : [Card(Relay.Card), Start(List(U8)), Other]

	Card : { rules : U64, ready : Bool, pick : U32, name : Str }

	# ------------------------------------------------ a seat to the relay

	hello : Relay.Hello -> List(U8)
	hello = |h| Relay.hello_of(Relay.contract, h)

	hello_of : U8, Relay.Hello -> List(U8)
	hello_of = |version, { how, room }| {
		no_key = List.repeat(0.U8, 16)
		(kind, seats, next, key) = match how {
			Make(n) => (1, n, 0, no_key)
			Join => (2, 0, 0, no_key)
			Back(b) => (3, 0, b.next, b.key)
		}
		Reader.put_text(['R', 'L', version, kind, seats] |> Reader.put_u32(next) |> List.concat(key), room, Relay.max_room)
	}

	say : List(U8) -> List(U8)
	say = |payload| [0].concat(payload)

	shut : List(U8)
	shut = [1]

	leave : List(U8)
	leave = [2]

	still : List(U8)
	still = [3]

	## Words to single seats, in one message or more, because one has at most `max_payload` bytes. `next`:
	## the number of the next message that this seat waits for.
	words : U32, List({ seat : U64, payload : List(U8) }) -> List(List(U8))
	words = |next, all| {
		head = Reader.put_u32([4], next)
		packed = all.fold(
			{ full: [], open: head },
			|acc, w| {
				size = w.payload.len() + 4
				{ full, open } = if (acc.open.len() + size > Relay.max_payload and acc.open.len() > head.len()) { full: acc.full.append(acc.open), open: head } else acc
				{ full, open: Reader.put_number(open.append(w.seat.to_u8_wrap()), w.payload.len()).concat(w.payload) }
			},
		)
		if (packed.open.len() > head.len()) packed.full.append(packed.open) else packed.full
	}

	# ------------------------------------------------ the relay to a seat

	heard : List(U8) -> Relay.Heard
	heard = |bytes| {
		(kind, r0) = Reader.of(bytes).u8()
		match kind {
			0 => {
				(seat, r1) = r0.u8()
				(seats, r2) = r1.u8()
				(taken, r3) = r2.u8()
				(is_shut, r4) = r3.u8()
				(key, r5) = r4.take(16)
				(next, r6) = r5.u32()
				if (r6.bad or seat >= seats or seats > 8) Bad else Welcome({ seat, seats, taken: taken.to_u16(), shut: is_shut == 1, key, next })
			}
			4 => {
				(from, r1) = r0.u8()
				payload = r1.bytes.drop_first(r1.at)
				if (r1.bad or from >= 16 or payload.len() > Relay.max_payload) Bad else Word({ from: from.to_u64(), payload })
			}
			5 => {
				(seat, r1) = r0.u8()
				(seats, r2) = r1.u8()
				(low, r3) = r2.u8()
				(high, r4) = r3.u8()
				(key, r5) = r4.take(16)
				(next, r6) = r5.u32()
				if (r6.bad or seat >= seats or seats > 16) Bad else Welcome({ seat, seats, taken: high.to_u16() * 256 + low.to_u16(), shut: False, key, next })
			}
			1 => {
				(number, r1) = r0.u32()
				(seat, r2) = r1.u8()
				payload = r2.bytes.drop_first(r2.at)
				if r2.bad or payload.len() > Relay.max_payload {
					Bad
				} else if seat == relay_seat {
					Message({ number, from: Relay(event(payload)), payload: [] })
				} else if seat < 16 {
					Message({ number, from: Seat(seat.to_u64()), payload })
				} else {
					Bad
				}
			}
			2 => if (r0.bad) Bad else Still
			3 => {
				(why, _) = r0.u8()
				No(why_of(why))
			}
			_ => Bad
		}
	}

	# ------------------------------------------------ a seat to the seats

	## What a seat said. `Other`: a message of another part, or bytes that are no message.
	said : List(U8) -> Relay.Said
	said = |payload| {
		(kind, r0) = Reader.of(payload).u8()
		match kind {
			1 => {
				(rules, r1) = r0.u64()
				(ready, r2) = r1.u8()
				(pick, r3) = r2.u32()
				(name, r4) = r3.text()
				if (r4.bad) Other else Card({ rules, ready: ready == 1, pick, name: clean(name) })
			}
			2 => Start(payload.drop_first(1))
			_ => Other
		}
	}

	card : Relay.Card -> List(U8)
	card = |c| Reader.put_text(Reader.put_u32(Reader.put_u64([1], c.rules).append(if (c.ready) 1 else 0), c.pick), c.name, Relay.max_name)

	start : List(U8) -> List(U8)
	start = |bytes| [2].concat(bytes)

	## For `FakeRelay`: the bytes that the relay sends.
	welcome : { seat : U8, seats : U8, taken : U8, shut : Bool, key : List(U8), next : U32 } -> List(U8)
	welcome = |w| Reader.put_u32([0, w.seat, w.seats, w.taken, if (w.shut) 1 else 0].concat(w.key), w.next)

	welcome_hosted : { seat : U8, seats : U8, taken : U16, key : List(U8), next : U32 } -> List(U8)
	welcome_hosted = |w| Reader.put_u32([5, w.seat, w.seats, w.taken.to_u8_wrap(), (w.taken // 256).to_u8_wrap()].concat(w.key), w.next)

	word : U8, List(U8) -> List(U8)
	word = |from, payload| [4, from].concat(payload)

	message : U32, U8, List(U8) -> List(U8)
	message = |number, seat, payload| Reader.put_u32([1], number).append(seat).concat(payload)

	## The seat number of the relay.
	relay_seat : U8
	relay_seat = 255
}

event : List(U8) -> Relay.Event
event = |payload| {
	seat = (payload.get(1) ?? 255).to_u64()
	match payload.get(0) {
		Ok(4) => Shut
		Ok(kind) if seat < 16 =>
			match kind {
				0 => Joined(seat)
				1 => Lost(seat)
				2 => Back(seat)
				3 => Left(seat)
				_ => Unknown
			}
		_ => Unknown
	}
}

why_of : U8 -> Relay.Why
why_of = |n|
	match n {
		2 => NameTaken
		3 => NoRoom
		4 => Full
		5 => Shut
		6 => TooOld
		7 => Busy
		8 => OtherContract
		9 => TooLong
		_ => BadHello
	}

# A name from another machine goes into the page. Control characters, and the marks that turn the
# direction of the text around it, become spaces.
clean : Str -> Str
clean = |name| {
	bytes = name.to_utf8()
	var $out = List.with_capacity(bytes.len())
	var $i = 0.U64
	while $i < bytes.len() {
		i = $i
		at = |k| bytes.get(i + k) ?? 0
		# U+0080 to U+009F are C2 80 to C2 9F. U+200B to U+200F, U+2028 to U+202E and U+2066 to
		# U+2069 are E2 80 and E2 81 with a third byte.
		if at(0) < 0x20 or at(0) == 0x7F {
			$out = $out.append(' ')
			$i = $i + 1
		} else if at(0) == 0xC2 and at(1) < 0xA0 {
			$out = $out.append(' ')
			$i = $i + 2
		} else if at(0) == 0xE2 and ((at(1) == 0x80 and ((at(2) >= 0x8B and at(2) <= 0x8F) or (at(2) >= 0xA8 and at(2) <= 0xAE))) or (at(1) == 0x81 and at(2) >= 0xA0 and at(2) <= 0xAF)) {
			$out = $out.append(' ')
			$i = $i + 3
		} else {
			$out = $out.append(at(0))
			$i = $i + 1
		}
	}
	Str.from_utf8_lossy($out).trim()
}

# ------------------------------------------------------------ tests

key16 : List(U8)
key16 = List.repeat(7, 16)

# The bytes that `relay/relay.zig` reads and writes. Its tests have the same.
expect Relay.hello({ how: Make(4), room: "tea" }) == [0x52, 0x4C, 1, 1, 4, 0, 0, 0, 0].concat(List.repeat(0, 16)).concat([3, 't', 'e', 'a'])
expect Relay.hello({ how: Back({ key: key16, next: 258 }), room: "tea" }) == [0x52, 0x4C, 1, 3, 0, 2, 1, 0, 0].concat(key16).concat([3, 't', 'e', 'a'])
expect Relay.heard([0, 1, 4, 3, 1].concat(key16).concat([5, 0, 0, 0])) == Welcome({ seat: 1, seats: 4, taken: 3, shut: True, key: key16, next: 5 })
expect Relay.heard([1, 9, 0, 0, 0, 2, 40, 41]) == Message({ number: 9, from: Seat(2), payload: [40, 41] })
expect Relay.heard([1, 9, 0, 0, 0, 255, 3, 2]) == Message({ number: 9, from: Relay(Left(2)), payload: [] })
expect Relay.heard([3, 3]) == No(NoRoom) and Relay.heard([2]) == Still

expect {
	Relay.heard(Relay.welcome({ seat: 1, seats: 4, taken: 3, shut: False, key: key16, next: 70000 })) == Welcome({ seat: 1, seats: 4, taken: 3, shut: False, key: key16, next: 70000 })
		and Relay.heard(Relay.welcome_hosted({ seat: 9, seats: 16, taken: 0x8203, key: key16, next: 70000 })) == Welcome({ seat: 9, seats: 16, taken: 0x8203, shut: False, key: key16, next: 70000 })
		and Relay.heard(Relay.word(3, [7, 8])) == Word({ from: 3, payload: [7, 8] }) and Relay.heard(Relay.message(8, 3, [1])) == Message({ number: 8, from: Seat(3), payload: [1] })
}

# The bytes that `relay/rooms.zig` reads. Words that do not fit into one message go into two.
expect Relay.words(3, [{ seat: 1, payload: ['o', 'n', 'e'] }, { seat: 2, payload: [] }]) == [[4, 3, 0, 0, 0, 1, 3, 'o', 'n', 'e', 2, 0]] and Relay.words(3, []) == []

expect {
	long = |seat| { seat, payload: List.repeat(0, 9000) }
	sent = Relay.words(3, [long(1), long(2), { seat: 3, payload: [5] }])
	sent.map(|b| b.len()) == [5 + 9003, 5 + 9003 + 3] and sent.all(|b| b.starts_with([4, 3, 0, 0, 0]))
}

# Cut messages, a seat that no room has, and a payload that is too long.
expect [[], [0], [0, 1, 4, 3, 1], [0, 4, 4, 3, 1].concat(key16).concat([5, 0, 0, 0]), [1, 9, 0, 0], [1, 9, 0, 0, 0, 16, 1], [4], [4, 16, 1], [5, 1, 4, 3, 0], [5, 1, 17, 3, 0].concat(key16).concat([5, 0, 0, 0]), [7]].all(|b| Relay.heard(b) == Bad)
expect Relay.heard([1, 9, 0, 0, 0, 2].concat(List.repeat(0, 16001))) == Bad

expect {
	c = { rules: 0x1122_3344_5566_7788, ready: True, pick: 77, name: "Ana é" }
	Relay.said(Relay.card(c)) == Card(c) and Relay.said(Relay.start([4, 5])) == Start([4, 5]) and Relay.said([16, 1]) == Other and Relay.said([]) == Other
}

# Every cut of a card is no card, and never a crash.
expect {
	full = Relay.card({ rules: 1, ready: True, pick: 2, name: "Ana" })
	List.repeat({}, full.len()).map_with_index(|_, i| full.take_first(i)).all(|b| Relay.said(b) == Other)
}

# A name keeps its letters and loses what changes the page around it.
expect ["a\u(202E)b", "a\u(200B)b", "a\u(2066)b", "a\u(0007)b", "a\u(0085)b", "a\u(007F)b"].all(|n| clean(n) == "a b")
expect clean(" Zoë – 柳 ") == "Zoë – 柳"
