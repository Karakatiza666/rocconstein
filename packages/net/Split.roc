import Prints
import Reader

## The search for the first entity that differs between machines, after a hash of their worlds did.
## All seats tell the hashes of their parts, then of the blocks of the first part that differs, then
## of the rows of the first such block. All go the same way, because all read the same messages.
Split :: [Same, Searching(Split.Search), Found(Split.Report)].{

	## Two worlds that differ. `tick`: the step after which they do. `part`: the first part of `Prints`
	## that differs, "" when it is not known. `ids`: up to 8 entities (`Store.Id.key`), 0 for a
	## `value`. `seats`: the hash of the part on each machine.
	Report : { tick : U64, part : Str, ids : List(U64), seats : List({ seat : U64, hash : U32 }) }

	Search : {
		number : U64,
		tick : U64,
		since : U64,
		step : [Parts, Blocks, Rows],
		part : U64,
		size : U64,
		block : U64,
		hashes : List({ seat : U64, hash : U32 }),
		got : List({ seat : U64, body : List(U8) }),
		is_said : Bool,
	}

	none : Split
	none = Same

	is_none : Split -> Bool
	is_none = |s|
		match s {
			Same => True
			_ => False
		}

	## Start the search. `number`: the hash that differed, the same for all seats. `tick`: its step.
	start : { number : U64, tick : U64, now : U64 } -> Split
	start = |at| Searching({ number: at.number, tick: at.tick, since: at.now, step: Parts, part: 0, size: min_block, block: 0, hashes: [], got: [], is_said: False })

	## A report of one machine alone, such as a replay that differs.
	report : Split.Report -> Split
	report = |r| Found(r)

	## The hash that the search is about, so that the caller finds its `Prints`.
	number : Split -> Try(U64, [NotSearching])
	number = |s|
		match s {
			Searching(search) => Ok(search.number)
			_ => Err(NotSearching)
		}

	state : Split -> [Same, Searching, Found(Split.Report)]
	state = |s|
		match s {
			Same => Same
			Searching(_) => Searching
			Found(r) => Found(r)
		}

	## The message of this seat for the present step, once. `again`: also when it was said, after a
	## lost line.
	say : Split, Prints, { again : Bool } -> (Split, [No, Say(List(U8))])
	say = |s, prints, { again }|
		match s {
			Searching(search) if again or !search.is_said => (Searching({ ..search, is_said: True }), Say(message(search, prints)))
			_ => (s, No)
		}

	## Whether a payload is one of the search.
	is_message : List(U8) -> Bool
	is_message = |payload| payload.first() == Ok(kind)

	## A message of a seat. `seats`: those that take part. `prints`: those of the number, to name the
	## part.
	hear : Split, { from : U64, payload : List(U8), seats : List(U64), prints : Prints, now : U64 } -> Split
	hear = |s, { from, payload, seats, prints, now }|
		match s {
			Searching(search) =>
				if payload.starts_with(head(search)) and seats.contains(from) and !search.got.any(|g| g.seat == from) {
					went({ ..search, got: search.got.append({ seat: from, body: payload.drop_first(head(search).len()) }) }, seats, prints, now)
				} else {
					s
				}
			_ => s
		}

	## The seats that take part are other ones now, or time went by. After 5 s with no answer the report
	## has what is known.
	look : Split, { seats : List(U64), prints : Prints, now : U64 } -> Split
	look = |s, { seats, prints, now }|
		match s {
			Searching(search) => if (now >= search.since + patience_ns) found(search, prints, []) else went({ ..search, got: search.got.keep_if(|g| seats.contains(g.seat)) }, seats, prints, now)
			_ => s
		}

	## A report as text, for a log or a message.
	tell : Split.Report -> Str
	tell = |r| {
		names = Str.join_with(r.ids.map(id_text), ", ")
		place = if r.part == "" {
			"the part is not known"
		} else if r.ids == [0] or r.ids.is_empty() {
			"`${r.part}`"
		} else {
			"`${r.part}`, entity ${names}"
		}
		hashes = Str.join_with(r.seats.map(|s| "seat ${s.seat.to_str()} has ${s.hash.to_str()}"), ", ")
		"the worlds differ after step ${r.tick.to_str()}: ${place}${if (hashes == "") "" else " (${hashes})"}"
	}
}

# The first byte of a message (`Relay`).
kind : U8
kind = 3

patience_ns : U64
patience_ns = 5_000_000_000

# The rows of a block, and the most of them that fit into one message.
min_block : U64
min_block = 64

max_block : U64
max_block = 1300

