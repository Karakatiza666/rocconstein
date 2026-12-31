import Reader
import Relay

## A relay without a network, for the tests of a game: one room, whose seats hear each other late. It
## has the rules of the real one (`relay/`) for the seats, the numbers and a line that comes back.
##
##     r1 = relay.connect(0, line.hello()).send(0, bytes).step(now_ns)
##     (r2, heard) = r1.receive(0)
##
## `delay_ms`: the time of each way, so a message is at the other seats after two of them.
## `jitter_ms`: up to so much more, by chance. `lose`: for so many of 1,000 messages the time of a
## loss (`loss_ms`), and the messages behind wait too, as TCP does. `mixed`: messages overtake each
## other.
FakeRelay :: { conf : FakeRelay.Conf, seed : U64, now : U64, name : Str, seats : U64, is_shut : Bool, is_hosted : Bool, dropped : U64, log : List({ seat : U8, payload : List(U8) }), lines : List(FakeRelay.Line) }.{
	Conf : { delay_ms : U64, jitter_ms : U64, lose : U64, loss_ms : U64, mixed : Bool, seed : U64 }

	Line : { since : U64, is : [Free, On, Off(U64), Gone], up : List({ at : U64, bytes : List(U8) }), down : List({ at : U64, bytes : List(U8) }), has_said_hello : Bool }

	new : FakeRelay.Conf -> FakeRelay
	new = |conf| { conf, seed: conf.seed * 2 + 1, now: 0, name: "", seats: 0, is_shut: False, is_hosted: False, dropped: 0, log: [], lines: List.repeat(no_line, Relay.max_seats) }

	## A relay whose room has an owner (`Room.with_owner`). Of 1,000 words to one seat, so many are lost, as
	## when a newer one replaces them.
	with_owner : FakeRelay.Conf, U64 -> FakeRelay
	with_owner = |conf, dropped| { ..FakeRelay.new(conf), is_hosted: True, dropped, lines: List.repeat(no_line, Relay.max_hosted) }

	## A new line, from the first message of a seat. `i` is the seat that it gets: connect the lines in
	## the order of the seats.
	connect : FakeRelay, U64, List(U8) -> FakeRelay
	connect = |r, i, hello| with_line(r, i, |l| { ..l, up: [], down: [], has_said_hello: False }).send(i, hello)

	## The line of a seat ends. After 30 s without a new one, the seat has left.
	cut : FakeRelay, U64 -> FakeRelay
	cut = |r, i| {
		at = r.now
		say(with_line(r, i, |l| { ..l, is: Off(at), up: [], down: [] }), Relay.relay_seat, [1, i.to_u8_wrap()])
	}

	send : FakeRelay, U64, List(U8) -> FakeRelay
	send = |r, i, bytes| {
		(at, r1) = when_there(r, (r.lines.get(i) ?? no_line).up)
		with_line(r1, i, |l| { ..l, up: l.up.append({ at, bytes }) })
	}

	## Take what the seats sent up to this time.
	step : FakeRelay, U64 -> FakeRelay
	step = |r, now| List.repeat({}, r.lines.len()).fold_with_index({ ..r, now }, |acc, _, i| waited(taken(acc, i), i))

	## What a seat hears up to the time of the last `step`.
	receive : FakeRelay, U64 -> (FakeRelay, List(List(U8)))
	receive = |r, i| {
		down = (r.lines.get(i) ?? no_line).down
		(with_line(r, i, |l| { ..l, down: l.down.keep_if(|m| m.at > r.now) }), down.keep_if(|m| m.at <= r.now).sort_by(|m| m.at).map(|m| m.bytes))
	}

	## The messages of the room so far.
	count : FakeRelay -> U64
	count = |r| r.log.len()
}

no_line : FakeRelay.Line
no_line = { since: 0, is: Free, up: [], down: [], has_said_hello: False }

grace_ns : U64
grace_ns = 30_000_000_000

with_line : FakeRelay, U64, (FakeRelay.Line -> FakeRelay.Line) -> FakeRelay
with_line = |r, i, f| { ..r, lines: r.lines.update(i, f) ?? [] }

next_seed : U64 -> U64
next_seed = |n| {
	a = n.bitwise_xor(n.shl_wrap(13))
	b = a.bitwise_xor(a.shr_zf_wrap(7))
	b.bitwise_xor(b.shl_wrap(17))
}

