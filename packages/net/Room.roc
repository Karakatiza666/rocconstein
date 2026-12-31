import core.Hash
import msgpack.MsgPack
import Relay

## The players of a match, from the lobby to the end, and the messages between them. It is the
## common part of all kinds of multiplayer: `lockstep` and the others keep a `Room` and add how the
## game stays the same.
##
##     room = Room.new({ rules: 7 }).enter({ room: "tea", how: Make(4) }, { name: "Ana", ready: False, pick: 2 })
##
## All seats read the same messages in the same order. Who plays follows from the messages alone, so
## all machines agree about it.
##
## `Room.with_owner` makes a room with an owner, the player who made it. Players join it while the match
## runs, and the owner and each other player say words to each other that nobody else gets (`whisper`).
## When the owner leaves, the match is over for all.
##
## A room does no IO. A host takes `outgoing` to the relay and gives what comes back to `arrive`, as
## `RoccoNet` does.
Room :: {
	kind : [Ordered, Hosted],
	rules : U64,
	role : [Net, Alone, Shows],
	stage : Room.Stage,
	now : U64,
	door : Room.Door,
	me : U64,
	seats : List(Room.Seat),
	visit : U64,

	# The relay. `next`: the number of the next message. `early`: messages that came before it.
	key : List(U8),
	joined : Bool,
	is_shut : Bool,
	next : U32,
	inbox : List(List(U8)),
	early : List({ number : U32, bytes : List(U8) }),
	out : List(List(U8)),
	words : List({ seat : U64, payload : List(U8) }),

	# The start: what this seat wants to say once the room is shut, and what was said.
	starts : [No, With(List(U8))],
	start_bytes : List(U8),
	news : List(Room.News),
}.{

	## `room`: the name of the room at the relay, at most 32 bytes. `Make`: a new one with so many
	## seats, 1 to 8, or 1 to 16 with an owner.
	Door : { room : Str, how : [Make(U8), Join] }

	## `Lobby`: in the room, before the match. `Started`: the seats of the match are fixed, and the game
	## makes its world. `Over`: this player is out.
	Stage : [Off, Joining, Lobby, Started, Playing, Over(Room.End)]

	## `Refused`: by the relay. `LineLost`: no line for longer than the relay waits. `Dropped`: the
	## others went on without this seat. `Quit`: by `leave`. `Ended`: the end of a replay.
	## `OwnerLeft`: the player who ran the match is gone. `OtherVersion`: the owner has other `rules`.
	End : [Refused(Relay.Why), LineLost, Dropped, Quit, Ended, OwnerLeft, OtherVersion]

	## What happened in the match, in the order of the room. `Said`: the bytes belong to the package of
	## the type. `Left`: the seat is gone. `Again`: the line of this seat is back, and what the room did
	## not echo yet may be lost, so say it again.
	## `Came`: a player joined the match that runs. `Whispered`: a word for this seat alone.
	News : [Said({ seat : U64, payload : List(U8) }), Left(U64), Again, Came(U64), Whispered({ seat : U64, payload : List(U8) })]

	## A player. `pick` is a number of the game, such as a nation and a color.
	Player : { seat : U64, name : Str, pick : U32 }

	Seat : { is : [Empty, Here, Away(U64), Gone], plays : Bool, card : Relay.Card }

	## A seat for the page. `Away(ms)`: its line is lost for so long. `same_rules`: False for a player
	## with another build.
	SeatView : { seat : U64, name : Str, pick : U32, ready : Bool, same_rules : Bool, state : [Here, Away(U64), Gone] }

	## `rules`: a number for the rules and the build of the game. Machines with other numbers do not play
	## together.
	new : { rules : U64 } -> Room
	new = |conf| empty(Ordered, conf.rules)

	## A room with an owner, for a type in which one machine runs the match.
	with_owner : { rules : U64 } -> Room
	with_owner = |conf| empty(Hosted, conf.rules)

	# ------------------------------------------------ before the match

	## Go into a room, from any stage. The host then opens the line (`Kit.online!`).
	enter : Room, Room.Door, { name : Str, ready : Bool, pick : U32 } -> Room
	enter = |room, door, c| {
		fresh = again(room)
		{ ..fresh, door, stage: Joining, seats: fresh.seats.set(0, { ..no_seat, card: card_of(fresh, c) }) ?? [] }
	}

	## Change the card of this player, in the lobby.
	card : Room, { name : Str, ready : Bool, pick : U32 } -> Room
	card = |room, c| {
		mine = card_of(room, c)
		carded = with_seat(room, room.me, |s| { ..s, card: mine })
		if (room.stage == Lobby or (room.kind == Hosted and room.stage == Playing)) carded.say(Relay.card(mine)) else carded
	}

	## Start the match for all, from the first seat of the room. `bytes`: what each machine needs to make
	## the same world, such as a seed and a map, at most 8,000. The seats of the match are those in the
	## room when the relay shuts it. A room with an owner is never shut: nobody has to be ready, and who
	## joins later gets the same bytes.
	start : Room, List(U8) -> Try(Room, [NotFirst, NotReady, OtherRules, TooLong])
	start = |room, bytes| {
		here = room.seats.keep_if(is_here)
		if room.stage != Lobby or room.first() != Ok(room.me) {
			Err(NotFirst)
		} else if bytes.len() > 8000 {
			Err(TooLong)
		} else if room.kind == Hosted {
			Ok(room.say(Relay.start(bytes)))
		} else if !here.all(|s| s.card.ready) {
			Err(NotReady)
		} else if !here.all(|s| s.card.rules == room.rules) {
			Err(OtherRules)
		} else if room.is_shut {
			Ok(room.say(Relay.start(bytes)))
		} else {
			Ok({ ..room, starts: With(bytes), out: room.out.append(Relay.shut) })
		}
	}

	## A match with no other player and no relay. `seat`: the player's, 0 when not given, such as
	## when a player goes on alone with a save of a match in which he sat elsewhere.
	solo : Room, { name : Str, pick : U32, seat ?: U64 }, List(U8) -> Room
	solo = |room, own, bytes| {
		fresh = again(room)
		place = own.?seat ?? 0
		worn = card_of(fresh, { name: own.name, ready: True, pick: own.pick })
		seated = with_seat(fresh, place, |s| { ..s, is: Here, card: worn })
		with_match({ ..seated, role: Alone, me: place }, bytes)
	}

	## The seats of a recorded match. The type brings the messages.
	shows : Room, { me : U64, players : List(Room.Player), start : List(U8) } -> Room
	shows = |room, was| {
		fresh = again(room)
		seated = was.players.fold(fresh, |r, p| with_seat(r, p.seat, |s| { ..s, is: Here, card: card_of(r, { name: p.name, ready: True, pick: p.pick }) }))
		with_match({ ..seated, role: Shows, me: was.me }, was.start)
	}

	## The start of the match, in the stage `Started`: the bytes of `start`, and who plays. The game makes
	## its world from them.
	started : Room -> Try({ bytes : List(U8), players : List(Room.Player), me : U64 }, [NotStarted])
	started = |room| if (room.stage == Started) Ok({ bytes: room.start_bytes, players: room.players(), me: room.me }) else Err(NotStarted)

	# ------------------------------------------------ a start of a type

	## `start` with a value of the game, such as the map, the seed and the seats, in MessagePack.
	start_value : Room, s -> Try(Room, [NotFirst, NotReady, OtherRules, TooLong]) where [s.MsgPack.Encodable([])]
	start_value = |room, value| room.start(MsgPack.encode(value))

	## `solo` with a value.
	solo_value : Room, { name : Str, pick : U32, seat ?: U64 }, s -> Room where [s.MsgPack.Encodable([])]
	solo_value = |room, own, value| room.solo(own, MsgPack.encode(value))

	## `started` with the value of `start_value`, also for a player who joined later and for a
	## replay. `BadStart`: the bytes are not a value of this type. They come from another machine,
	## so the game still checks what the value says, such as the number of a map.
	started_value : Room -> Try({ value : s, players : List(Room.Player), me : U64 }, [NotStarted, BadStart]) where [s.MsgPack.Parseable(MsgPack.Err)]
	started_value = |room| {
		begun = room.started()?
		decoded : Try({ value : s, rest : U64 }, MsgPack.Err)
		decoded = MsgPack.parse_prefix(begun.bytes)
		match decoded {
			Ok({ value, rest }) if rest == begun.bytes.len() => Ok({ value, players: begun.players, me: begun.me })
			_ => Err(BadStart)
		}
	}

	# ------------------------------------------------ for the package of a type

	## The match runs.
	plays : Room -> Room
	plays = |room| { ..room, stage: Playing }

	## Say bytes to all seats. They come back to this one too, with their place in the order. The first
	## byte is 16 or more for a type.
	say : Room, List(U8) -> Room
	say = |room, payload| if (room.role == Net) { ..room, out: room.out.append(Relay.say(payload)) } else room

	## Say bytes to one seat: the owner to any, and the others to the owner. For what a later word makes
	## worthless, such as a state: a word that still waits on the way is replaced by the next one for the
	## same seat, and words that were on a line that broke are lost.
	whisper : Room, U64, List(U8) -> Room
	whisper = |room, seat, payload|
		if room.kind == Hosted and room.role == Net and room.joined {
			{ ..room, words: room.words.drop_if(|w| w.seat == seat).append({ seat, payload }) }
		} else {
			room
		}

	## Take the time of the frame and the bytes that came. Gives what happened since the last call.
	hear : Room, U64 -> (Room, List(Room.News))
	hear = |room, at| {
		{ inbox, .. } = room
		heard = if (inbox.is_empty()) { ..room, now: at } else take_all({ ..room, now: at, inbox: [] }, inbox, 0)
		# What was said between the start and `plays` waits for the type.
		if (heard.stage == Playing) ({ ..heard, news: [] }, heard.news) else (heard, [])
	}

	## The others go on without this seat. All seats must decide it from the same messages.
	drop : Room, U64 -> Room
	drop = |room, seat| if (seat == room.me) room.over(Dropped) else with_seat(room, seat, |s| if (s.plays and room.kind == Ordered) { ..s, is: Gone } else no_seat)

	## This player is out.
	over : Room, Room.End -> Room
	over = |room, why| { ..room, stage: Over(why), out: [], words: [] }

	## Go on with this seat alone, after the line is gone for good or when the others are.
	go_alone : Room -> Room
	go_alone = |room| {
		own = room.me
		seats = room.seats.map_with_index(|s, i| if (i == own) { ..s, is: Here } else if (s.plays) { ..s, is: Gone } else s)
		{ ..room, role: Alone, stage: Playing, seats, inbox: [], early: [], news: [], out: if (room.joined) [Relay.leave] else [] }
	}

	# ------------------------------------------------ in all stages

	## Leave the room or the match. The others hear that this seat left.
	leave : Room -> Room
	leave = |room| { ..room, stage: Over(Quit), words: [], out: if (room.role == Net and room.joined) [Relay.leave] else [] }

	rules : Room -> U64
	rules = |room| room.rules

	start_bytes : Room -> List(U8)
	start_bytes = |room| room.start_bytes

	me : Room -> U64
	me = |room| room.me

	stage : Room -> Room.Stage
	stage = |room| room.stage

	role : Room -> [Net, Alone, Shows]
	role = |room| room.role

	now : Room -> U64
	now = |room| room.now

	## Whether this machine runs the match of a room with an owner. Alone, it does.
	is_owner : Room -> Bool
	is_owner = |room| room.kind == Hosted and room.me == 0

	## Whether the line to the relay stands.
	is_joined : Room -> Bool
	is_joined = |room| room.joined

	## Whether the line of this seat stands, as far as this machine heard.
	is_there : Room, U64 -> Bool
	is_there = |room, seat| seat_of(room, seat).is == Here

	## A number that the relay gave to this seat alone, for what the other players must not guess.
	secret : Room -> U64
	secret = |room| Hash.start.bytes(room.key).u64(room.visit).done()

	## The lowest seat, which starts the match.
	first : Room -> Try(U64, [NotFound])
	first = |room| room.seats.find_first_index(is_here)

	## The seats of the match, also those that are gone.
	players : Room -> List(Room.Player)
	players = |room| room.seats.map_with_index(|s, i| { s, i }).keep_if(|{ s, .. }| s.plays).map(|{ s, i }| { seat: i, name: s.card.name, pick: s.card.pick })

	look : Room -> List(Room.SeatView)
	look = |room| room.seats.map_with_index(|s, i| { s, i }).keep_if(|{ s, .. }| s.is != Empty).map(
		|{ s, i }| {
			seat: i,
			name: s.card.name,
			pick: s.card.pick,
			ready: s.card.ready,
			same_rules: s.card.rules == room.rules,
			state: match s.is {
				Away(at) => Away(if (room.now > at) (room.now - at) // 1000000 else 0)
				Gone => Gone
				_ => Here
			},
		},
	)

	# ------------------------------------------------ for the host and for tests

	## The first message on each new line.
	hello : Room -> List(U8)
	hello = |room|
		Relay.hello_of(
			if (room.kind == Hosted) Relay.hosted_contract else Relay.contract,
			{
				how: if room.key.is_empty() {
					match room.door.how {
						Make(seats) => Make(seats)
						Join => Join
					}
				} else {
					Back({ key: room.key, next: room.next })
				},
				room: room.door.room,
			},
		)

	## A message of the relay. The next `hear` reads it.
	arrive : Room, List(U8) -> Room
	arrive = |room, bytes| { ..room, inbox: room.inbox.append(bytes) }

	## The messages for the relay.
	outgoing : Room -> (Room, List(List(U8)))
	outgoing = |room| ({ ..room, out: [], words: [] }, if (room.words.is_empty()) room.out else room.out.concat(Relay.words(room.next, room.words)))

	has_outgoing : Room -> Bool
	has_outgoing = |room| !(room.out.is_empty() and room.words.is_empty())

	## The line ended. The host opens a new one with `hello`.
	line_lost : Room -> Room
	line_lost = |room| { ..room, joined: False, out: [], words: [] }

	## A number that changes with each `enter`, `solo` and `shows`. The host then ends the line of the room
	## before, and opens a new one.
	visit : Room -> U64
	visit = |room| room.visit

	## The host gave up on the line.
	give_up : Room -> Room
	give_up = |room| if (room.needs_line()) room.over(LineLost) else room

	## Whether a host has to keep a line for this room.
	needs_line : Room -> Bool
	needs_line = |room|
		room.role == Net
			and (
				match room.stage {
					Off => False
					Over(_) => False
					_ => True
				}
			)
}

no_card : Relay.Card
no_card = { rules: 0, ready: False, pick: 0, name: "" }

no_seat : Room.Seat
no_seat = { is: Empty, plays: False, card: no_card }

# The most messages that wait for one before them.
max_early : U64
max_early = 256

empty : [Ordered, Hosted], U64 -> Room
empty = |kind, rules| {
	kind,
	rules,
	role: Net,
	stage: Off,
	now: 0,
	door: { room: "", how: Join },
	me: 0,
	seats: List.repeat(no_seat, if (kind == Hosted) Relay.max_hosted else Relay.max_seats),
	visit: 0,
	key: [],
	joined: False,
	is_shut: False,
	next: 0,
	inbox: [],
	early: [],
	out: [],
	words: [],
	starts: No,
	start_bytes: [],
	news: [],
}

again : Room -> Room
again = |room| { ..empty(room.kind, room.rules), now: room.now, visit: room.visit + 1 }

card_of : Room, { name : Str, ready : Bool, pick : U32 } -> Relay.Card
card_of = |room, c| { rules: room.rules, ready: c.ready, pick: c.pick, name: c.name }

with_seat : Room, U64, (Room.Seat -> Room.Seat) -> Room
with_seat = |room, i, f| { ..room, seats: room.seats.update(i, f) ?? [] }

seat_of : Room, U64 -> Room.Seat
seat_of = |room, i| room.seats.get(i) ?? no_seat

is_here : Room.Seat -> Bool
is_here = |s|
	match s.is {
		Here => True
		Away(_) => True
		_ => False
	}

with_match : Room, List(U8) -> Room
with_match = |room, bytes| { ..room, seats: room.seats.map(|s| { ..s, plays: is_here(s) and (room.kind == Ordered or s.card.rules == room.rules) }), stage: Started, start_bytes: bytes }

# A recursion: with `fold`, the compiler can copy the lists of the room.
take_all : Room, List(List(U8)), U64 -> Room
take_all = |room, inbox, i|
	match inbox.get(i) {
		Ok(bytes) => take_all(take(room, bytes), inbox, i + 1)
		Err(_) => room
	}

take : Room, List(U8) -> Room
take = |room, bytes|
	if !room.needs_line() {
		room
	} else {
		match Relay.heard(bytes) {
			Welcome(w) => welcomed(room, w)
			Message({ number, from, payload }) =>
				if number == room.next {
					after = numbered({ ..room, next: number + 1 }, from, payload)
					if (after.early.is_empty()) after else take_early(after)
				} else if number > room.next and room.early.len() < max_early {
					{ ..room, early: room.early.append({ number, bytes }) }
				} else {
					room
				}
			Still => { ..room, out: room.out.append(Relay.still) }
			Word({ from, payload }) => {
				is_known = room.kind == Hosted and seat_of(room, from).plays and (from == 0 or room.me == 0)
				if (is_known and is_in_match(room)) { ..room, news: room.news.append(Whispered({ seat: from, payload })) } else room
			}
			No(NoRoom) if room.kind == Hosted and !room.key.is_empty() => room.over(OwnerLeft)
			No(why) => room.over(Refused(why))
			Bad => room
		}
	}

# A message that came too early, when it is the next one now.
take_early : Room -> Room
take_early = |room| {
	number = room.next
	match room.early.find_first(|m| m.number == number) {
		Ok(m) => take({ ..room, early: room.early.drop_if(|other| other.number == number) }, m.bytes)
		Err(_) => room
	}
}

is_in_match : Room -> Bool
is_in_match = |room| room.stage == Started or room.stage == Playing

welcomed : Room, { seat : U8, seats : U8, taken : U16, shut : Bool, key : List(U8), next : U32 } -> Room
welcomed = |room, w| {
	me = w.seat.to_u64()
	mine = seat_of(room, room.me).card
	if me >= room.seats.len() {
		room
	} else if room.key.is_empty() {
		seats = room.seats.map_with_index(
			|_, i|
				if i == me {
					{ ..no_seat, is: Here, card: mine }
				} else if w.taken.shr_zf_wrap(i.to_u8_wrap()).bitwise_and(1) == 1 {
					{ ..no_seat, is: Here }
				} else {
					no_seat
				},
		)
		{ ..room, stage: Lobby, joined: True, me, seats, key: w.key, next: w.next, is_shut: w.shut }
	} else if me == room.me {
		back = { ..room, joined: True, out: [], news: room.news.append(Again) }
		if (room.stage == Lobby or room.kind == Hosted) back.say(Relay.card(mine)) else back
	} else {
		room
	}
}

numbered : Room, [Seat(U64), Relay(Relay.Event)], List(U8) -> Room
numbered = |room, from, payload|
	match from {
		Seat(i) => if (is_here(seat_of(room, i))) spoken(room, i, payload) else room
		Relay(Joined(i)) if i >= room.seats.len() => room
		Relay(event) =>
			match event {
				Joined(i) if room.kind == Hosted => joined_hosted(room, i)
				Joined(i) =>
					if room.stage == Lobby {
						seated = if (i == room.me) room else with_seat(room, i, |_| { ..no_seat, is: Here })
						seated.say(Relay.card(seat_of(room, room.me).card))
					} else {
						room
					}
				Lost(i) => {
					at = room.now
					with_seat(room, i, |s| if (s.is == Here) { ..s, is: Away(at) } else s)
				}
				Back(i) => with_seat(room, i, |s| if (is_here(s)) { ..s, is: Here } else s)
				Left(0) if room.kind == Hosted and room.me != 0 => room.over(OwnerLeft)
				Left(i) => {
					after = room.drop(i)
					{ ..after, news: after.news.append(Left(i)), words: after.words.drop_if(|w| w.seat == i) }
				}
				Shut =>
					match room.starts {
						With(bytes) if room.first() == Ok(room.me) => { ..room, is_shut: True, starts: No }.say(Relay.start(bytes))
						_ => { ..room, is_shut: True }
					}
				Unknown => room
			}
	}

spoken : Room, U64, List(U8) -> Room
spoken = |room, i, payload|
	if room.kind == Hosted {
		spoken_hosted(room, i, payload)
	} else if room.stage == Lobby {
		match Relay.said(payload) {
			Card(c) => with_seat(room, i, |s| { ..s, card: c })
			Start(bytes) if room.is_shut and room.first() == Ok(i) => with_match(room, bytes)
			_ => room
		}
	} else {
		{ ..room, news: room.news.append(Said({ seat: i, payload })) }
	}

# The player who joins needs the cards of all, and the start when the match runs.
joined_hosted : Room, U64 -> Room
joined_hosted = |room, i| {
	seated = if (i == room.me) room else with_seat(room, i, |_| { ..no_seat, is: Here })
	carded = seated.say(Relay.card(seat_of(room, room.me).card))
	if (room.me == 0 and is_in_match(room)) carded.say(Relay.start(room.start_bytes)) else carded
}

spoken_hosted : Room, U64, List(U8) -> Room
spoken_hosted = |room, i, payload|
	match Relay.said(payload) {
		Card(c) => {
			comes = is_in_match(room) and !(seat_of(room, i).plays) and c.rules == room.rules
			carded = with_seat(room, i, |s| { ..s, card: c, plays: s.plays or comes })
			if (comes) { ..carded, news: carded.news.append(Came(i)) } else carded
		}
		Start(bytes) =>
			if i != 0 or room.stage != Lobby {
				room
			} else if seat_of(room, 0).card.rules != room.rules {
				{ ..room.over(OtherVersion), out: [Relay.leave] }
			} else {
				with_match(room, bytes)
			}
		Other => if (is_in_match(room)) { ..room, news: room.news.append(Said({ seat: i, payload })) } else room
	}

# ------------------------------------------------------------ tests

# A room with rules 7, after `Welcome` as seat `me` of 3. `taken`: the bits of the seats.
in_lobby : U64, U8 -> Room
in_lobby = |own, taken| {
	key = List.repeat(9, 16)
	entered = Room.new({ rules: 7 }).enter({ room: "tea", how: Make(3) }, { name: "me", ready: True, pick: 5 })
	entered.arrive(Relay.welcome({ seat: own.to_u8_wrap(), seats: 3, taken, shut: False, key, next: 0 })).hear(1).0
}

# The room hears these payloads, numbered from its next one. Seat 255 is the relay.
hears : Room, List((U8, List(U8))) -> (Room, List(Room.News))
hears = |room, said| {
	first = room.next
	said.map_with_index(|(seat, payload), i| Relay.message(first + i.to_u32_wrap(), seat, payload)).fold(room, |r, b| r.arrive(b)).hear(room.now)
}

card_bytes : U64, Bool -> List(U8)
card_bytes = |rules, ready| Relay.card({ rules, ready, pick: 1, name: "other" })

# Seats 0 (this one) and 1 in the match.
in_match : {} -> Room
in_match = |{}| {
	(ready, _) = hears(in_lobby(0, 3), [(1, card_bytes(7, True))])
	started = ready.start([4]) ?? crash "no start"
	hears(started, [(255, [4, 0]), (0, Relay.start([4]))]).0.plays()
}

expect Room.new({ rules: 1 }).needs_line() == False

expect {
	lobby = in_lobby(0, 1)
	other = lobby.enter({ room: "b", how: Join }, { name: "me", ready: True, pick: 5 })
	other.visit() != lobby.visit() and lobby.leave().visit() == lobby.visit() and other.needs_line() and !(other.is_joined())
}
expect Relay.max_seats == in_lobby(0, 1).seats.len()

# The first seat starts the match for the seats in the room, once all are ready and have its rules.
expect {
	lobby = in_lobby(0, 3)
	(unready, _) = hears(lobby, [(1, card_bytes(7, False))])
	(foreign, _) = hears(lobby, [(1, card_bytes(8, True))])
	(good, _) = hears(lobby, [(1, card_bytes(7, True))])
	reason = |r| match r.start([]) {
		Err(NotReady) => 1
		Err(OtherRules) => 2
		Err(NotFirst) => 3
		Err(TooLong) => 4
		Ok(_) => 0
	}
	too_long = match good.start(List.repeat(0, 8001)) {
		Err(TooLong) => True
		_ => False
	}
	reason(unready) == 1 and reason(foreign) == 2 and reason(good) == 0 and reason(in_lobby(1, 3)) == 3 and too_long
}

# The start goes out only after the relay shut the room, and then the match has the seats that are in it.
expect {
	(lobby, _) = hears(in_lobby(0, 3), [(1, card_bytes(7, True))])
	(asked, out) = (lobby.start([4]) ?? lobby).outgoing()
	(shut, _) = hears(asked, [(255, [4, 0])])
	(waits, said) = shut.outgoing()
	(on, _) = hears(waits, [(0, Relay.start([4]))])
	out == [Relay.shut] and said == [Relay.say(Relay.start([4]))] and waits.stage() == Lobby and on.stage() == Started
		and (
			match on.started() {
				Ok(s) => s.bytes == [4] and s.me == 0 and s.players.map(|p| p.seat) == [0, 1]
				Err(_) => False
			}
		)
}

# A start that is not from the first seat, or before the room is shut, starts nothing.
expect {
	early = hears(in_lobby(1, 3), [(0, Relay.start([4]))]).0
	wrong = hears(in_lobby(1, 3), [(255, [4, 0]), (1, Relay.start([4]))]).0
	right = hears(in_lobby(1, 3), [(255, [4, 0]), (0, Relay.start([4]))]).0
	early.stage() == Lobby and wrong.stage() == Lobby and right.stage() == Started
}

# In the lobby a seat that joins hears the cards of the others, and a seat that left is free again.
expect {
	(joined, _) = hears(in_lobby(0, 1), [(255, [0, 1])])
	(_, out) = joined.outgoing()
	(left, _) = hears(joined, [(255, [3, 1])])
	out == [Relay.say(Relay.card({ rules: 7, ready: True, pick: 5, name: "me" }))] and joined.look().len() == 2 and left.look().len() == 1
}

# Messages out of order wait for the missing one, and one that comes twice counts once.
expect {
	room = in_match({})
	n = room.next
	word = |i| Relay.message(n + i, 1, [20 + i.to_u8_wrap()])
	(gap, none) = room.arrive(word(2)).arrive(word(1)).arrive(word(1)).hear(5)
	(_, all) = gap.arrive(word(0)).arrive(word(0)).hear(6)
	none == [] and all == [Said({ seat: 1, payload: [20] }), Said({ seat: 1, payload: [21] }), Said({ seat: 1, payload: [22] })]
}

# A flood of messages from far ahead does not fill the memory.
expect {
	room = in_match({})
	flood = List.repeat({}, 1000).fold_with_index(room, |r, _, i| r.arrive(Relay.message(room.next + 5 + i.to_u32_wrap(), 1, [20]))).hear(5).0
	flood.early.len() == max_early
}

# A lost line of another seat: it is away, then back. A seat that left is gone and has no voice.
expect {
	room = in_match({})
	(away, _) = hears(room, [(255, [1, 1])])
	state = |r| match r.look().get(1) {
		Ok({ state: Away(ms), .. }) => ms.to_i64_wrap()
		Ok({ state: Here, .. }) => -1
		_ => -2
	}
	(later, _) = away.hear(3000000001)
	(back, _) = hears(later, [(255, [2, 1])])
	(left, news) = hears(back, [(255, [3, 1]), (1, [20])])
	state(later) == 3000 and state(back) == -1 and state(left) == -2 and news == [Left(1)] and left.players().len() == 2
}

# The own line comes back with the key and the next number, and the room says `Again`.
expect {
	room = in_match({})
	lost = room.say([20]).line_lost()
	(back, news) = lost.arrive(Relay.welcome({ seat: 0, seats: 3, taken: 3, shut: True, key: List.repeat(9, 16), next: 9 })).hear(5)
	!(lost.is_joined()) and !(lost.has_outgoing()) and lost.hello() == Relay.hello({ how: Back({ key: List.repeat(9, 16), next: room.next }), room: "tea" }) and back.is_joined() and news == [Again] and back.next == room.next
}

# The end: the relay refuses, the host gives up, the player leaves. No line is needed then, and
# nothing that arrives counts.
expect {
	refused = in_lobby(0, 1).arrive([3, 4]).hear(2).0
	lost = in_match({}).give_up()
	quit = in_match({}).leave()
	after = hears(quit, [(1, [20])])
	is_refused = match refused.stage() {
		Over(Refused(_)) => True
		_ => False
	}
	is_refused and lost.stage() == Over(LineLost) and quit.stage() == Over(Quit) and quit.outgoing().1 == [Relay.leave] and after.1 == [] and quit.arrive([2]).hear(3).0.outgoing().1 == [Relay.leave] and ![refused, lost, quit].any(|r| r.needs_line())
}

# Alone: one seat, no line, and nothing to send.
expect {
	room = Room.new({ rules: 7 }).solo({ name: "me", pick: 2 }, [1])
	room.stage() == Started and !(room.needs_line()) and !(room.plays().say([20]).has_outgoing()) and room.players() == [{ seat: 0, name: "me", pick: 2 }]
}

# Any bytes from the relay, in the lobby and in a match: no crash.
expect {
	noise : Room -> Room
	noise = |start| List.repeat({}, 3000).fold_with_index(
		start,
		|r, _, i| {
			b = |k| ((i * 7919 + k * 104729 + i * k * 31) // 7 % 256).to_u8_wrap()
			bytes = [(b(0) % 5), b(1) % 8, 0, 0, 0, if (i % 2 == 0) b(2) % 8 else 255, b(3) % 6, b(4), b(5), b(6)].take_first((i % 11))
			numbered_bytes = if (i % 3 == 0) Relay.message(r.next, b(1), bytes) else bytes
			(after, _) = r.arrive(numbered_bytes).hear(i)
			after
		},
	)
	noise(in_lobby(0, 3)).seats.len() == 8 and noise(in_match({})).seats.len() == 8 and noise(hosted_match(0)).seats.len() == 16 and noise(hosted_match(1)).seats.len() == 16
}

# A room with an owner: seat 0, and seat 1. This one is `own`, and the match runs.
hosted_match : U64 -> Room
hosted_match = |own| {
	(room, _) = hears(hosted_lobby(own), [(1 - own.to_u8_wrap(), card_bytes(7, False)), (0, Relay.start([4]))])
	room.plays()
}

hosted_lobby : U64 -> Room
hosted_lobby = |own| {
	entered = Room.with_owner({ rules: 7 }).enter({ room: "tea", how: Make(16) }, { name: "me", ready: False, pick: 5 })
	entered.arrive(Relay.welcome_hosted({ seat: own.to_u8_wrap(), seats: 16, taken: 3, key: List.repeat(9, 16), next: 0 })).hear(1).0
}

# Its hello has contract 2. The owner starts it when it likes, and the relay does not shut it.
expect {
	hello = hosted_lobby(0).line_lost().hello()
	(_, out) = (hosted_lobby(0).start([4]) ?? hosted_lobby(0)).outgoing()
	not_owner = match hosted_lobby(1).start([4]) {
		Err(NotFirst) => True
		_ => False
	}
	hello.get(2) == Ok(2) and out == [Relay.say(Relay.start([4]))] and not_owner and hosted_match(0).is_owner() and !(hosted_match(1).is_owner())
}

# A player who joins the match hears the start again from the owner, and comes with the card.
expect {
	(joined, none) = hears(hosted_match(0), [(255, [0, 12])])
	(quiet, out) = joined.outgoing()
	(there, news) = hears(quiet, [(12, card_bytes(7, False)), (12, card_bytes(7, True))])
	(other, others_news) = hears(quiet, [(12, card_bytes(8, False)), (12, [20])])
	out.drop_first(1) == [Relay.say(Relay.start([4]))] and none == [] and news == [Came(12)] and there.players().map(|p| p.seat) == [0, 1, 12]
		and others_news.drop_if(|n| n != Came(12)) == [] and other.players().len() == 2
}

# The start counts only from the owner, once, and not with other rules.
expect {
	lobby = hosted_lobby(1)
	stage = |said| hears(lobby, said).0.stage()
	stage([(0, card_bytes(7, False)), (255, [0, 2]), (2, Relay.start([4]))]) == Lobby and stage([(0, card_bytes(7, False)), (0, Relay.start([4]))]) == Started
		and stage([(0, card_bytes(8, False)), (0, Relay.start([4]))]) == Over(OtherVersion) and hears(hosted_match(1), [(0, Relay.start([5]))]).0.start_bytes() == [4]
}

# A word goes to one seat. The next one replaces it, and it dies with its line or its player.
expect {
	room = hosted_match(0)
	twice = room.whisper(1, [20]).whisper(1, [21])
	(empty_room, out) = twice.outgoing()
	left_room = hears(twice, [(255, [3, 1])]).0
	out == Relay.words(room.next, [{ seat: 1, payload: [21] }]) and !(empty_room.has_outgoing()) and twice.has_outgoing()
		and !(twice.line_lost().has_outgoing()) and !(left_room.has_outgoing()) and in_match({}).whisper(1, [20]).words == []
}

# Words count between the owner and a player of the match only.
expect {
	news_of = |room, from| {
		(_, news) = room.arrive(Relay.word(from, [20])).hear(2)
		news
	}
	news_of(hosted_match(0), 1) == [Whispered({ seat: 1, payload: [20] })] and news_of(hosted_match(1), 0) == [Whispered({ seat: 0, payload: [20] })]
		and news_of(hosted_match(0), 2) == [] and news_of(in_match({}), 1) == [] and news_of(hosted_lobby(0), 1) == []
		and news_of(hears(hosted_match(1), [(255, [0, 2]), (2, card_bytes(7, False))]).0, 2) == []
}

# The owner leaves, and the match is over, also for a player whose line was lost at that time. The seat
# of another player is free again.
expect {
	gone = hears(hosted_match(1), [(255, [3, 0])]).0
	late = hosted_match(1).line_lost().arrive([3, 3]).hear(2).0
	(alone, news) = hears(hosted_match(0), [(255, [3, 1])])
	gone.stage() == Over(OwnerLeft) and late.stage() == Over(OwnerLeft) and alone.stage() == Playing and news == [Left(1)] and alone.look().len() == 1
}

# A value goes through the room and comes back.
expect {
	sent : { map : Str, seed : U64, seats : List(U8) }
	sent = { map: "meadow", seed: 7, seats: [1, 2, 3] }
	room = Room.new({ rules: 1 }).solo_value({ name: "a", pick: 0 }, sent)
	got : Try({ value : { map : Str, seed : U64, seats : List(U8) }, players : List(Room.Player), me : U64 }, [NotStarted, BadStart])
	got = room.started_value()
	got.map_ok(|m| m.value) == Ok(sent) and room.started().map_ok(|m| m.players) == got.map_ok(|m| m.players)
}

# Bytes that are cut, longer, of another type or that claim more items than there are give
# `BadStart`.
expect {
	sent : { seed : U64, seats : List(U8) }
	sent = { seed: 300, seats: [1, 2, 3] }
	good = MsgPack.encode(sent)
	cuts = List.repeat({}, good.len()).map_with_index(|_, n| good.take_first(n))
	# Claims of 4 billion items or bytes: an array, a map, a string and a binary.
	claims = [0xDD, 0xDF, 0xDB, 0xC6].map(|head| [head, 0xFF, 0xFF, 0xFF, 0xFF])
	broken = cuts.concat(claims).append(good.append(0)).append([0xC1]).concat(claims.map(|c| [0x82, 0xA4, 's', 'e', 'e', 'd', 1, 0xA5, 's', 'e', 'a', 't', 's'].concat(c)))
	broken.all(
		|bytes| {
			got : Try({ value : { seed : U64, seats : List(U8) }, players : List(Room.Player), me : U64 }, [NotStarted, BadStart])
			got = Room.new({ rules: 1 }).solo({ name: "a", pick: 0 }, bytes).started_value()
			got == Err(BadStart)
		},
	)
}

expect {
	got : Try({ value : U64, players : List(Room.Player), me : U64 }, [NotStarted, BadStart])
	got = Room.new({ rules: 1 }).started_value()
	got == Err(NotStarted)
}

# A player who goes on alone keeps his seat.
expect {
	room = Room.new({ rules: 1 }).solo({ name: "b", pick: 0, seat: 2 }, [7])
	room.started().map_ok(|m| (m.me, m.players.map(|p| p.seat))) == Ok((2, [2]))
}