# The slot and the generation of the entity with this `Store.Id.key`.
id_text : U64 -> Str
id_text = |key| {
	parts = key.minus_wrap(1)
	"${parts.shr_zf_wrap(32).to_str()} (generation ${parts.bitwise_and(0xFFFF_FFFF).to_str()})"
}

expect id_text(7 * 0x1_0000_0000 + 3 + 1) == "7 (generation 3)"

# The start of each message of a step, so an answer to an older step does not count.
head : Split.Search -> List(U8)
head = |s| {
	step = match s.step {
		Parts => 0
		Blocks => 1
		Rows => 2
	}
	Reader.put_number(Reader.put_number([kind, step], s.number).append(s.part.to_u8_wrap()), s.block)
}

message : Split.Search, Prints -> List(U8)
message = |s, prints| {
	part = prints.parts().get(s.part) ?? { name: "", from: 0, count: 0, hash: 0 }
	match s.step {
		Parts => prints.parts().fold(head(s), |out, p| Reader.put_u32(Reader.put_number(out, p.count), p.hash))
		Blocks => prints.blocks(part, s.size).fold(head(s), Reader.put_u32)
		Rows => prints.block(part, s.size, s.block).fold(head(s), |out, r| Reader.put_u32(Reader.put_u64(out, r.id), r.hash))
	}
}

