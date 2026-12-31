import core.Game
import core.Hash
import msgpack.MsgPack
import net.Clock
import net.Prints
import net.Record
import net.Relay
import net.Room
import net.Split
import Wire

## A match in lockstep: each machine runs the whole simulation, and only orders go over the network.
## `Lockstep` is the line of one player. It is a part of the world record, with the `Room` in it, and
## `Lockstep.phase` runs the orders of all seats in the same step on each machine:
##
##     phases: [Lockstep.phase("orders", at_line, { act: obey, prints }), ..]
##
## `o` is the type of an order. It derives `encoder_for` and `parser_for`. An order comes from another
## machine, so `act` checks all of it: that the units belong to the seat, that a place is on the map,
## that a number is finite.
##
## The world must be the same on each machine, so a step reads nothing of one machine: no camera, no
## selection, no seat of this player, no time of the clock.
##
## A turn is some steps. The orders of a turn run at its first step, and each seat says its orders for a
## turn some turns ahead, so that they are there in time. A step waits while the orders of a seat are
## missing.
Lockstep(o) :: {
	conf : Lockstep.Conf,
	# Always empty. It holds the type of the orders.
	kind : List(o),
	room : Room,
	seats : List(Lockstep.Seat),
	clock : Clock,

	# The turns. `turn`: the last one that began. `base`: the steps before turn 1. `said`: the last turn
	# of this seat. `mine`: turns that did not come back yet, to say again after a lost line. `asked`:
	# the turn that a step asked for, and when.
	turn : U64,
	base : [Unset, At(U64)],
	said : U64,
	given : List(List(U8)),
	mine : List({ turn : U64, payload : List(U8) }),
	slots : List(Lockstep.Slot),
	asked : { turn : U64, at : U64 },
	stop : U64,

	# The pause. A pause after turn `paused` ends when `go_on` reaches it. `stands`: the turn whose last
	# step ran before the pause. `hold`: the pause of a match with no other player.
	wants_pause : Bool,
	paused : U64,
	paused_by : U64,
	stands : U64,
	go_on : U64,
	hold : Bool,
	percent : U64,
	jump_to : U64,

	# The hashes: those of this machine by entity, and for each number the first one that a seat said.
	books : List({ number : U64, prints : Prints }),
	unsaid : [No, Print({ number : U64, hash : U32 })],
	firsts : List({ number : U64, hash : U32 }),
	split : Split,

	# The replay that this match writes, or the one that runs.
	record : List(U8),
	recorded : U64,
	shows : { bytes : List(U8), at : Record.Cursor, last : U64, hashes : List(U16) },
}.{

	## `rules`: a number for the rules and the build of the game, such as a `Hash` of its tables and a
	## version that you count up. Two machines with other numbers do not play together, and a replay of
	## other rules does not run. `step_ns`: that of the `Game.Spec`. `turn`: the steps of a turn, about
	## 50 ms together: 1 for a step of 50 ms. A shorter turn runs orders sooner and sends more messages.
	## A turn is at least 1 ms. `every`: the steps between two hashes, a multiple of `turn`.
	Conf : { rules : U64, step_ns : U64, turn : U64, every : U64 }

	## What `act` gets: an order of a seat, or that the seat is gone, once, in the first step without it.
	## The game then decides what its army does.
	Said(ord) : [Order(ord), Left]

	## The code of the game for the phase. `prints`: the hashes of all that the rules read.
	Rules(w, ev, c, ord) : { act : Game.World(w, ev, c), U64, Lockstep.Said(ord) -> Game.World(w, ev, c), prints : w, Prints -> Prints }

	## What the players see. `delay_ms`: how long an order of this player waits. `turn`, `last_turn`: the
	## place in a replay.
	View : {
		stage : Room.Stage,
		me : U64,
		seats : List(Lockstep.SeatView),
		pause : [Runs, PausedBy(U64), Held],
		delay_ms : U64,
		split : [Same, Searching, Found(Split.Report)],
		turn : U64,
		last_turn : U64,
	}

	## `Late(ms)`: the game waits for this seat. `Away(ms)`: its line is lost for so long. `Gone`: it left
	## the match.
	SeatView : { seat : U64, name : Str, pick : U32, state : [Here, Late(U64), Away(U64), Gone] }

	Seat : {
		is : [Out, In, Gone],
		heard : U64,
		# The seats that want to go on without it, while `heard` is `votes_at`.
		votes : U8,
		votes_at : U64,
		voted_at : U64,
	}

	Slot : { came : U64, pause : Bool, orders : List(U8) }

	## What the frame does with the clock of the game: `Speed` in percent, 0 in a pause, or whole steps
	## at once, for a jump in a replay.
	Drive : [Speed(U32), Skip(U32)]

	Ask : [Begin(U64), Printed(Prints), Take(U64), Close, Ready(U64)]

	Answer : [Done, Inside, Turn, WantPrints(Prints), Orders(List(U8)), Gone, IsReady(Bool)]

	# ------------------------------------------------ before the match

	## A line with a room that nobody entered yet.
	new : Lockstep.Conf -> Lockstep(o)
	new = |conf| {
		if conf.turn == 0 or conf.every == 0 or conf.every % conf.turn != 0 or conf.step_ns == 0 {
			crash "Lockstep.new: `every` must be a multiple of `turn`, and `turn` and `step_ns` above 0"
		}
		fresh(conf, Room.new({ rules: Hash.start.u64(conf.rules).u64(conf.step_ns).u64(conf.turn).u64(conf.every).u8(Relay.contract).done() }))
	}

	## The room in the line, for the lobby and for the host.
	at_room : Game.Lens(Lockstep(o), Room, b, c)
	at_room = |line, b, f| {
		(a, c) = f(line.room, b)
		({ ..line, room: a }, c)
	}

	room : Lockstep(o) -> Room
	room = |line| line.room

	over_room : Lockstep(o), (Room -> Room) -> Lockstep(o)
	over_room = |line, f| { ..line, room: f(line.room) }

	## Run a replay in place of a match. The room is then `Started` with the seats of that match.
	## `OtherRules`: another build made it.
	replay : Lockstep(o), List(U8) -> Try(Lockstep(o), [BadReplay, OtherRules])
	replay = |line, bytes| {
		{ head, first, last } = Record.open(bytes)?
		clean = fresh(line.conf, line.room.shows({ me: head.me, players: head.players, start: head.start }))
		if (head.rules == line.room.rules()) Ok({ ..clean, shows: { bytes, at: first, last, hashes: [] } }) else Err(OtherRules)
	}

	## The line for the world of the match, once `room().started()` gives the start. The first step of the
	## world comes next.
	begin : Lockstep(o) -> Lockstep(o)
	begin = |line| {
		played = line.room.players()
		is_replay = line.room.role() == Shows
		heard = if (is_replay) line.shows.last else 0
		seats = List.repeat({}, Relay.max_seats).map_with_index(|_, i| if (played.any(|p| p.seat == i)) { ..no_seat, is: In, heard } else no_seat)
		playing = {
			..fresh(line.conf, line.room.plays()),
			seats,
			stop: if (is_replay) line.shows.last else no_stop,
			shows: line.shows,
			clock: Clock.new({ seats: Relay.max_seats, ahead: if (line.room.role() == Net) 2 else 1 }),
			record: Record.head({ rules: line.room.rules(), me: line.room.me(), players: played, start: line.room.start_bytes() }),
		}
		if (is_replay) playing else say_turns(playing)
	}

	# ------------------------------------------------ in the match

	## Give an order. All machines run it some turns later, so show the player at once that it was heard.
	## `TooLong`: more than 8,000 bytes, so split it.
	give : Lockstep(o), o -> Try(Lockstep(o), [TooLong(U64)]) where [o.MsgPack.Encodable([])]
	give = |line, order| {
		bytes = MsgPack.encode(order)
		if bytes.len() > max_orders {
			Err(TooLong(bytes.len()))
		} else if line.room.stage() != Playing or line.room.role() == Shows {
			Ok(line)
		} else {
			Ok({ ..line, given: line.given.append(bytes) })
		}
	}

	## Stop the match for all, or go on. Each seat can end the pause of another one.
	pause : Lockstep(o), Bool -> Lockstep(o)
	pause = |line, on|
		if line.room.role() != Net {
			{ ..line, hold: on }
		} else if on {
			{ ..line, wants_pause: line.room.stage() == Playing }
		} else if is_paused(line) {
			say({ ..line, wants_pause: False }, Wire.go_on(line.turn))
		} else {
			{ ..line, wants_pause: False }
		}

	## The speed in percent, 25 to 800, of a match with no other player or of a replay.
	at_speed : Lockstep(o), U64 -> Lockstep(o)
	at_speed = |line, percent| if (line.room.role() == Net) line else { ..line, percent: percent.max(25).min(800) }

	## In a replay, run to this turn without pictures. For a turn that is over, start the replay again
	## first.
	jump : Lockstep(o), U64 -> Lockstep(o)
	jump = |line, to| if (line.room.role() == Shows) { ..line, jump_to: to.min(line.shows.last) } else line

	## Whether a jump runs, so that the game leaves out its sounds.
	is_jumping : Lockstep(o) -> Bool
	is_jumping = |line| line.room.role() == Shows and line.jump_to > line.turn

	## Go on without the others, whose seats are then `Left`: after the line is lost for good, or when the
	## game waits too long. Each machine then has its own match.
	go_alone : Lockstep(o) -> Lockstep(o)
	go_alone = |line|
		if line.room.role() != Net or !line.seats.any(|s| s.is != Out) or !line.split.is_none() {
			line
		} else {
			self = line.room.me()
			# What did not come back yet counts here.
			own = line.mine.fold({ ..line, room: line.room.go_alone(), mine: [] }, |l, m| spoken(l, self, m.payload))
			seats = own.seats.map_with_index(|s, i| if (i == self) { ..s, is: In } else if (s.is == In) { ..s, is: Gone } else s)
			say_turns({ ..own, seats, clock: Clock.new({ seats: Relay.max_seats, ahead: 1 }), hold: False, go_on: own.turn.max(own.go_on) })
		}

	## The replay of the match up to now, for a file. A match that differs has it too.
	replay_bytes : Lockstep(o) -> List(U8)
	replay_bytes = |line| if (line.room.role() == Shows) line.shows.bytes else if (line.record.is_empty()) [] else Record.end(line.record, line.turn - line.recorded)

	look : Lockstep(o) -> Lockstep.View
	look = |line| {
		waited = waited_ms(line)
		{
			stage: line.room.stage(),
			me: line.room.me(),
			seats: line.room.look().map(
				|v| {
					s = seat_of(line, v.seat)
					state = if (s.is == Gone) Gone else if (waited >= late_ms and s.is == In and s.heard < line.asked.turn) Late(waited) else v.state
					{ seat: v.seat, name: v.name, pick: v.pick, state }
				},
			),
			pause: if (line.hold) Held else if (is_paused(line)) PausedBy(line.paused_by) else Runs,
			delay_ms: line.clock.ahead() * turn_ms(line),
			split: line.split.state(),
			turn: line.turn,
			last_turn: if (line.room.role() == Shows) line.shows.last else line.turn,
		}
	}

	## A number that changes when `look` changes in a way that a player sees at once. A time counts in
	## whole seconds. For a `Game.hud`, so that the page is made again.
	news : Lockstep(o) -> U64
	news = |line| {
		stage_number = match line.room.stage() {
			Off => 0
			Joining => 1
			Lobby => 2
			Started => 3
			Playing => 4
			Over(_) => 5
		}
		split_number = match line.split.state() {
			Same => 0
			Searching => 1
			Found(_) => 2
		}
		start = Hash.start.u64(stage_number).u64(waited_ms(line) // 1000).u64(split_number).u64(line.clock.ahead()).bool(line.hold).bool(is_paused(line))
		line.room.look().fold(
			start,
			|h, v| {
				state = match v.state {
					Here => 1
					Gone => 2
					Away(ms) => 3 + ms // 1000
				}
				h.u64(v.seat).u64(state).u32(v.pick).bool(v.ready).str(v.name).bool(seat_of(line, v.seat).is == Gone)
			},
		).done()
	}

	# ------------------------------------------------ for the host and for tests

	## Once in each frame, before its steps, with the time of the frame.
	frame : Lockstep(o), U64 -> Lockstep(o)
	frame = |line, now| {
		{ room: before, .. } = line
		(after, happened) = before.hear(now)
		judged(heard_all({ ..line, room: after }, happened, 0))
	}

	drive : Lockstep(o) -> Lockstep.Drive
	drive = |line|
		if line.hold or (is_paused(line) and line.stands == line.turn) {
			Speed(0)
		} else if line.is_jumping() {
			Skip(((line.jump_to - line.turn) * line.conf.turn).min(skip_steps).to_u32_wrap())
		} else {
			Speed((if (line.room.role() == Net) line.clock.pace() else line.percent).to_u32_wrap())
		}

	## The phase of the orders. It must be the first one of the step: the hashes are those of the
	## world between two steps.
	phase : Str, Game.Lens(w, Lockstep(o), Lockstep.Ask, Lockstep.Answer), Lockstep.Rules(w, ev, c, o) -> Game.Phase(w, i, ev, c, x)
		where [o.MsgPack.Parseable(MsgPack.Err)]
	phase = |name, lens, rules|
		Game.custom({
			name,
			turn: |w, x| (w, x),
			ready: |w, x, tick| {
				(w1, answer) = lens(w, Ready(tick), work)
				go = match answer {
					IsReady(yes) => yes
					_ => False
				}
				(w1, x, go)
			},
			run: |g, x, c| (turn_begins(g, lens, rules, c.tick), x),
		})
}

# ------------------------------------------------------------ constants

# The turns that a line keeps. A seat can say at most `Clock.most` turns beyond the last whole turn, and
# that one is at most as many beyond the turn of this machine.
window : U64
window = 64

# The most bytes of orders in one turn, and the most orders. The rest waits for the next turn.
max_orders : U64
max_orders = 8000

max_order_count : U64
max_order_count = 64

no_stop : U64
no_stop = 0xFFFF_FFFF_FFFF_FFFF

# A seat is late after so long, and the others drop it after so long.
late_ms : U64
late_ms = 1000

patience_ms : U64
patience_ms = 30000

# The time between two reports of the times. The first turns have more of them, so that the delay fits
# a slow line soon.
report_ms : U64
report_ms = 1000

is_report : Lockstep(o), U64 -> Bool
is_report = |line, turn| {
	every = (report_ms // turn_ms(line)).max(1)
	turn % every == 0 or (turn < every and turn % 5 == 0)
}

# The steps of one frame in a jump.
skip_steps : U64
skip_steps = 40

# The hashes of so many times stay, because the hash of another machine comes later than the own.
books_kept : U64
books_kept = 4

firsts_kept : U64
firsts_kept = 16

no_seat : Lockstep.Seat
no_seat = { is: Out, heard: 0, votes: 0, votes_at: 0, voted_at: no_stop }

no_slot : Lockstep.Slot
no_slot = { came: 0, pause: False, orders: [] }

# ------------------------------------------------------------ small parts

fresh : Lockstep.Conf, Room -> Lockstep(o)
fresh = |conf, own_room| {
	conf,
	kind: [],
	room: own_room,
	seats: List.repeat(no_seat, Relay.max_seats),
	clock: Clock.new({ seats: Relay.max_seats, ahead: 2 }),
	turn: 0,
	base: Unset,
	said: 0,
	given: [],
	mine: [],
	slots: List.repeat(no_slot, window * Relay.max_seats),
	asked: { turn: 0, at: 0 },
	stop: no_stop,
	wants_pause: False,
	paused: 0,
	paused_by: 0,
	stands: 0,
	go_on: 0,
	hold: False,
	percent: 100,
	jump_to: 0,
	books: [],
	unsaid: No,
	firsts: List.repeat({ number: no_stop, hash: 0 }, firsts_kept),
	split: Split.none,
	record: [],
	recorded: 0,
	shows: { bytes: [], at: { at: 0, turn: 0, parts: 0 }, last: 0, hashes: [] },
}

with_seat : Lockstep(o), U64, (Lockstep.Seat -> Lockstep.Seat) -> Lockstep(o)
with_seat = |line, i, f| { ..line, seats: line.seats.update(i, f) ?? [] }

seat_of : Lockstep(o), U64 -> Lockstep.Seat
seat_of = |line, i| line.seats.get(i) ?? no_seat

is_in : Lockstep.Seat -> Bool
is_in = |s| s.is == In

seats_in : Lockstep(o) -> List(U64)
seats_in = |line| line.seats.map_with_index(|s, i| { s, i }).keep_if(|{ s, .. }| is_in(s)).map(|{ i, .. }| i)

ms_between : U64, U64 -> U64
ms_between = |from, to| if (to > from) (to - from) // 1000000 else 0

# `b - a` in ms, below 0 when `b` was first.
signed_ms : U64, U64 -> I64
signed_ms = |a, b| if (b >= a) ms_between(a, b).to_i64_wrap() else -(ms_between(b, a).to_i64_wrap())

turn_ms : Lockstep(o) -> U64
turn_ms = |line| line.conf.turn * line.conf.step_ns // 1000000

slot_at : U64, U64 -> U64
slot_at = |turn, seat| turn % window * Relay.max_seats + seat

is_paused : Lockstep(o) -> Bool
is_paused = |line| line.paused > line.go_on and line.turn == line.paused

# How long a step waits for the orders of a seat.
waited_ms : Lockstep(o) -> U64
waited_ms = |line| {
	waits = line.room.stage() == Playing and line.asked.turn == line.turn + 1 and !is_paused(line) and !line.hold and line.asked.turn <= line.stop
	if (waits) ms_between(line.asked.at, line.room.now()) else 0
}

say : Lockstep(o), List(U8) -> Lockstep(o)
say = |line, payload| { ..line, room: line.room.say(payload) }

# ------------------------------------------------------------ what arrives

# A recursion: with `fold`, the compiler can copy the lists of the line.
heard_all : Lockstep(o), List(Room.News), U64 -> Lockstep(o)
heard_all = |line, happened, i|
	match happened.get(i) {
		Ok(one) => {
			after = match one {
				Said({ seat, payload }) => spoken(line, seat, payload)
				Left(seat) => gone(line, seat)
				Again => said_again(line)
				# Only rooms with an owner have these.
				Came(_) => line
				Whispered(_) => line
			}
			heard_all(after, happened, i + 1)
		}
		Err(_) => line
	}

# A turn that the relay had already is there twice then, and all seats drop the second one.
said_again : Lockstep(o) -> Lockstep(o)
said_again = |line| {
	resent = line.mine.fold(line, |l, m| say(l, m.payload))
	split_on({ ..resent, seats: resent.seats.map(|s| { ..s, voted_at: no_stop }) }, True)
}

gone : Lockstep(o), U64 -> Lockstep(o)
gone = |line, i| if (is_in(seat_of(line, i))) with_seat({ ..line, room: line.room.drop(i) }, i, |s| { ..s, is: Gone }) else line

spoken : Lockstep(o), U64, List(U8) -> Lockstep(o)
spoken = |line, i, payload|
	if !is_in(seat_of(line, i)) {
		line
	} else if Split.is_message(payload) {
		split_heard(line, i, payload)
	} else {
		match Wire.said(payload) {
			Turn(t) => turned(line, i, t)
			GoOn(after) => if (after <= seat_of(line, i).heard) { ..line, go_on: line.go_on.max(after) } else line
			Drop({ seat, heard }) => voted(line, i, seat, heard)
			Nothing => line
		}
	}

# Whether the turn counts follows from the messages of the room alone, so all machines agree.
turned : Lockstep(o), U64, Wire.Turn -> Lockstep(o)
turned = |line, i, t| {
	whole = line.seats.fold(no_stop, |least, s| if (is_in(s)) least.min(s.heard) else least)
	if t.turn != seat_of(line, i).heard + 1 or t.turn > whole + Clock.most or t.ahead == 0 or t.ahead > Clock.most {
		return line
	}
	now = line.room.now()
	self = line.room.me()
	told = line.clock.heard({ from: i, me: self, ahead: t.ahead, times: t.times })
	# A step waits for this turn already: it is late.
	clock = if (line.asked.turn == t.turn) told.came(i, signed_ms(now, line.asked.at)) else told
	slots = line.slots.set(slot_at(t.turn, i), { came: now, pause: t.pause, orders: t.orders }) ?? []
	kept = with_seat({ ..line, clock, slots, mine: if (i == self) line.mine.drop_if(|m| m.turn <= t.turn) else line.mine }, i, |s| { ..s, heard: t.turn })
	match t.print {
		Print({ number, hash }) if number * line.conf.every <= (t.turn - 1) * line.conf.turn => compared(kept, number, hash)
		_ => kept
	}
}

voted : Lockstep(o), U64, U64, U64 -> Lockstep(o)
voted = |line, from, target, heard| {
	seat = seat_of(line, target)
	if from == target or !is_in(seat) or seat.heard != heard {
		line
	} else {
		others = seats_in(line).len() - 1
		before = if (seat.votes_at == heard) seat.votes else 0
		votes = before.bitwise_or((1.U8).shl_wrap(from.to_u8_wrap()))
		if (ones(votes) > others // 2) gone(line, target) else with_seat(line, target, |s| { ..s, votes, votes_at: heard })
	}
}

ones : U8 -> U64
ones = |n| if (n == 0) 0 else n.bitwise_and(1).to_u64() + ones(n.shr_zf_wrap(1))

# ------------------------------------------------------------ each frame

judged : Lockstep(o) -> Lockstep(o)
judged = |line| {
	looked = match line.split.number() {
		Ok(number) => split_on({ ..line, split: line.split.look({ seats: seats_in(line), prints: book_of(line, number), now: line.room.now() }) }, False)
		Err(_) => line
	}
	if (looked.room.role() == Net and looked.room.is_joined() and waited_ms(looked) >= patience_ms) vote_all(looked, 0) else looked
}

vote_all : Lockstep(o), U64 -> Lockstep(o)
vote_all = |line, i|
	if i == Relay.max_seats {
		line
	} else {
		s = seat_of(line, i)
		if is_in(s) and i != line.room.me() and s.heard < line.asked.turn and s.voted_at != s.heard {
			heard = s.heard
			vote_all(say(with_seat(line, i, |v| { ..v, voted_at: heard }), Wire.drop({ seat: i, heard })), i + 1)
		} else {
			vote_all(line, i + 1)
		}
	}

# ------------------------------------------------------------ the steps

work : Lockstep(o), Lockstep.Ask -> (Lockstep(o), Lockstep.Answer)
work = |line, ask|
	match ask {
		Ready(tick) => ready_for(line, tick)
		Begin(tick) => begins(line, tick)
		Printed(prints) => (printed(line, prints), Done)
		Take(seat) => taken(line, seat)
		Close => (if (line.room.role() == Shows) line else say_turns(line), Done)
	}

ready_for : Lockstep(o), U64 -> (Lockstep(o), Lockstep.Answer)
ready_for = |line0, tick| {
	if line0.room.stage() != Playing {
		return (line0, IsReady(False))
	}
	line = match line0.base {
		At(_) => line0
		Unset => { ..line0, base: At(tick - 1) }
	}
	turn = line.turn + 1
	if (tick - 1 - base_of(line)) % line.conf.turn != 0 {
		(line, IsReady(True))
	} else if is_paused(line) or line.hold {
		({ ..line, stands: line.turn }, IsReady(False))
	} else if turn > line.stop {
		ended = if (line.room.role() == Shows and line.split.is_none()) { ..line, room: line.room.over(Ended) } else line
		(ended, IsReady(False))
	} else {
		asked = if (line.asked.turn == turn) line else timed({ ..line, asked: { turn, at: line.room.now() } }, turn)
		(asked, IsReady(asked.seats.all(|s| !is_in(s) or s.heard >= turn)))
	}
}

base_of : Lockstep(o) -> U64
base_of = |line|
	match line.base {
		At(n) => n
		Unset => 0
	}

# How long the turns waited that are here already.
timed : Lockstep(o), U64 -> Lockstep(o)
timed = |line, turn| {
	{ slots, .. } = line
	now = line.room.now()
	clock = line.seats.fold_with_index(line.clock, |c, s, i| if (is_in(s) and s.heard >= turn) c.came(i, signed_ms((slots.get(slot_at(turn, i)) ?? no_slot).came, now)) else c)
	{ ..line, clock }
}

turn_begins : Game.World(w, ev, c), Game.Lens(w, Lockstep(o), Lockstep.Ask, Lockstep.Answer), Lockstep.Rules(w, ev, c, o), U64 -> Game.World(w, ev, c)
	where [o.MsgPack.Parseable(MsgPack.Err)]
turn_begins = |g, lens, rules, tick|
	match g.through(lens, Begin(tick), work) {
		(g1, WantPrints(prints)) => {
			filled = g1.read(|w| (rules.prints)(w, prints))
			(g2, _) = g1.through(lens, Printed(filled), work)
			orders_run(g2, lens, rules, 0)
		}
		(g1, Turn) => orders_run(g1, lens, rules, 0)
		(g1, _) => g1
	}

orders_run : Game.World(w, ev, c), Game.Lens(w, Lockstep(o), Lockstep.Ask, Lockstep.Answer), Lockstep.Rules(w, ev, c, o), U64 -> Game.World(w, ev, c)
	where [o.MsgPack.Parseable(MsgPack.Err)]
orders_run = |g, lens, rules, seat|
	if seat == Relay.max_seats {
		g.through(lens, Close, work).0
	} else {
		(g1, answer) = g.through(lens, Take(seat), work)
		g2 = match answer {
			Orders(bytes) => acted(g1, rules, seat, bytes, 0)
			Gone => (rules.act)(g1, seat, Left)
			_ => g1
		}
		orders_run(g2, lens, rules, seat + 1)
	}

# The orders of a seat, up to the first bytes that are none. All machines read the same bytes, so
# they stop at the same place.
acted : Game.World(w, ev, c), Lockstep.Rules(w, ev, c, o), U64, List(U8), U64 -> Game.World(w, ev, c)
	where [o.MsgPack.Parseable(MsgPack.Err)]
acted = |g, rules, seat, bytes, count|
	if bytes.is_empty() or count == max_order_count {
		g
	} else {
		match MsgPack.parse_prefix(bytes) {
			Ok({ value, rest }) if rest > 0 => acted((rules.act)(g, seat, Order(value)), rules, seat, bytes.drop_first(rest), count + 1)
			_ => g
		}
	}

begins : Lockstep(o), U64 -> (Lockstep(o), Lockstep.Answer)
begins = |line, tick| {
	steps = tick - 1 - base_of(line)
	if steps % line.conf.turn != 0 {
		return (line, Inside)
	}
	turn = line.turn + 1
	loaded = if (line.room.role() == Shows) shown({ ..line, turn }, turn) else { ..line, turn }
	pauses = if (line.room.role() == Net) pause_of(loaded, turn, 0) else Err(None)
	paused = match pauses {
		Ok(seat) => { ..loaded, paused: turn, paused_by: seat }
		Err(_) => loaded
	}
	if steps % line.conf.every == 0 {
		number = steps // line.conf.every
		i = number % books_kept
		# The first hashes make the books, so a line that does not play has none.
		books = if (paused.books.is_empty()) List.repeat({ number: no_stop, prints: Prints.with_capacity(0) }, books_kept) else paused.books
		match books.replace(i, { number, prints: Prints.with_capacity(0) }) {
			Ok({ list, prev }) => ({ ..paused, books: list }, WantPrints(prev.prints.clear()))
			Err(_) => (paused, Turn)
		}
	} else {
		(paused, Turn)
	}
}

pause_of : Lockstep(o), U64, U64 -> Try(U64, [None])
pause_of = |line, turn, seat|
	if seat == Relay.max_seats {
		Err(None)
	} else if (line.slots.get(slot_at(turn, seat)) ?? no_slot).pause and seat_of(line, seat).is != Out and seat_of(line, seat).heard >= turn {
		Ok(seat)
	} else {
		pause_of(line, turn, seat + 1)
	}

taken : Lockstep(o), U64 -> (Lockstep(o), Lockstep.Answer)
taken = |line, seat| {
	s = seat_of(line, seat)
	turn = line.turn
	if s.is == Out {
		(line, Done)
	} else if s.is == Gone and s.heard + 1 == turn {
		({ ..line, record: Record.left(line.record, turn - line.recorded, seat), recorded: turn }, Gone)
	} else if s.heard < turn {
		(line, Done)
	} else {
		{ slots, .. } = line
		match slots.replace(slot_at(turn, seat), no_slot) {
			Ok({ list, prev }) =>
				if prev.orders.is_empty() {
					({ ..line, slots: list }, Done)
				} else {
					({ ..line, slots: list, record: Record.orders(line.record, turn - line.recorded, seat, prev.orders), recorded: turn }, Orders(prev.orders))
				}
			Err(_) => (line, Done)
		}
	}
}

# ------------------------------------------------------------ what this seat says

# The turns up to `ahead` after the one that runs.
say_turns : Lockstep(o) -> Lockstep(o)
say_turns = |line| if (line.said < line.turn + line.clock.ahead() and line.room.stage() == Playing) say_turns(say_turn(line)) else line

say_turn : Lockstep(o) -> Lockstep(o)
say_turn = |line| {
	turn = line.said + 1
	self = line.room.me()
	is_net = line.room.role() == Net
	(clock, times) = if (is_net and is_report(line, turn)) line.clock.report({ turn, turn_ms: turn_ms(line), others: seats_in(line).drop_if(|i| i == self) }) else (line.clock, [])
	(orders, given) = packed(line.given, 0, [])
	payload = Wire.turn({ turn, ahead: clock.ahead(), pause: line.wants_pause, print: line.unsaid, times }).concat(orders)
	said = { ..line, clock, said: turn, given, wants_pause: False, unsaid: No }
	if (is_net) say({ ..said, mine: said.mine.append({ turn, payload }) }, payload) else spoken(said, self, payload)
}

# As many orders as fit into a turn, at least one, and the rest.
packed : List(List(U8)), U64, List(U8) -> (List(U8), List(List(U8)))
packed = |given, i, out|
	match given.get(i) {
		Ok(order) if i < max_order_count and (i == 0 or out.len() + order.len() <= max_orders) => packed(given, i + 1, out.concat(order))
		Ok(_) => (out, given.drop_first(i))
		Err(_) => (out, [])
	}

# ------------------------------------------------------------ hashes

printed : Lockstep(o), Prints -> Lockstep(o)
printed = |line, prints| {
	number = (line.turn - 1) * line.conf.turn // line.conf.every
	all = prints.parts()
	hashes = all.map(|p| p.hash.to_u16_wrap())
	wanted = line.shows.hashes
	named = if (line.recorded == 0) Record.parts(line.record, all.map(|p| p.name)) else line.record
	noted = {
		..line,
		books: line.books.set(number % books_kept, { number, prints }) ?? [],
		unsaid: Print({ number, hash: prints.total() }),
		record: Record.hashes(named, line.turn - line.recorded, hashes),
		recorded: line.turn,
	}
	if wanted.is_empty() or wanted == hashes {
		split_on(noted, False)
	} else {
		part = match all.map_with_index(|p, i| { p, i }).find_first(|{ p, i }| wanted.get(i) != Ok(p.hash.to_u16_wrap())) {
			Ok({ p, .. }) => p.name
			Err(_) => ""
		}
		{ ..noted, stop: line.turn, split: Split.report({ tick: tick_of(line, number), part, ids: [], seats: [] }) }
	}
}

# The step after which hash `number` was made.
tick_of : Lockstep(o), U64 -> U64
tick_of = |line, number| base_of(line) + number * line.conf.every

compared : Lockstep(o), U64, U32 -> Lockstep(o)
compared = |line, number, hash| {
	i = number % firsts_kept
	first = line.firsts.get(i) ?? { number: no_stop, hash: 0 }
	if first.number != number {
		if (first.number == no_stop or first.number < number) { ..line, firsts: line.firsts.set(i, { number, hash }) ?? [] } else line
	} else if first.hash == hash or !line.split.is_none() {
		line
	} else {
		# All seats see this message, and all can reach the last turn that one of them said.
		last = line.seats.fold(0.U64, |most, s| if (is_in(s)) most.max(s.heard) else most)
		split_on({ ..line, stop: last, split: Split.start({ number, tick: tick_of(line, number), now: line.room.now() }) }, False)
	}
}

book_of : Lockstep(o), U64 -> Prints
book_of = |line, number|
	match line.books.find_first(|b| b.number == number) {
		Ok({ prints, .. }) => prints
		Err(_) => Prints.with_capacity(0)
	}

# What this seat knows for the step of the search, once it has the hashes itself.
split_on : Lockstep(o), Bool -> Lockstep(o)
split_on = |line, again|
	match line.split.number() {
		Ok(number) if line.books.any(|b| b.number == number) => {
			(split, message) = line.split.say(book_of(line, number), { again: again })
			match message {
				Say(payload) => say({ ..line, split }, payload)
				No => line
			}
		}
		_ => line
	}

split_heard : Lockstep(o), U64, List(U8) -> Lockstep(o)
split_heard = |line, i, payload|
	match line.split.number() {
		Ok(number) => split_on({ ..line, split: line.split.hear({ from: i, payload, seats: seats_in(line), prints: book_of(line, number), now: line.room.now() }) }, False)
		Err(_) => line
	}

# ------------------------------------------------------------ a replay

# What the replay has for this turn goes into the slots, as from the relay.
shown : Lockstep(o), U64 -> Lockstep(o)
shown = |line, turn| {
	cleared = if (line.shows.at.turn < turn) { ..line, shows: { ..line.shows, hashes: [] } } else line
	(entry, at) = Record.next(line.shows.bytes, line.shows.at)
	next = |l| { ..l, shows: { ..l.shows, at } }
	if at.turn > turn {
		return cleared
	}
	match entry {
		Orders({ seat, orders }) => shown(next({ ..cleared, slots: cleared.slots.set(slot_at(turn, seat), { ..no_slot, orders }) ?? [] }), turn)
		Left(seat) => shown(next(with_seat(cleared, seat, |s| { ..s, is: Gone, heard: turn - 1 })), turn)
		Hashes(hashes) => shown({ ..cleared, shows: { ..cleared.shows, at, hashes } }, turn)
		Parts(_) => shown(next(cleared), turn)
		_ => cleared
	}
}
