import msgpack.MsgPack
import core.Events
import core.Game
import core.Store
import core.Timer
import phys.Phys
import phys.Sim
import phys.Snapshot
import phys.Wire

## A save file is a list of named sections, one for each part of the world that the game keeps.
## The values are MessagePack, so a type can gain an optional field (`mood ?: U8`) and still read
## an older file. The same list of sections writes and reads:
##
##     sections = [
##         Save.store("rocks", 1024, rocks),
##         Save.value("score", score),
##     ]
##     bytes = Save.write_game(sections, state)
##     loaded = Save.read_game(sections, state, bytes)?
##
## A file comes from outside, so the reader checks every length and id in it. It gives the new
## world or an error, never a world that is loaded in part.
##
## A value (an entity, an event or one `value`) may hold lists, sets and dicts of at most 65,536
## items each, nested at most 64 deep. The writer crashes on a value past that. The limit is there
## because the decoder makes room for a list before it reads the items.
Save :: [].{
	## One part of a world record, under a name of 1 to 255 bytes that does not start with a dot.
	Section(w) :: {
		name : Str,
		# The pieces that a writer can spread over frames.
		units : w -> U64,
		# The pieces from the first number up to, not with, the second, at the end of the bytes.
		write : w, U64, U64, List(U8) -> List(U8),
		read : w, List(U8) -> Try(w, [Bad(Str)]),
	}

	## Why a file is refused. `NotASave`: it is not a save file. `Damaged`: it is one, but it is cut,
	## changed, or does not fit the types of this game. The text says which part, for a log.
	Error : [NotASave, Damaged(Str)]

	## The entities of a store in 2D, with their ids. `room`: the capacity of the loaded store, as
	## in `Store.with_capacity`.
	store : Str, U64, Game.Lens(w, Store(e), List(Store(e)), List(Store(e))) -> Save.Section(w)
		where [e.pose : e -> Store.Pose, e.MsgPack.Encodable([]), e.MsgPack.Parseable(MsgPack.Err)]
	store = |name, room, lens| store_section(name, lens, |kept| Store.of_saved(kept, room))

	## `store` for entities in 3D.
	store3 : Str, U64, Game.Lens(w, Store(e), List(Store(e)), List(Store(e))) -> Save.Section(w)
		where [e.pose3 : e -> Store.Pose3, e.MsgPack.Encodable([]), e.MsgPack.Parseable(MsgPack.Err)]
	store3 = |name, room, lens| store_section(name, lens, |kept| Store.of_saved3(kept, room))

	## One value of the world record, such as a number or a record of settings.
	value : Str, Game.Lens(w, a, List(a), List(a)) -> Save.Section(w)
		where [a.MsgPack.Encodable([]), a.MsgPack.Parseable(MsgPack.Err)]
	value = |name, lens| {
		name,
		units: |_| 1,
		write: |w, from, to, out| if (from < to) lens(w, [], |a, _| (a, [a])).1.fold(out, |acc, a| encode_onto(acc, a)) else out,
		read: |w, payload| {
			got = parse_all(payload)?
			Ok(lens(w, [got], |a, new| (new.first() ?? a, [])).0)
		},
	}

	## A part that the file keeps in another form than the world, or that the game must check. `get`
	## gives the value to write. `set` puts the read value into the world, or refuses it.
	##
	##     Save.part("zone", |w| w.zone.saved(), |w, kept| ..)
	part : Str, (w -> s), (w, s -> Try(w, [Bad(Str)])) -> Save.Section(w)
		where [s.MsgPack.Encodable([]), s.MsgPack.Parseable(MsgPack.Err)]
	part = |name, get, set| {
		name,
		units: |_| 1,
		write: |w, from, to, out| if (from < to) encode_onto(out, get(w)) else out,
		read: |w, payload| set(w, parse_all(payload)?),
	}

	## The state of a physics world, so that a load goes on with the same bits. Before the file
	## is written, ask for the state with `Sim.checkpoint` and wait until `Sim.awaiting` is False;
	## without it, the section is empty. A load into a world of another backend, version, config or
	## geometry leaves that world as it is, and so does a damaged section: then the entities wait
	## for new bodies. `Sim.resumed` of the loaded world says which of the two it is.
	physics : Str, Game.Lens(w, Sim(b), List(List(U8)), List(List(U8))) -> Save.Section(w)
	physics = |name, lens| {
		name,
		units: |_| 1,
		write: |w, from, to, out|
			if from < to {
				got = lens(w, [], |sim, _| {
					frozen = sim.freeze() ?? []
					(sim, [frozen])
				}).1
				got.fold(out, |acc, bytes| acc.concat(bytes))
			} else {
				out
			},
		read: |w, payload|
			if payload.is_empty() {
				Ok(w)
			} else {
				Ok(
					lens(w, [payload], |sim, given| {
						match sim.resume(given.first() ?? []) {
							Ok(resumed) => (resumed, [])
							Err(_) => (sim, [])
						}
					}).0,
				)
			},
	}

	## `Differs`: the section, and the number of the piece in it, from 0. A piece of a store is one
	## entity, in the order of the store; the last one also has the tables of the ids.
	Difference : [Same, Differs({ part : Str, piece : U64 })]

	## Where two worlds are first written otherwise: for a test of a load, or of two machines.
	difference : List(Save.Section(w)), w, w -> Save.Difference
	difference = |sections, a, b| sections.fold_until(
		Same,
		|_, section| {
			(n, m) = ((section.units)(a), (section.units)(b))
			var $i = 0.U64
			var $found = Same
			while $found == Same and $i < n.max(m).max(1) {
				left = (section.write)(a, $i.min(n), ($i + 1).min(n), [])
				right = (section.write)(b, $i.min(m), ($i + 1).min(m), [])
				if left != right {
					$found = Differs({ part: section.name, piece: $i })
				}
				$i = $i + 1
			}
			if ($found == Same) Continue(Same) else Break($found)
		},
	)

	## The file of a world record.
	write : List(Save.Section(w)), w -> List(U8)
	write = |sections, world| finish(Save.start(sections, world))

	## The file of a game: the sections, the events that wait and the tick.
	write_game : List(Save.Section(w)), Game.State(w, i, ev, c) -> List(U8)
		where [ev.MsgPack.Encodable([])]
	write_game = |sections, state| finish(Save.start_game(sections, state))

	## The world of a file. A section that the file does not have leaves its part of `world` as it
	## is, and a section of the file that `sections` does not name is skipped.
	read : List(Save.Section(w)), w, List(U8) -> Try(w, Save.Error)
	read = |sections, world, file| read_parts(sections, world, parts_of(file)?)

	## The game of a file: its world, its events and its tick, by `Game.load`. Cues are not saved,
	## and the cues of `state` stop with the next frame. The parts of the world that the file does
	## not hold are those of `state`, so give the world of a new game (`Reload.game` of `game`).
	read_game : List(Save.Section(w)), Game.State(w, i, ev, c), List(U8) -> Try(Game.State(w, i, ev, c), Save.Error)
		where [ev.MsgPack.Parseable(MsgPack.Err)]
	read_game = |sections, state, file| {
		parts = parts_of(file)?
		tick = tick_of(payload_of(parts, tick_name)?)?
		events = events_of(payload_of(parts, events_name)?)?
		user = read_parts(sections, Game.kept(state).user, parts)?
		Ok(Game.load(state, { user, events }, tick))
	}

	## A file that is written in pieces. It holds the world as it was at `start`: later steps do not
	## change the file. The first change of each store after `start` copies that store once.
	Writer(w) :: {
		sections : List(Save.Section(w)),
		world : w,
		out : List(U8),
		# The section that is being written, its next piece, and where its payload starts (0
		# before its head).
		section : U64,
		unit : U64,
		payload_at : U64,
		# The checksum of the first `hashed` bytes.
		hash : U32,
		hashed : U64,
	}.{
		## Write about `budget` pieces more. A piece is one entity, one value, or 256 bytes of
		## the checksum at the end.
		more : Save.Writer(w), U64 -> [Busy(Save.Writer(w)), Done(List(U8))]
		more = |writer, budget| advance(writer, budget.max(1))
	}

	## A writer of the file of a world record.
	start : List(Save.Section(w)), w -> Save.Writer(w)
	start = |sections, world| {
		check_names(sections)
		{ sections, world, out: header, section: 0, unit: 0, payload_at: 0, hash: hash_seed, hashed: 0 }
	}

	## A writer of the file of a game. The tick and the events are written here, at once.
	start_game : List(Save.Section(w)), Game.State(w, i, ev, c) -> Save.Writer(w)
		where [ev.MsgPack.Encodable([])]
	start_game = |sections, state| {
		writer = Save.start(sections, Game.kept(state).user)
		events = Game.kept(state).events
		with_tick = frame(writer.out, tick_name, |out| put_le(out, Game.tick(state), 8))
		out = frame(
			with_tick,
			events_name,
			|acc| {
				var $acc = put_le(acc, events.len(), 4)
				var $i = 0.U64
				while $i < events.len() {
					match events.at($i) {
						Ok(ev) => {
							$acc = encode_onto($acc, ev)
						}
						Err(_) => {}
					}
					$i = $i + 1
				}
				$acc
			},
		)
		{ ..writer, out }
	}
}