# The next step, once all seats answered.
went : Split.Search, List(U64), Prints, U64 -> Split
went = |s, seats, prints, now|
	if s.got.is_empty() or !seats.all(|i| s.got.any(|g| g.seat == i)) {
		Searching(s)
	} else {
		# In the order of the seats, so that each machine makes the same report.
		bodies = s.got.sort_by(|g| g.seat)
		match s.step {
			Parts => {
				all = bodies.map(|b| { seat: b.seat, parts: parts_in(Reader.of(b.body), []) })
				match first_unequal(all.map(|a| a.parts), 0) {
					Ok(part) => {
						here = all.map(|a| { seat: a.seat, part: a.parts.get(part) ?? { count: 0, hash: 0 } })
						rows = here.fold(0.U64, |most, h| most.max(h.part.count))
						next({ ..s, step: Blocks, part, size: ((rows + 199) // 200).max(min_block).min(max_block), hashes: here.map(|h| { seat: h.seat, hash: h.part.hash }) }, now)
					}
					# A seat said a hash that its parts do not have.
					Err(_) => found(s, prints, [])
				}
			}
			Blocks =>
				match first_unequal(bodies.map(|b| words_in(Reader.of(b.body), [])), 0) {
					Ok(block) => next({ ..s, step: Rows, block }, now)
					Err(_) => found(s, prints, [])
				}
			Rows => {
				all = bodies.map(|b| rows_in(Reader.of(b.body), []))
				ids = all.fold([], |list, rows| rows.fold(list, |acc, row| if (acc.len() < 8 and !acc.contains(row.id) and !all.all(|other| other.contains(row))) acc.append(row.id) else acc))
				found(s, prints, ids)
			}
		}
	}

next : Split.Search, U64 -> Split
next = |s, now| Searching({ ..s, since: now, got: [], is_said: False })

found : Split.Search, Prints, List(U64) -> Split
found = |s, prints, ids| {
	part = if (s.hashes.is_empty()) "" else (prints.parts().get(s.part) ?? { name: "", from: 0, count: 0, hash: 0 }).name
	Found({ tick: s.tick, part, ids, seats: s.hashes })
}

# The first place where the lists differ, also by their length.
first_unequal : List(List(a)), U64 -> Try(U64, [Equal]) where [a.is_eq : a, a -> Bool]
first_unequal = |lists, i| {
	items = lists.map(|l| l.get(i))
	if items.all(|x| x.is_err()) {
		Err(Equal)
	} else if items.all(|x| x == (items.first() ?? Err(OutOfBounds))) {
		first_unequal(lists, i + 1)
	} else {
		Ok(i)
	}
}

parts_in : Reader, List({ count : U64, hash : U32 }) -> List({ count : U64, hash : U32 })
parts_in = |r, out| {
	(count, r1) = r.number()
	(hash, r2) = r1.u32()
	if (r2.bad or out.len() == 32) out else parts_in(r2, out.append({ count, hash }))
}

words_in : Reader, List(U32) -> List(U32)
words_in = |r, out| {
	(word, r1) = r.u32()
	if (r1.bad) out else words_in(r1, out.append(word))
}

rows_in : Reader, List({ id : U64, hash : U32 }) -> List({ id : U64, hash : U32 })
rows_in = |r, out| {
	(id, r1) = r.u64()
	(hash, r2) = r1.u32()
	if (r2.bad) out else rows_in(r2, out.append({ id, hash }))
}

# ------------------------------------------------------------ tests

# The rows of `n` things by a value for each, and one number.
prints_of : U64, (U64 -> U32), U32 -> Prints
prints_of = |n, value, gold| {
	rows = List.repeat({}, n).map_with_index(|_, i| i)
	Prints.with_capacity(n).value("gold", |h| h.u32(gold)).list("things", rows.map(|i| { id: i + 1, hash: value(i) }))
}

# All seats answer until the search ends.
run : Split, List(Prints) -> Split
run = |s, worlds|
	if s.number() == Err(NotSearching) {
		s
	} else {
		seats = worlds.map_with_index(|_, i| i)
		own = worlds.first() ?? Prints.with_capacity(0)
		run(
			worlds.fold_with_index(
				s,
				|acc, w, i| match s.say(w, { again: True }).1 {
					Say(payload) => acc.hear({ from: i, payload, seats, prints: own, now: 0 })
					No => acc
				},
			),
			worlds,
		)
	}

begun : Split
begun = Split.start({ number: 300, tick: 6000, now: 0 })

expect {
	equal = prints_of(5000, |_| 7, 1)
	odd = prints_of(5000, |i| if (i == 4321) 8 else 7, 1)
	match run(begun, [equal, odd, equal]).state() {
		Found(r) => r.tick == 6000 and r.part == "things" and r.ids == [4322] and r.seats.map(|s| s.seat) == [0, 1, 2] and r.seats.map(|s| s.hash).drop_at(1).all(|h| h != (r.seats.get(1) ?? { seat: 0, hash: 0 }).hash)
		_ => False
	}
}

# A value has no id. An entity that only one machine has is in the report.
expect
	match (run(begun, [prints_of(9, |_| 7, 1), prints_of(9, |_| 7, 2)]).state(), run(begun, [prints_of(9, |_| 7, 1), prints_of(10, |_| 7, 1)]).state()) {
		(Found(a), Found(b)) => a.part == "gold" and a.ids == [0] and b.part == "things" and b.ids == [10] and Split.tell(b).starts_with("the worlds differ after step 6000: `things`, entity 0 (generation 9) (seat 0 has ")
		_ => False
	}

# Equal parts, and a seat that never answers.
expect {
	p = prints_of(9, |_| 7, 1)
	quiet = begun.look({ seats: [0, 1], prints: p, now: patience_ns })
	unknown = Found({ tick: 6000, part: "", ids: [], seats: [] })
	run(begun, [p, p]).state() == unknown and quiet.state() == unknown and begun.look({ seats: [0, 1], prints: p, now: patience_ns - 1 }).state() == Searching
}

# Bytes that are no answer change nothing, and an answer with nonsense ends the search with a report.
expect {
	p = prints_of(9, |_| 7, 1)
	hear = |s, from, payload| s.hear({ from, payload, seats: [0, 1], prints: p, now: 0 })
	mine = message({ number: 300, tick: 0, since: 0, step: Parts, part: 0, size: 64, block: 0, hashes: [], got: [], is_said: False }, p)
	bad = List.repeat(0xFF.U8, 300)
	ignored = hear(hear(hear(begun, 0, []), 1, bad), 5, mine)
	ignored.look({ seats: [0, 1], prints: p, now: 0 }).state() == Searching and hear(hear(begun, 0, mine), 0, mine).state() == Searching
		and (
			match hear(hear(begun, 0, mine), 1, mine.take_first(5).concat(bad)).number() {
				Ok(300) => True
				_ => False
			}
		)
}

# A seat that answers twice counts once, and an answer to the step before does not count.
expect {
	(p, q) = (prints_of(9, |_| 7, 1), prints_of(9, |_| 7, 2))
	answer : Split, Prints -> List(U8)
	answer = |s, w| match s.say(w, { again: True }).1 {
		Say(bytes) => bytes
		No => []
	}
	hear = |s, from, payload| s.hear({ from, payload, seats: [0, 1], prints: p, now: 0 })
	(old_p, old_q) = (answer(begun, p), answer(begun, q))
	second = hear(hear(hear(begun, 0, old_p), 0, old_p), 1, old_q)
	still = hear(hear(second, 0, old_p), 1, old_q)
	last = hear(hear(still, 0, answer(still, p)), 1, answer(still, q))
	report = hear(hear(last, 0, answer(last, p)), 1, answer(last, q))
	answer(still, p).get(1) == Ok(1) and answer(last, p).get(1) == Ok(2)
		and (
			match report.state() {
				Found(r) => r.part == "gold" and r.seats.map(|s| s.seat) == [0, 1]
				_ => False
			}
		)
}