# When a message arrives that goes onto a way now.
when_there : FakeRelay, List({ at : U64, bytes : List(U8) }) -> (U64, FakeRelay)
when_there = |r, way| {
	s1 = next_seed(r.seed)
	s2 = next_seed(s1)
	jitter = if (r.conf.jitter_ms == 0) 0 else (s1 // 8) % (r.conf.jitter_ms * 1000)
	loss = if ((s2 // 8) % 1000 < r.conf.lose) r.conf.loss_ms else 0
	at = r.now + (r.conf.delay_ms + loss) * 1000000 + jitter * 1000
	last = (way.last() ?? { at: 0, bytes: [] }).at
	(if (r.conf.mixed) at else at.max(last), { ..r, seed: s2 })
}

deliver : FakeRelay, U64, List(U8) -> FakeRelay
deliver = |r, i, bytes| {
	(at, r1) = when_there(r, (r.lines.get(i) ?? no_line).down)
	with_line(r1, i, |l| { ..l, down: l.down.append({ at, bytes }) })
}

# A message of the room: it gets a number and goes to all seats with a line.
say : FakeRelay, U8, List(U8) -> FakeRelay
say = |r, seat, payload| {
	bytes = Relay.message(r.log.len().to_u32_wrap(), seat, payload)
	noted = { ..r, log: r.log.append({ seat, payload }) }
	List.repeat({}, r.lines.len()).fold_with_index(noted, |acc, _, i| if ((acc.lines.get(i) ?? no_line).is == On) deliver(acc, i, bytes) else acc)
}

taken : FakeRelay, U64 -> FakeRelay
taken = |r, i| {
	line = r.lines.get(i) ?? no_line
	match line.up.first() {
		Ok({ at, bytes }) if at <= r.now => {
			r1 = with_line(r, i, |l| { ..l, up: l.up.drop_first(1) })
			taken(if (line.has_said_hello) heard(r1, i, bytes) else greeted(r1, i, bytes), i)
		}
		_ => r
	}
}

waited : FakeRelay, U64 -> FakeRelay
waited = |r, i|
	match (r.lines.get(i) ?? no_line).is {
		Off(at) if r.now >= at + grace_ns => left(r, i)
		_ => r
	}

left : FakeRelay, U64 -> FakeRelay
left = |r, i| {
	after = say(with_line(r, i, |l| { ..l, is: if (r.is_shut) Gone else Free }), Relay.relay_seat, [3, i.to_u8_wrap()])
	if (r.is_hosted and i == 0) { ..after, name: "", lines: after.lines.map(|l| { ..l, is: Free }) } else after
}

heard : FakeRelay, U64, List(U8) -> FakeRelay
heard = |r, i, bytes|
	match bytes.get(0) {
		Ok(0) => say(r, i.to_u8_wrap(), bytes.drop_first(1))
		Ok(1) => if (r.is_shut or r.lines.find_first_index(is_taken) != Ok(i)) r else say({ ..r, is_shut: True }, Relay.relay_seat, [4, 0])
		Ok(2) => left(r, i)
		Ok(4) if r.is_hosted => {
			(next, rest) = Reader.of(bytes.drop_first(1)).u32()
			words(r, i, next.to_u64(), rest)
		}
		_ => r
	}

words : FakeRelay, U64, U64, Reader -> FakeRelay
words = |r, from, next, reader|
	if reader.bad or reader.left() == 0 {
		r
	} else {
		(to, r1) = reader.u8()
		(len, r2) = r1.number()
		(payload, r3) = r2.take(len)
		line = r.lines.get(to.to_u64()) ?? no_line
		seed = next_seed(r.seed)
		is_lost = (seed // 8) % 1000 < r.dropped
		goes = !r3.bad and !is_lost and line.is == On and next > line.since and (from == 0) != (to == 0)
		after = { ..r, seed }
		words(if (goes) deliver(after, to.to_u64(), Relay.word(from.to_u8_wrap(), payload)) else after, from, next, r3)
	}

is_taken : FakeRelay.Line -> Bool
is_taken = |l|
	match l.is {
		On => True
		Off(_) => True
		_ => False
	}

greeted : FakeRelay, U64, List(U8) -> FakeRelay
greeted = |r, i, bytes| {
	how = bytes.get(3) ?? 0
	(next, r1) = Reader.{ bytes, at: 5, bad: False }.u32()
	(key, r2) = r1.take(16)
	(name, _) = r2.text()
	on = |room| with_line(room, i, |l| { ..l, is: On, has_said_hello: True })
	line = r.lines.get(i) ?? no_line
	own_key = List.repeat(i.to_u8_wrap() + 1, 16)
	no = |why| deliver(with_line(r, i, |l| { ..l, has_said_hello: True }), i, [3, why])
	if how == 1 and r.name == "" {
		seated({ ..r, name, seats: (bytes.get(4) ?? 0).to_u64() } |> on, i, own_key)
	} else if how == 1 {
		no(2)
	} else if (bytes.get(2) ?? 0) != (if (r.is_hosted) Relay.hosted_contract else Relay.contract) {
		no(8)
	} else if name != r.name {
		no(3)
	} else if how == 2 and r.is_shut {
		no(5)
	} else if how == 2 and i < r.seats and line.is == Free {
		seated(on(r), i, own_key)
	} else if how == 3 and key == own_key and is_taken(line) {
		# What the seat missed comes first, then the news that it is back.
		back = welcome(on(r), i, own_key)
		missed = r.log.drop_first(next.to_u64()).fold_with_index(back, |acc, m, k| deliver(acc, i, Relay.message(next + k.to_u32_wrap(), m.seat, m.payload)))
		say(missed, Relay.relay_seat, [2, i.to_u8_wrap()])
	} else {
		no(if (how == 3) 6 else 4)
	}
}

seated : FakeRelay, U64, List(U8) -> FakeRelay
seated = |r, i, key| {
	since = r.log.len()
	say(with_line(welcome(r, i, key), i, |l| { ..l, since }), Relay.relay_seat, [0, i.to_u8_wrap()])
}

welcome : FakeRelay, U64, List(U8) -> FakeRelay
welcome = |r, i, key| {
	taken_bits = r.lines.map_with_index(|l, k| if (is_taken(l)) (1.U16).shl_wrap(k.to_u8_wrap()) else 0).fold(0.U16, |a, b| a.bitwise_or(b))
	(seat, seats, next) = (i.to_u8_wrap(), r.seats.to_u8_wrap(), r.log.len().to_u32_wrap())
	deliver(r, i, if (r.is_hosted) Relay.welcome_hosted({ seat, seats, taken: taken_bits, key, next }) else Relay.welcome({ seat, seats, taken: taken_bits.to_u8_wrap(), shut: r.is_shut, key, next }))
}

# ------------------------------------------------------------ tests

quick : FakeRelay.Conf
quick = { delay_ms: 10, jitter_ms: 0, lose: 0, loss_ms: 0, mixed: False, seed: 1 }

ms : U64 -> U64
ms = |n| n * 1000000

# Both seats hear a word of seat 1 after two ways, with one number.
expect {
	r = FakeRelay.new(quick).connect(0, Relay.hello({ how: Make(2), room: "a" })).step(ms(10)).connect(1, Relay.hello({ how: Join, room: "a" })).step(ms(20)).send(1, Relay.say([9])).step(ms(30)).step(ms(40))
	(_, zero) = r.receive(0)
	(_, one) = r.receive(1)
	word = Message({ number: 2, from: Seat(1), payload: [9] })
	zero.map(Relay.heard).drop_first(1) == [Message({ number: 0, from: Relay(Joined(0)), payload: [] }), Message({ number: 1, from: Relay(Joined(1)), payload: [] }), word]
		and one.map(Relay.heard).drop_first(1) == [Message({ number: 1, from: Relay(Joined(1)), payload: [] }), word]
}

# A seat that comes back gets what it missed, once.
expect {
	r0 = FakeRelay.new(quick).connect(0, Relay.hello({ how: Make(2), room: "a" })).step(ms(10)).step(ms(20))
	(r1, _) = r0.cut(0).receive(0)
	r2 = r1.connect(0, Relay.hello({ how: Back({ key: List.repeat(1, 16), next: 0 }), room: "a" })).step(ms(30)).step(ms(40))
	(_, heard_all) = r2.receive(0)
	heard_all.drop_first(1).map(Relay.heard) == [Joined(0), Lost(0), Back(0)].map_with_index(|e, i| Message({ number: i.to_u32_wrap(), from: Relay(e), payload: [] }))
}

# A word reaches one seat, and not the next player in that seat.
expect {
	enter = |r, i, how| r.connect(i, Relay.hello_of(2, { how, room: "a" }))
	r0 = enter(enter(enter(FakeRelay.with_owner(quick, 0), 0, Make(3)).step(ms(10)), 1, Join).step(ms(20)), 2, Join).step(ms(30)).step(ms(40))
	word = |r, next| Relay.words(next, [{ seat: 1, payload: [9] }]).fold(r, |acc, b| acc.send(0, b)).step(r.now + ms(10)).step(r.now + ms(20))
	words_at = |r, i| {
		(_, got) = r.receive(i)
		got.map(Relay.heard).keep_if(|h| h == Word({ from: 0, payload: [9] })).len()
	}
	first = word(r0, 3)
	next_player = enter(r0.send(1, Relay.leave).step(ms(50)), 1, Join).step(ms(60))
	words_at(first, 1) == 1 and words_at(first, 2) == 0 and words_at(word(next_player, 3), 1) == 0 and words_at(word(next_player, 5), 1) == 1
}

# With `mixed` a message overtakes another one, and never without it.
expect {
	order = |mixed| {
		r = List.repeat({}, 40).fold_with_index(FakeRelay.new({ ..quick, jitter_ms: 30, mixed }).connect(0, Relay.hello({ how: Make(1), room: "a" })).step(ms(100)), |acc, _, i| acc.send(0, Relay.say([i.to_u8_wrap()])).step(ms(100 + i)))
		(_, all) = r.step(ms(400)).step(ms(800)).receive(0)
		all.drop_first(2).map(|b| b.last() ?? 0)
	}
	in_order = List.repeat({}, 40).map_with_index(|_, i| i.to_u8_wrap())
	order(False) == in_order and order(True) != in_order and order(True).sort() == in_order
}