# ------------------------------------------------------------ format
#
# "RSAV", the version, the sections, and the FNV-1a of all bytes before it. A section is the length
# of its name (1 byte), the name, the length of its payload (4 bytes) and the payload. Numbers are
# little-endian.

header : List(U8)
header = ['R', 'S', 'A', 'V', 1]

tick_name : Str
tick_name = ".tick"

events_name : Str
events_name = ".events"

# The highest tick of a file, so that the steps after a load cannot overflow.
max_tick : U64
max_tick = 0x20_0000_0000_0000

# The highest generation of a slot, for the same reason.
max_gen : U32
max_gen = 0x7FFF_FFFF

hashed_per_unit : U64
hashed_per_unit = 256

hash_seed : U32
hash_seed = 2166136261

hash_range : List(U8), U32, U64, U64 -> U32
hash_range = |bytes, seed, from, to| {
	var $h = seed
	var $i = from
	while $i < to {
		$h = $h.bitwise_xor((bytes.get($i) ?? 0).to_u32()).times_wrap(16777619)
		$i = $i + 1
	}
	$h
}

put_le : List(U8), U64, U64 -> List(U8)
put_le = |out, n, width| {
	var $out = out
	var $rest = n
	var $i = 0.U64
	while $i < width {
		$out = $out.append($rest.to_u8_wrap())
		$rest = $rest // 256
		$i = $i + 1
	}
	$out
}

# The number in `width` bytes at `at`. The caller has checked that they are there.
get_le : List(U8), U64, U64 -> U64
get_le = |bytes, at, width| {
	var $n = 0.U64
	var $i = width
	while $i > 0 {
		$i = $i - 1
		$n = $n * 256 + (bytes.get(at + $i) ?? 0).to_u64()
	}
	$n
}

encode_onto : List(U8), a -> List(U8) where [a.MsgPack.Encodable([])]
encode_onto = |out, value| {
	T : a
	enc = T.encoder_for(MsgPack.{ bytes: [], declared: Bool.False })
	match enc(value, out) {
		Ok(done) =>
			match value_end(done, out.len(), 0) {
				Ok(_) => done
				Err(_) => {
					crash "Save: a value has a list of more than 65,536 items, or is nested more than 64 deep"
				}
			}
	}
}

# The most items of a list in a value, and the most lists and records in each other. A list of
# 65,536 records of 256 bytes is 16 MB, the most that a file can ask the decoder to make room for.
max_items : U64
max_items = 65536

max_depth : U64
max_depth = 64

# Where the MessagePack value at `at` ends, when it is whole and inside the limits. Ext types are
# refused: no writer of this package makes them.
value_end : List(U8), U64, U64 -> Try(U64, [OutOfLimits])
value_end = |bytes, at, depth| {
	b = match bytes.get(at) {
		Ok(byte) => byte
		Err(_) => return Err(OutOfLimits)
	}
	# The bytes of the head, the bytes after it, and the values inside.
	(head, body, inside) = if b < 0x80 or b >= 0xe0 or b == 0xc0 or b == 0xc2 or b == 0xc3 {
		(1, 0, 0)
	} else if b < 0x90 {
		(1, 0, 2 * (b - 0x80).to_u64())
	} else if b < 0xa0 {
		(1, 0, (b - 0x90).to_u64())
	} else if b < 0xc0 {
		(1, (b - 0xa0).to_u64(), 0)
	} else if b == 0xc4 or b == 0xd9 {
		(2, size_at(bytes, at, 1)?, 0)
	} else if b == 0xc5 or b == 0xda {
		(3, size_at(bytes, at, 2)?, 0)
	} else if b == 0xc6 or b == 0xdb {
		(5, size_at(bytes, at, 4)?, 0)
	} else if b == 0xca or b == 0xce or b == 0xd2 {
		(5, 0, 0)
	} else if b == 0xcb or b == 0xcf or b == 0xd3 {
		(9, 0, 0)
	} else if b == 0xcc or b == 0xd0 {
		(2, 0, 0)
	} else if b == 0xcd or b == 0xd1 {
		(3, 0, 0)
	} else if b == 0xdc {
		(3, 0, items_at(bytes, at, 2)?)
	} else if b == 0xdd {
		(5, 0, items_at(bytes, at, 4)?)
	} else if b == 0xde {
		(3, 0, 2 * items_at(bytes, at, 2)?)
	} else if b == 0xdf {
		(5, 0, 2 * items_at(bytes, at, 4)?)
	} else {
		return Err(OutOfLimits)
	}
	var $at = at + head + body
	if $at > bytes.len() or (inside > 0 and depth >= max_depth) {
		return Err(OutOfLimits)
	}
	var $left = inside
	while $left > 0 {
		$at = value_end(bytes, $at, depth + 1)?
		$left = $left - 1
	}
	Ok($at)
}

# The big-endian number of `width` bytes after the head byte at `at`.
size_at : List(U8), U64, U64 -> Try(U64, [OutOfLimits])
size_at = |bytes, at, width| {
	var $n = 0.U64
	var $i = 1.U64
	while $i <= width {
		byte = bytes.get(at + $i) ? |_| OutOfLimits
		$n = $n * 256 + byte.to_u64()
		$i = $i + 1
	}
	Ok($n)
}

items_at : List(U8), U64, U64 -> Try(U64, [OutOfLimits])
items_at = |bytes, at, width| {
	n = size_at(bytes, at, width)?
	if (n > max_items) Err(OutOfLimits) else Ok(n)
}

# The value that starts at `at`, and where it ends.
parse_at : List(U8), U64 -> Try({ value : a, rest : U64 }, MsgPack.Err) where [a.MsgPack.Parseable(MsgPack.Err)]
parse_at = |bytes, at| {
	_ = value_end(bytes, at, 0) ? |_| InvalidMsgPack(at)
	match MsgPack.parse_prefix(bytes.drop_first(at)) {
		Ok({ value, rest }) => Ok({ value, rest: at + rest })
		Err(InvalidMsgPack(inner)) => Err(InvalidMsgPack(at + inner))
		Err(e) => Err(e)
	}
}

parse_all : List(U8) -> Try(a, [Bad(Str)]) where [a.MsgPack.Parseable(MsgPack.Err)]
parse_all = |payload|
	match parse_at(payload, 0) {
		Ok({ value, rest }) => if (rest == payload.len()) Ok(value) else Err(Bad("bytes after the value"))
		Err(e) => Err(Bad(parse_text(e)))
	}

parse_text : MsgPack.Err -> Str
parse_text = |e|
	match e {
		InvalidMsgPack(at) => "invalid value at byte ${at.to_str()}"
		MissingField => "a field is missing"
	}

# `count` values from `at`, and where they end. The list grows as the values are read, so a
# count that the bytes do not hold asks for no memory.
parse_items : List(U8), U64, U64, List(a) -> Try({ items : List(a), rest : U64 }, [Bad(Str)])
	where [a.MsgPack.Parseable(MsgPack.Err)]
parse_items = |bytes, at, count, items|
	if count == 0 {
		Ok({ items, rest: at })
	} else {
		match parse_at(bytes, at) {
			# Each value takes at least one byte.
			Ok({ value, rest }) => if (rest > at) parse_items(bytes, rest, count - 1, items.append(value)) else Err(Bad("an empty value"))
			Err(e) => Err(Bad(parse_text(e)))
		}
	}

# A count of 4 bytes at `at`, of things that take at least `size` bytes each.
count_at : List(U8), U64, U64 -> Try(U64, [Bad(Str)])
count_at = |bytes, at, size| {
	len = bytes.len()
	if at + 4 > len {
		return Err(Bad("cut"))
	}
	count = get_le(bytes, at, 4)
	if (count > (len - at - 4) // size) Err(Bad("a count past the end")) else Ok(count)
}

# A list of U32 with its count, and where it ends.
words_at : List(U8), U64 -> Try({ words : List(U32), rest : U64 }, [Bad(Str)])
words_at = |bytes, at| {
	count = count_at(bytes, at, 4)?
	var $words = List.with_capacity(count)
	var $i = 0.U64
	while $i < count {
		$words = $words.append(get_le(bytes, at + 4 + 4 * $i, 4).to_u32_wrap())
		$i = $i + 1
	}
	Ok({ words: $words, rest: at + 4 + 4 * count })
}

put_words : List(U8), List(U32) -> List(U8)
put_words = |out, words| words.fold(put_le(out, words.len(), 4), |acc, n| put_le(acc, n.to_u64(), 4))

# The payload of a store: the number of entities, the entities, then the tables of the ids.
store_section : Str, Game.Lens(w, Store(e), List(Store(e)), List(Store(e))), (Store.Saved(e) -> Try(Store(e), [BadStore])) -> Save.Section(w)
	where [e.MsgPack.Encodable([]), e.MsgPack.Parseable(MsgPack.Err)]
store_section = |name, lens, build| {
	held = |w| lens(w, [], |s, _| (s, [s])).1
	{
		name,
		units: |w| held(w).fold(0, |_, s| s.len()),
		write: |w, from, to, out| held(w).fold(out, |acc, s| write_store(acc, s.saved(), from, to)),
		read: |w, payload| {
			kept = read_store(payload)?
			s = build(kept) ? |_| Bad("the tables of the ids do not fit")
			Ok(lens(w, [s], |old, new| (new.first() ?? old, [])).0)
		},
	}
}

write_store : List(U8), Store.Saved(e), U64, U64 -> List(U8) where [e.MsgPack.Encodable([])]
write_store = |out, { items, slots, gens, free }, from, to| {
	var $out = if (from == 0) put_le(out, items.len(), 4) else out
	var $i = from
	while $i < to {
		match items.get($i) {
			Ok(item) => {
				$out = encode_onto($out, item)
			}
			Err(_) => {}
		}
		$i = $i + 1
	}
	if (to == items.len()) put_words(put_words(put_words($out, slots), gens), free) else $out
}

read_store : List(U8) -> Try(Store.Saved(e), [Bad(Str)]) where [e.MsgPack.Parseable(MsgPack.Err)]
read_store = |payload| {
	count = count_at(payload, 0, 1)?
	read = parse_items(payload, 4, count, [])?
	slots = words_at(payload, read.rest)?
	gens = words_at(payload, slots.rest)?
	free = words_at(payload, gens.rest)?
	if free.rest != payload.len() {
		Err(Bad("bytes after the tables"))
	} else if gens.words.any(|g| g > max_gen) {
		Err(Bad("a generation out of range"))
	} else {
		Ok({ items: read.items, slots: slots.words, gens: gens.words, free: free.words })
	}
}

tick_of : List(U8) -> Try(U64, Save.Error)
tick_of = |payload| {
	tick = get_le(payload, 0, 8)
	if (payload.len() == 8 and tick <= max_tick) Ok(tick) else Err(Damaged("the tick"))
}

events_of : List(U8) -> Try(Events(ev), Save.Error) where [ev.MsgPack.Parseable(MsgPack.Err)]
events_of = |payload| {
	read = count_at(payload, 0, 1).map_ok(|count| parse_items(payload, 4, count, []))
	match read {
		Ok(Ok({ items, rest })) =>
			if rest == payload.len() {
				Ok(items.fold(Events.with_capacity(items.len()), |q, ev| q.emit(ev)))
			} else {
				Err(Damaged("the events: bytes after them"))
			}
		Ok(Err(Bad(why))) => Err(Damaged("the events: ${why}"))
		Err(Bad(why)) => Err(Damaged("the events: ${why}"))
	}
}

# Append a section whose payload `body` writes.
frame : List(U8), Str, (List(U8) -> List(U8)) -> List(U8)
frame = |out, name, body| {
	opened = open_section(out, name)
	close_section(body(opened), opened.len())
}

# The head of a section, with room for the length of its payload.
open_section : List(U8), Str -> List(U8)
open_section = |out, name| {
	bytes = name.to_utf8()
	put_le(out.append(bytes.len().to_u8_wrap()).concat(bytes), 0, 4)
}

close_section : List(U8), U64 -> List(U8)
close_section = |out, payload_at| {
	len = out.len() - payload_at
	if len > 0xFFFF_FFFF {
		crash "Save: a section over 4 GB"
	}
	var $out = out
	var $rest = len
	var $i = 0.U64
	while $i < 4 {
		$out = $out.set(payload_at - 4 + $i, $rest.to_u8_wrap()) ?? []
		$rest = $rest // 256
		$i = $i + 1
	}
	$out
}

check_names : List(Save.Section(w)) -> {}
check_names = |sections| {
	var $seen = []
	for section in sections {
		len = section.name.count_utf8_bytes()
		if len == 0 or len > 255 or section.name.starts_with(".") or $seen.contains(section.name) {
			crash "Save: a section name is empty, too long, starts with a dot, or is used twice: ${section.name}"
		}
		$seen = $seen.append(section.name)
	}
	{}
}

finish : Save.Writer(w) -> List(U8)
finish = |writer|
	match writer.more(0xFFFF_FFFF) {
		Done(file) => file
		Busy(rest) => finish(rest)
	}

advance : Save.Writer(w), U64 -> [Busy(Save.Writer(w)), Done(List(U8))]
advance = |{ sections, world, out, section, unit, payload_at, hash, hashed }, budget| {
	match sections.get(section) {
		Ok(s) =>
			if budget == 0 {
				Busy({ sections, world, out, section, unit, payload_at, hash, hashed })
			} else {
				opened = if (payload_at == 0) open_section(out, s.name) else out
				at = if (payload_at == 0) opened.len() else payload_at
				units = (s.units)(world)
				to = units.min(unit + budget)
				written = (s.write)(world, unit, to, opened)
				if to == units {
					used = (to - unit).max(1)
					advance({ sections, world, out: close_section(written, at), section: section + 1, unit: 0, payload_at: 0, hash, hashed }, budget - used.min(budget))
				} else {
					Busy({ sections, world, out: written, section, unit: to, payload_at: at, hash, hashed })
				}
			}
		Err(_) => {
			len = out.len()
			to = len.min(hashed + budget * hashed_per_unit)
			next = hash_range(out, hash, hashed, to)
			if (to == len) Done(put_le(out, next.to_u64(), 4)) else Busy({ sections, world, out, section, unit, payload_at, hash: next, hashed: to })
		}
	}
}

# The sections of a file, after the checks of its frame.
parts_of : List(U8) -> Try(List({ name : Str, payload : List(U8) }), Save.Error)
parts_of = |file| {
	if file.len() < header.len() + 4 or file.sublist({ start: 0, len: 4 }) != ['R', 'S', 'A', 'V'] {
		return Err(NotASave)
	}
	if file.get(4) != Ok(1) {
		return Err(Damaged("a version that this game does not know"))
	}
	end = file.len() - 4
	if hash_range(file, hash_seed, 0, end).to_u64() != get_le(file, end, 4) {
		return Err(Damaged("the checksum"))
	}
	var $parts = []
	var $at = header.len()
	while $at < end {
		name_len = (file.get($at) ?? 0).to_u64()
		payload_at = $at + 1 + name_len + 4
		if payload_at > end {
			return Err(Damaged("a section head past the end"))
		}
		len = get_le(file, payload_at - 4, 4)
		if len > end - payload_at {
			return Err(Damaged("a section past the end"))
		}
		name = Str.from_utf8(file.sublist({ start: $at + 1, len: name_len })) ? |_| Damaged("a section name")
		# A file has few sections. The limit keeps the search for a double name cheap.
		if $parts.len() >= 1024 {
			return Err(Damaged("too many sections"))
		}
		if $parts.any(|p| p.name == name) {
			return Err(Damaged("a section twice"))
		}
		$parts = $parts.append({ name, payload: file.sublist({ start: payload_at, len }) })
		$at = payload_at + len
	}
	Ok($parts)
}

payload_of : List({ name : Str, payload : List(U8) }), Str -> Try(List(U8), Save.Error)
payload_of = |parts, name|
	match parts.find_first(|p| p.name == name) {
		Ok(p) => Ok(p.payload)
		Err(_) => Err(Damaged("no section ${name}"))
	}

read_parts : List(Save.Section(w)), w, List({ name : Str, payload : List(U8) }) -> Try(w, Save.Error)
read_parts = |sections, world, parts| {
	check_names(sections)
	var $world = world
	for section in sections {
		match parts.find_first(|p| p.name == section.name) {
			Ok(p) => {
				$world = match (section.read)($world, p.payload) {
					Ok(next) => next
					Err(Bad(why)) => return Err(Damaged("${section.name}: ${why}"))
				}
			}
			Err(_) => {}
		}
	}
	Ok($world)
}

# ------------------------------------------------------------ tests

Rock := { x : F32, hp : U8, owner : Store.Id, fuse : Timer }.{
	encoder_for : _
	parser_for : _

	pose : Rock -> Store.Pose
	pose = |r| { x: r.x, y: 0, angle: 0 }

	alive : Rock -> Bool
	alive = |r| r.hp > 0
}

# `Rock` after the game gained a field.
Boulder := { x : F32, hp : U8, owner : Store.Id, fuse : Timer, mood ?: U8 }.{
	encoder_for : _
	parser_for : _

	pose : Boulder -> Store.Pose
	pose = |r| { x: r.x, y: 0, angle: 0 }

	alive : Boulder -> Bool
	alive = |r| r.hp > 0
}

Ship := { at : F32, name : Str }.{
	encoder_for : _
	parser_for : _

	pose3 : Ship -> Store.Pose3
	pose3 = |s| { x: s.at, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }

	alive : Ship -> Bool
	alive = |_| True
}

Ev : [Hit(Store.Id), Score(U64)]

W : { rocks : Store(Rock), ships : Store(Ship), score : U64, zone : List(U64) }

rocks : Game.Lens(W, Store(Rock), b, c)
rocks = |w, b, f| {
	(a, c) = f(w.rocks, b)
	({ ..w, rocks: a }, c)
}

ships : Game.Lens(W, Store(Ship), b, c)
ships = |w, b, f| {
	(a, c) = f(w.ships, b)
	({ ..w, ships: a }, c)
}

score : Game.Lens(W, U64, b, c)
score = |w, b, f| {
	(a, c) = f(w.score, b)
	({ ..w, score: a }, c)
}

layout : {} -> List(Save.Section(W))
layout = |_| [
	Save.store("rocks", 8, rocks),
	Save.store3("ships", 8, ships),
	Save.value("score", score),
	Save.part(
		"zone",
		|w| w.zone,
		|w, zone| Ok({ ..w, zone }),
	),
]

empty : {} -> W
empty = |_| { rocks: Store.with_capacity(8), ships: Store.with_capacity3(8), score: 0, zone: [] }

# Ships, and rocks that each name a ship as owner. One rock is gone, so a slot is free and its
# generation is above 0.
sample : {} -> (W, List(Store.Id), List(Store.Id))
sample = |_| {
	(ships1, a) = Store.with_capacity3(8).spawn3({ at: 1.5, name: "Ann" })
	(ships2, b) = ships1.spawn3({ at: -2, name: "Bo" })
	(rocks1, r0) = Store.with_capacity(8).spawn({ x: 0, hp: 0, owner: a, fuse: Timer.never })
	(rocks2, r1) = rocks1.spawn({ x: 1, hp: 3, owner: b, fuse: Timer.at(90) })
	(rocks3, r2) = rocks2.spawn({ x: 2.25, hp: 9, owner: a, fuse: Timer.at(0) })
	({ rocks: rocks3.sweep(), ships: ships2, score: 70000, zone: [3, 1, 4] }, [a, b], [r0, r1, r2])
}

spec : Game.Spec(W, U64, Ev, Press, {})
spec = { step_ns: 10000000, max_steps: 1, events: 4, cues: { room: 16, window: 4 }, stores: [], phases: [Game.run("sing", |g, c| g.cue(0, Sing(c.tick)))], huds: [], merge: |_, b| b }

Press := [Sing(U64)].{
	index : Press -> U64
	index = |_| 0
}

# A game at step 5 with two events that wait.
playing : {} -> Game.State(W, U64, Ev, Press)
playing = |_| {
	(world, ids, _) = sample({})
	var $state = Game.start(spec, world)
	var $i = 0
	while $i < 5 {
		$state = Game.one(spec, $state, 0, {}).0
		$i = $i + 1
	}
	kept = Game.kept($state)
	events = kept.events.emit(Hit(ids.first() ?? Store.Id.none)).emit(Score(12))
	Game.restore($state, { user: kept.user, events }, 5, |_, from| from)
}

file_of : {} -> List(U8)
file_of = |_| Save.write_game(layout({}), playing({}))

load : List(U8) -> Try(Game.State(W, U64, Ev, Press), Save.Error)
load = |file| Save.read_game(layout({}), Game.start(spec, empty({})), file)

# A written and read game writes the same bytes, and the world, the events and the tick are equal.
expect {
	file = file_of({})
	match load(file) {
		Ok(back) => {
			user = Game.kept(back).user
			Save.write_game(layout({}), back) == file and Game.tick(back) == 5 and back.events.len() == 2 and user.score == 70000 and user.zone == [3, 1, 4] and user.rocks.len() == 2 and user.ships.len() == 2
		}
		Err(_) => False
	}
}

# Ids stay valid between the stores: each rock finds its ship, and the id of the gone rock stays
# gone, also after its slot is used again.
expect {
	(_, ids, rock_ids) = sample({})
	match load(file_of({})) {
		Ok(back) => {
			user = Game.kept(back).user
			names = user.rocks.fold([], |l, _, r| l.append(user.ships.get(r.owner).map_ok(|s| s.name) ?? "?"))
			gone = user.rocks.get(rock_ids.first() ?? Store.Id.none).is_err()
			kept = user.rocks.get(rock_ids.get(2) ?? Store.Id.none).map_ok(|r| r.fuse) == Ok(Timer.at(0))
			(reused, fresh) = user.rocks.spawn({ x: 9, hp: 1, owner: ids.first() ?? Store.Id.none, fuse: Timer.never })
			names.sort_with(|x, y| if (x == "Ann") Before else if (y == "Ann") After else Same) == ["Ann", "Bo"] and gone and kept and Some(fresh) != Some(rock_ids.first() ?? Store.Id.none) and reused.len() == 3
		}
		Err(_) => False
	}
}

# A file of the old type loads into the type with a new field.
boulders : Game.Lens({ rocks : Store(Boulder) }, Store(Boulder), b, c)
boulders = |w, b, f| {
	(a, c) = f(w.rocks, b)
	({ rocks: a }, c)
}

expect {
	(world, _, _) = sample({})
	file = Save.write(layout({}), world)
	match Save.read([Save.store("rocks", 4, boulders)], { rocks: Store.with_capacity(1) }, file) {
		Ok(back) => back.rocks.fold([], |l, _, r| l.append((r.x, r.hp, r.?mood ?? 7))).sort_with(|x, y| if (x.0 < y.0) Before else After) == [(1, 3, 7), (2.25, 9, 7)]
		Err(_) => False
	}
}

# A section that the file does not have leaves its part, and one that the game does not name is
# skipped.
expect {
	(world, _, _) = sample({})
	file = Save.write([Save.value("score", score)], world)
	all = Save.read(layout({}), empty({}), file)
	none = Save.read([Save.store("other", 4, rocks)], empty({}), file)
	all.map_ok(|w| (w.score, w.rocks.len())) == Ok((70000, 0)) and none.map_ok(|w| w.score) == Ok(0)
}

# A writer that writes one piece at a time gives the same bytes, and a change of the world after
# `start` does not change the file.
pieces : Save.Writer(W), U64, U64 -> (List(U8), U64)
pieces = |writer, budget, calls|
	match writer.more(budget) {
		Done(file) => (file, calls + 1)
		Busy(next) => pieces(next, budget, calls + 1)
	}

expect {
	state = playing({})
	whole = Save.write_game(layout({}), state)
	[1, 2, 3, 100].all(|budget| pieces(Save.start_game(layout({}), state), budget, 0).0 == whole) and pieces(Save.start_game(layout({}), state), 1, 0).1 > 6
}

expect {
	(world, _, _) = sample({})
	writer = Save.start(layout({}), world)
	busy = match writer.more(1) {
		Busy(next) => next
		Done(_) => writer
	}
	changed = { ..world, score: 1, rocks: world.rocks.each({}, |r, _| { ..r, x: 100 }) }
	pieces(busy, 1, 0).0 == Save.write(layout({}), world) and changed.score == 1
}

# Numbers that look random and are the same in each run.
next_random : U64 -> U64
next_random = |n| (n.times_wrap(1103515245).plus_wrap(12345)) % 0x8000_0000

# `file` with one change or one cut.
damaged : List(U8), U64 -> List(U8)
damaged = |file, seed| {
	a = next_random(seed + 1)
	b = next_random(a)
	at = (a // 7) % file.len()
	match b % 4 {
		0 => file.sublist({ start: 0, len: at })
		1 => file.set(at, (b // 16).to_u8_wrap()) ?? []
		2 => file.sublist({ start: 0, len: at }).concat(file.drop_first(at + 1 + b % 5))
		_ => file.set(at, if (b % 8 == 3) 0xdd else 0xff) ?? []
	}
}

# The file with a correct checksum for its bytes.
resealed : List(U8) -> List(U8)
resealed = |file| {
	end = if (file.len() < 4) 0 else file.len() - 4
	put_le(file.sublist({ start: 0, len: end }), hash_range(file, hash_seed, 0, end).to_u64(), 4)
}

# 1,000 cuts and changes of a file: each gives an error.
expect {
	file = file_of({})
	var $bad = 0
	var $seed = 0.U64
	while $seed < 1000 {
		broken = damaged(file, $seed)
		if broken == file or load(broken).is_err() {
			$bad = $bad + 1
		}
		$seed = $seed + 1
	}
	$bad == 1000
}

# 3,000 more with a correct checksum, as a file that was made to do harm has: no crash, and a
# world that loads works on: its entities step, die and spawn, and it saves again.
expect {
	file = file_of({})
	body = file.sublist({ start: 0, len: file.len() - 4 })
	var $refused = 0.U64
	var $loaded = 0.U64
	var $seed = 0.U64
	while $seed < 3000 {
		match load(resealed(damaged(body, $seed).concat([0, 0, 0, 0]))) {
			Err(_) => {
				$refused = $refused + 1
			}
			Ok(back) => {
				user = Game.kept(back).user
				stepped = Game.one(spec, back, 0, {}).0
				swept = user.rocks.each({}, |r, _| { ..r, hp: 0 }).sweep()
				(again, id) = swept.spawn({ x: 0, hp: 1, owner: Store.Id.none, fuse: Timer.never })
				if again.get(id).is_ok() and Game.tick(stepped) == Game.tick(back) + 1 and Save.write_game(layout({}), back).len() > 0 {
					$loaded = $loaded + 1
				}
			}
		}
		$seed = $seed + 1
	}
	$refused + $loaded == 3000 and $refused > 1000
}

# What the reader says.
said : Try(a, Save.Error) -> Str
said = |result|
	match result {
		Ok(_) => "loaded"
		Err(NotASave) => "not a save"
		Err(Damaged(text)) => text
	}

expect said(load([])) == "not a save" and said(load(['R', 'S', 'A', 'X', 1, 0, 0, 0, 0])) == "not a save"
expect said(load(file_of({}).set(4, 2) ?? [])) == "a version that this game does not know"
expect said(load(header.concat([0, 0, 0, 0]))) == "the checksum"
expect said(load(resealed(header.concat([0, 0, 0, 0])))) == "no section .tick"

# A file of these sections, with a correct frame.
made : List((Str, List(U8))) -> List(U8)
made = |parts| resealed(parts.fold(header, |out, p| frame(out, p.0, |o| o.concat(p.1))).concat([0, 0, 0, 0]))

only_rocks : List(U8) -> Str
only_rocks = |payload| said(Save.read([Save.store("rocks", 4, rocks)], empty({}), made([("rocks", payload)])))

# A store without entities: the counts of entities, slots, generations and free slots are all 0.
expect only_rocks(List.repeat(0, 16)) == "loaded"

# Counts past the end, of entities and of each table, are refused before room is made for them.
expect only_rocks([0xff, 0xff, 0xff, 0xff]) == "rocks: a count past the end"
expect only_rocks([0, 0, 0, 0, 9, 0, 0, 0]) == "rocks: a count past the end"
expect only_rocks(List.repeat(0, 12).concat([1, 0, 0, 0])) == "rocks: a count past the end"

# One free slot with a generation that a later removal would overflow, a free slot that no
# generation has, and bytes after the tables.
expect only_rocks([0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0xff, 0xff, 0xff, 0xff, 1, 0, 0, 0, 0, 0, 0, 0]) == "rocks: a generation out of range"
expect only_rocks([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0]) == "rocks: the tables of the ids do not fit"
expect only_rocks(List.repeat(0, 17)) == "rocks: bytes after the tables"

expect said(Save.read(layout({}), empty({}), made([("score", [1]), ("score", [2])]))) == "a section twice"
expect said(load(made([(".tick", [0, 0, 0, 0, 0, 0, 0x40, 0]), (".events", [0, 0, 0, 0])]))) == "the tick"
expect said(load(made([(".tick", [5, 0, 0, 0, 0, 0, 0, 0]), (".events", [1, 0, 0, 0])]))) == "the events: a count past the end"

# A section that says it is longer than the file, also one that no one reads, and bytes after a value.
expect said(load(resealed(header.concat([1, 'x', 100, 0, 0, 0, 0, 0, 0, 0])))) == "a section past the end"
expect said(Save.read(layout({}), empty({}), made([("score", [1, 2])]))) == "score: bytes after the value"

# Lengths inside a value that are past the end.
expect said(Save.read(layout({}), empty({}), made([("zone", [0xdd, 0xff, 0xff, 0xff, 0xff])]))).starts_with("zone: invalid value")

# A load gives nothing at all when its last section is bad.
expect {
	(world, _, _) = sample({})
	good = Save.write(layout({}), world)
	rocks_part = payload_of(parts_of(good) ?? [], "rocks") ?? []
	said(Save.read(layout({}), empty({}), made([("rocks", rocks_part), ("zone", [0xc1])]))).starts_with("zone:")
}

# A loaded game stops the cues of the old game.
expect {
	old = playing({})
	sent = Game.sent(old)
	stops = |state| state.cues.fold(0.U64, |n, news| match news {
		Stop(_) => n + 1
		Start(_) => n
	})
	match Save.read_game(layout({}), sent, file_of({})) {
		Ok(back) => stops(back) == 4
		Err(_) => False
	}
}

# A list in a value has at most 65,536 items, so a small file cannot ask for much memory, and
# values are nested at most 64 deep.
list_of : U64 -> List(U8)
list_of = |n| put_be([0xdd], n, 4).concat(List.repeat(0, n))

put_be : List(U8), U64, U64 -> List(U8)
put_be = |out, n, width| put_le([], n, width).fold_rev(out, |b, acc| acc.append(b))

expect value_end(list_of(65536), 0, 0) == Ok(65541) and value_end(list_of(65537), 0, 0).is_err()

expect value_end(List.repeat(0x91, 64).append(0), 0, 0) == Ok(65) and value_end(List.repeat(0x91, 65).append(0), 0, 0).is_err()

# Every head byte: the values that the writer makes end where they should.
expect {
	whole = [
		[0x00], [0xff], [0xc0], [0xc3], [0xa1, 0x61], [0xc4, 1, 0], [0xc5, 0, 1, 0], [0xc6, 0, 0, 0, 1, 0],
		[0xd9, 1, 0], [0xda, 0, 1, 0], [0xdb, 0, 0, 0, 1, 0], [0xca, 0, 0, 0, 0], [0xcb, 0, 0, 0, 0, 0, 0, 0, 0],
		[0xcc, 0], [0xcd, 0, 0], [0xce, 0, 0, 0, 0], [0xcf, 0, 0, 0, 0, 0, 0, 0, 0], [0xd0, 0], [0xd1, 0, 0],
		[0xd2, 0, 0, 0, 0], [0xd3, 0, 0, 0, 0, 0, 0, 0, 0], [0x92, 0, 0], [0x81, 0, 0], [0xdc, 0, 1, 0],
		[0xdd, 0, 0, 0, 1, 0], [0xde, 0, 1, 0, 0], [0xdf, 0, 0, 0, 1, 0, 0],
	]
	whole.all(|v| value_end(v, 0, 0) == Ok(v.len()) and value_end(v.drop_last(1), 0, 0).is_err()) and value_end([0xc1], 0, 0).is_err() and value_end([0xd4, 0, 0], 0, 0).is_err()
}

expect said(Save.read(layout({}), empty({}), made([("zone", list_of(65537))]))).starts_with("zone: invalid value")

# The section of a physics world. `Stub` is a backend that answers at once with a snapshot of no
# bodies; the bits of a real world are in the tests of `game` and `phys-cpu`.

Stub :: { answers : List({ stamp : U64, bytes : List(U8) }) }.{
	caps : Stub -> Phys.Caps
	caps = |_| {
		name: "stub",
		version: 1,
		determinism: Exact,
		dims3: True,
		shapes: [Sphere],
		joints: [],
		geometry: [],
		character: False,
		bullet: False,
		history: 8,
		min_latency: 1,
		capacity: 8,
		restore: True,
		readback_bytes: 0,
	}

	send : Stub, p, U64, List(U8) -> (Stub, p)
	send = |{ answers }, pen, step, batch| {
		out = Wire.Writer.new(64).begin(step, 0, 0)
		var $out = out
		var $at = Wire.first_record
		var $more = True
		while $more {
			match Wire.next(batch, $at) {
				Next(Snapshot(ticket), end) => {
					none = { step, bodies: [], joints: [], geometry: [], private: Private({ backend: "stub", version: 1, bytes: [] }) }
					$out = $out.snapshot(ticket, Snapshot.encode(none))
					$at = end
				}
				Next(_, end) => {
					$at = end
				}
				_ => {
					$more = False
				}
			}
		}
		({ answers: answers.append({ stamp: step, bytes: $out.end().bytes() }) }, pen)
	}

	take : Stub, {}, a, (a, Wire.Arrival, Wire.Bytes -> a) -> (Stub, a)
	take = |{ answers }, _, acc, f| {
		got = answers.fold(acc, |a, m| f(a, { stamp: m.stamp, status: 200, at: 0, len: m.bytes.len().to_u32_wrap() }, Wire.Bytes.new(m.bytes)))
		({ answers: [] }, got)
	}
}

P : { sim : Sim(Stub) }

sim_of : Game.Lens(P, Sim(Stub), b, c)
sim_of = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ sim: a }, c)
}

fresh_sim : {} -> Sim(Stub)
fresh_sim = |{}| Sim.start(Phys.config(4), { answers: [] }) ?? crash "refused"

# One step of a world with its result.
advanced : Sim(Stub) -> Sim(Stub)
advanced = |s| s.gate().0.seal({}).0.take({})

physics_file : Sim(Stub) -> List(U8)
physics_file = |sim| Save.write([Save.physics("sim", sim_of)], { sim: sim })

loaded_sim : List(U8) -> Try(Sim(Stub), Save.Error)
loaded_sim = |file| Save.read([Save.physics("sim", sim_of)], { sim: fresh_sim({}) }, file).map_ok(|w| w.sim)

# A world held at a checkpoint goes into the file, and a load resumes at its step.
expect {
	held = advanced(advanced(fresh_sim({})).checkpoint())
	match loaded_sim(physics_file(held)) {
		Ok(sim) => sim.resumed() and sim.now() == 3 and sim.view_step() == held.view_step()
		Err(_) => False
	}
}

# Without a checkpoint the section is empty, and a damaged one is left out: both load a world as
# it was.
expect {
	plain = physics_file(advanced(advanced(fresh_sim({}))))
	broken = Save.write([Save.part("sim", |_| "not a state", |w, _| Ok(w))], {})
	[plain, broken].all(|file| loaded_sim(file).map_ok(|sim| !sim.resumed() and sim.now() == 1) == Ok(True))
}

# `difference` names the section and the entity.
expect {
	(world, _, ids) = sample({})
	moved = { ..world, rocks: world.rocks.update(ids.get(1) ?? Store.Id.none, |r| { ..r, x: 3 }) }
	scored = { ..world, score: 1 }
	Save.difference(layout({}), world, world) == Same
		and Save.difference(layout({}), world, moved) == Differs({ part: "rocks", piece: 1 })
		and Save.difference(layout({}), world, scored) == Differs({ part: "score", piece: 0 })
		and Save.difference(layout({}), world, empty({})) == Differs({ part: "rocks", piece: 0 })
}

