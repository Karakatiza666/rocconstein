import core.Game
import core.Hash
import net.Reader
import net.Relay
import net.Room
import Cells
import Draft
import Row
import Seen
import Sheet

## A match that one machine runs. The player who made the room is its owner: only that machine runs the
## rules. The others send what their player does (a pad for each step) and get states, in which is only
## what their seat may see. Players join and leave while the match runs.
##
## `Snapshots` is the line of one player. It is a part of the world record, with the `Room` in it, and
## `Snapshots.phase` is the first phase of the game on all machines:
##
##     phases: [Snapshots.phase("line", at_line, { pad, write, read, act, shows, apply, mine, own }), ..]
##
## The other phases that hold rules run only where `is_owner` is True.
##
## The own figure moves at once: `own` runs a pad on this machine, and `act` runs the same pad on that of
## the owner. When a state comes, `mine` puts the figure where the owner has it, and `own` runs the pads
## again that the owner did not have by then. All other things are shown `behind_ms` late, between two
## states.
##
## A pad comes from another machine. Its numbers can have any value, so `act` checks them. How many pads
## a player can run is limited here: as many as the time of the owner has steps, and 250 ms more.
Snapshots :: {
	conf : Snapshots.Conf,
	room : Room,

	# The owner. `heard`: what `act` did not get yet.
	guests : List(Snapshots.Guest),
	heard : List([CameIn(U64), WentOut(U64)]),
	clock : U64,

	# The others. `play`: the time that the player sees, in ns of the steps of the owner. `pull`: how far
	# it has to move. `least`: the shortest time that a next state was there before its use, since `since`.
	number : U64,
	mine : List({ number : U64, cells : List(I32) }),
	states : List(Sheet),
	done : U64,
	is_fresh : Bool,
	play : I64,
	pull : I64,
	behind : I64,
	least : I64,
	since : U64,
	came_at : U64,
}.{

	## `rules`: a number for the rules and the build of the game. Machines with other numbers do not play
	## together. `step_ns`: that of the `Game.Spec`. `every`: the steps between two states, such as 3 of
	## 16.7 ms. `behind_ms`: how late the player sees the others, at least the time of two states. It grows
	## on a line that is not steady. `back_ms`: the oldest view of a player that `act` accepts. `most`: the
	## most bytes of the rows in one state, at most 12,000.
	Conf : { rules : U64, step_ns : U64, every : U64, behind_ms : U64, back_ms : U64, most : U64 }

	## What `act` gets. `Came`: a player is in the match, also each one at its start. `Pad`: what the
	## player did in one step. `ago`: the player saw the world as it was at the start of the step so many
	## steps before this one, at most `back_ms`. For the owner it is 0. `Left`: the seat is free.
	Said(p) : [Came(Room.Player), Pad({ pad : p, ago : U64 }), Left]

	## The code of the game for the phase.
	##
	## | Field | Where | What |
	## | --- | --- | --- |
	## | `pad` | each machine | what this player does in this step |
	## | `write`, `read` | each machine | a pad as numbers. The player's own machine reads it too, so both run the same pad |
	## | `act` | owner | what a seat did. The rules |
	## | `shows` | owner | what a seat may see. Nothing else goes to it |
	## | `apply` | the others | puts what the player sees into the world, once in each step |
	## | `mine` | the others | puts the own figure where the owner has it, from the newest state |
	## | `own` | the others | runs a pad for the own figure, as `act` does |
	Rules(w, i, ev, c, p) : {
		pad : w, i -> p,
		write : Row, p -> Row,
		read : Cells -> p,
		act : Game.World(w, ev, c), U64, Snapshots.Said(p) -> Game.World(w, ev, c),
		shows : w, U64, Draft -> Draft,
		apply : w, Seen -> w,
		mine : w, Seen -> w,
		own : w, p -> w,
	}

	## What the players see. `quiet_ms`: the time since the last state of the owner. `trip_ms`: from a pad
	## to the state that has it. `behind_ms`: how late the player sees the others.
	View : { stage : Room.Stage, me : U64, is_owner : Bool, seats : List(Room.SeatView), quiet_ms : U64, trip_ms : U64, behind_ms : U64 }

	Pending : { number : U64, seen : U64, cells : List(I32) }

	Guest : {
		is_in : Bool,
		# The pads that wait, the last one that came, the last one that ran, and the time that is left.
		queue : List(Snapshots.Pending),
		last : U64,
		done : U64,
		credit : U64,
		# The fewest pads that were left over, in so many steps.
		least : U64,
		steps : U64,
		# The states on their way, and the last one that the seat has.
		sent : List(Sheet),
		got : U64,
		draft : Draft,
		count : U64,
	}

	Ask : [Begin(U64), News, Draw({ seat : U64, tick : U64 }), Drawn({ seat : U64, draft : Draft }), Take({ seat : U64, tick : U64 }), Newest, Give(List(I32)), Look, Close]

	Answer : [Done, Owns({ draws : Bool }), Follows, Heard(List([CameIn(Room.Player), WentOut(U64)])), Draws(Draft), Pads(List(Snapshots.Pending)), Corrects({ seen : Seen, pads : List(List(I32)) }), Shows(Seen)]

	# ------------------------------------------------ before the match

	new : Snapshots.Conf -> Snapshots
	new = |conf| {
		if conf.step_ns == 0 or conf.every == 0 or conf.most > 12000 {
			crash "Snapshots.new: `step_ns` and `every` must be above 0, and `most` at most 12000"
		}
		fresh(conf, Room.with_owner({ rules: Hash.start.u64(conf.rules).u64(conf.step_ns).u64(conf.every).u8(Relay.hosted_contract).done() }))
	}

	## The room in the line, for the lobby and for the host.
	at_room : Game.Lens(Snapshots, Room, b, c)
	at_room = |line, b, f| {
		(a, c) = f(line.room, b)
		({ ..line, room: a }, c)
	}

	room : Snapshots -> Room
	room = |line| line.room

	over_room : Snapshots, (Room -> Room) -> Snapshots
	over_room = |line, f| { ..line, room: f(line.room) }

	## The line for the world of the match, once `room().started()` gives the start. The world begins with
	## no player: `act` gets `Came` for each.
	begin : Snapshots -> Snapshots
	begin = |line| {
		began = fresh(line.conf, line.room.plays())
		if (began.room.is_owner()) began.room.players().fold(began, |l, p| came(l, p.seat)) else began
	}

	# ------------------------------------------------ in the match

	## Whether this machine runs the rules.
	is_owner : Snapshots -> Bool
	is_owner = |line| line.room.is_owner()

	look : Snapshots -> Snapshots.View
	look = |line| {
		owns = line.room.is_owner()
		follows = line.room.stage() == Playing and !owns
		{
			stage: line.room.stage(),
			me: line.room.me(),
			is_owner: owns,
			seats: line.room.look(),
			quiet_ms: if (follows) ms_between(line.came_at, line.room.now()) else 0,
			trip_ms: if (follows and line.number > line.done) (line.number - line.done) * line.conf.step_ns // 1000000 else 0,
			behind_ms: if (follows) (line.behind // 1000000).to_u64_wrap() else 0,
		}
	}

	## A number that changes when `look` changes in a way that a player sees at once. A time counts in
	## whole seconds. For a `Game.hud`, so that the page is made again.
	news : Snapshots -> U64
	news = |line| {
		stage_number = match line.room.stage() {
			Off => 0
			Joining => 1
			Lobby => 2
			Started => 3
			Playing => 4
			Over(_) => 5
		}
		line.room.look().fold(
			Hash.start.u64(stage_number).u64(line.look().quiet_ms // 1000),
			|h, v| {
				state = match v.state {
					Here => 1
					Gone => 2
					Away(ms) => 3 + ms // 1000
				}
				h.u64(v.seat).u64(state).u32(v.pick).bool(v.ready).bool(v.same_rules).str(v.name)
			},
		).done()
	}

	# ------------------------------------------------ for the host and for tests

	## Once in each frame, before its steps, with the time of the frame.
	frame : Snapshots, U64 -> Snapshots
	frame = |line, now| {
		{ room: before, .. } = line
		(after, happened) = before.hear(now)
		gap = if (line.clock == 0 or now < line.clock) 0 else now - line.clock
		guests = line.guests.map(|g| if (g.is_in) { ..g, credit: (g.credit + gap).min(credit_ns) } else g)
		heard_all({ ..line, room: after, guests, clock: now }, happened, 0)
	}

	## The phase of the pads and the states. It must be the first one of the step: a state is the world
	## between two steps.
	phase : Str, Game.Lens(w, Snapshots, Snapshots.Ask, Snapshots.Answer), Snapshots.Rules(w, i, ev, c, p) -> Game.Phase(w, i, ev, c, x)
	phase = |name, lens, rules|
		Game.custom({
			name,
			turn: |w, x| (w, x),
			ready: |w, x, _| {
				(w1, answer) = lens(w, Close, |line, _| (line, if (line.room.stage() == Playing) Follows else Done))
				is_playing = match answer {
					Follows => True
					_ => False
				}
				(w1, x, is_playing)
			},
			run: |g, x, c|
				match g.through(lens, Begin(c.tick), work) {
					(g1, Owns({ draws: draws_now })) => (owner_step(g1, lens, rules, c, draws_now), x)
					(g1, Follows) => (other_step(g1, lens, rules, c), x)
					(g1, _) => (g1, x)
				},
		})
}

# ------------------------------------------------------------ constants

# The states that the owner keeps for each seat until the seat says that it has them. After more, the seat
# gets a whole state. A seat keeps more than the owner, so that it has each state that the owner builds on.
sent_kept : U64
sent_kept = 24

states_kept : U64
states_kept = 32

# The pads in one message. Those of the last messages are in it again, because a word can be lost.
pads_in_word : U64
pads_in_word = 12

# The pads that wait for their step at the owner.
queue_most : U64
queue_most = 30

# The steps after which the pads that were always left over run at once.
spare_steps : U64
spare_steps = 30

# The pads that a player keeps to run them again: 2 s.
mine_most : U64
mine_most = 120

# The time that a seat can have ahead, for pads that come late and together.
credit_ns : U64
credit_ns = 250_000_000

behind_most : I64
behind_most = 500_000_000

# Beyond this difference the time that the player sees jumps.
pull_most : I64
pull_most = 500_000_000

# After so long without a late state the player sees the others one step sooner.
calm_ns : U64
calm_ns = 1_000_000_000

no_least : I64
no_least = 0x7FFF_FFFF_FFFF

no_guest : Snapshots.Guest
no_guest = { is_in: False, queue: [], last: 0, done: 0, credit: 0, least: queue_most, steps: 0, sent: [], got: 0, draft: Draft.new({ salt: 0 }), count: 0 }

# ------------------------------------------------------------ small parts

fresh : Snapshots.Conf, Room -> Snapshots
fresh = |conf, own_room| {
	conf,
	room: own_room,
	guests: List.repeat(no_guest, Relay.max_hosted),
	heard: [],
	clock: 0,
	number: 0,
	mine: [],
	states: [],
	done: 0,
	is_fresh: False,
	play: 0,
	pull: 0,
	behind: conf.behind_ms.to_i64_wrap() * 1000000,
	least: no_least,
	since: 0,
	came_at: own_room.now(),
}

guest_of : Snapshots, U64 -> Snapshots.Guest
guest_of = |line, seat| line.guests.get(seat) ?? no_guest

with_guest : Snapshots, U64, Snapshots.Guest -> Snapshots
with_guest = |line, seat, guest| { ..line, guests: line.guests.set(seat, guest) ?? [] }

ms_between : U64, U64 -> U64
ms_between = |from, to| if (to > from) (to - from) // 1000000 else 0

# ------------------------------------------------------------ what arrives

came : Snapshots, U64 -> Snapshots
came = |line, seat|
	if guest_of(line, seat).is_in {
		line
	} else {
		draft = Draft.new({ salt: line.room.secret() })
		with_guest({ ..line, heard: line.heard.append(CameIn(seat)) }, seat, { ..no_guest, is_in: True, credit: credit_ns, draft })
	}

# A recursion: with `fold`, the compiler can copy the lists of the line.
heard_all : Snapshots, List(Room.News), U64 -> Snapshots
heard_all = |line, happened, i|
	match happened.get(i) {
		Ok(one) => {
			after = match one {
				Came(seat) if line.is_owner() => came(line, seat)
				Left(seat) if line.is_owner() and guest_of(line, seat).is_in => with_guest({ ..line, heard: line.heard.append(WentOut(seat)) }, seat, no_guest)
				Whispered({ seat, payload }) => if (line.is_owner()) pads_heard(line, seat, payload) else state_heard(line, payload)
				_ => line
			}
			heard_all(after, happened, i + 1)
		}
		Err(_) => line
	}

# ---- words
#
# | First byte | Bytes. `n` is the number of `Reader.number` |
# | --- | --- |
# | 16 state, from the owner | n step, n steps since the state that it builds on (0: none), n the last pad that ran, count of the tables, the sheet |
# | 17 pads, to the owner | n number of the last pad, n the last state, count of the pads, numbers in a pad, the pads (`Sheet.put_row`, each against the one before) |
#
# The first number of a pad is the step that the player saw, less the number of the pad.

put_state : { step : U64, since : U64, done : U64, tables : U64, bytes : List(U8) } -> List(U8)
put_state = |s| Reader.put_number(Reader.put_number(Reader.put_number([16], s.step), if (s.since == 0) 0 else s.step - s.since), s.done).append(s.tables.to_u8_wrap()).concat(s.bytes)

state_heard : Snapshots, List(U8) -> Snapshots
state_heard = |line, payload| {
	(kind, r0) = Reader.of(payload).u8()
	(step, r1) = r0.number()
	(back, r2) = r1.number()
	(done, r3) = r2.number()
	(count, r4) = r3.u8()
	newest = (line.states.last() ?? Sheet.none).at_step()
	since = if (back == 0) Ok(Sheet.none) else if (back <= step) line.states.find_first(|s| s.at_step() == step - back) else Err(NotFound)
	if kind != 16 or r4.bad or step <= newest or done > line.number {
		line
	} else {
		match since {
			Ok(old) =>
				match Sheet.read({ since: old, step, count: count.to_u64() }, r4) {
					Ok(sheet) => {
						states = if (line.states.len() >= states_kept) line.states.drop_first(1) else line.states
						timed({ ..line, states: states.append(sheet), done: line.done.max(done), is_fresh: True }, step, newest)
					}
					Err(Bad) => line
				}
			Err(_) => line
		}
	}
}

put_pads : { got : U64, pads : List({ number : U64, cells : List(I32) }) } -> List(U8)
put_pads = |{ got, pads }| {
	last = pads.last() ?? { number: 0, cells: [] }
	head = Reader.put_number(Reader.put_number([17], last.number), got).append(pads.len().to_u8_wrap()).append(last.cells.len().to_u8_wrap())
	pads.fold({ out: head, before: [] }, |acc, p| { out: Sheet.put_row(acc.out, acc.before, p.cells), before: p.cells }).out
}

pads_heard : Snapshots, U64, List(U8) -> Snapshots
pads_heard = |line, seat, payload| {
	guest = guest_of(line, seat)
	(kind, r0) = Reader.of(payload).u8()
	(last, r1) = r0.number()
	(got, r2) = r1.number()
	(count, r3) = r2.u8()
	(width, r4) = r3.u8()
	if kind != 17 or r4.bad or count.to_u64() > pads_in_word or width.to_u64() > Sheet.max_width or last < count.to_u64() or !guest.is_in {
		return line
	}
	first = last + 1 - count.to_u64()
	read = List.repeat({}, count.to_u64()).fold_with_index(
		{ reader: r4, before: [], pads: [] },
		|acc, _, i| {
			(cells, reader) = Sheet.take_row(acc.reader, acc.before, width.to_u64())
			number = first + i
			seen = (cells.first() ?? 0).plus_wrap(number.to_i32_wrap()).to_u32_wrap().to_u64()
			{ reader, before: cells, pads: acc.pads.append({ number, seen, cells: cells.drop_first(1) }) }
		},
	)
	if read.reader.bad or read.reader.left() > 0 {
		return line
	}
	all = guest.queue.concat(read.pads.keep_if(|p| p.number > guest.last))
	queue = if (all.len() > queue_most) all.drop_first(all.len() - queue_most) else all
	# Only a state that was sent counts, and never an older one than before.
	knows = got > guest.got and guest.sent.any(|s| s.at_step() == got)
	(sent, has) = if (knows) (guest.sent.drop_if(|s| s.at_step() < got), got) else (guest.sent, guest.got)
	with_guest(line, seat, { ..guest, queue, last: guest.last.max(last), sent, got: has })
}

# ------------------------------------------------------------ the time that the player sees

# A state came, and the player should see the time `behind` before it. `newest`: the state before it.
timed : Snapshots, U64, U64 -> Snapshots
timed = |line, step, newest| {
	ns = |n| n.to_i64_wrap() * line.conf.step_ns.to_i64_wrap()
	now = line.room.now()
	wanted = ns(step) - line.behind
	pull = wanted - line.play
	if newest == 0 or pull.abs() > pull_most {
		{ ..line, play: wanted, pull: 0, least: no_least, since: now, came_at: now }
	} else {
		# What was left to show when this state came.
		spare = ns(newest) - line.play
		least = line.least.min(spare)
		one = line.conf.step_ns.to_i64_wrap()
		if spare < 0 {
			# One lost packet must not make the view late for long, so it grows by one step for each late state.
			behind = (line.behind + one).min(behind_most)
			{ ..line, behind, pull: ns(step) - behind - line.play, least: no_least, since: now, came_at: now }
		} else if now > line.since + calm_ns {
			floor = line.conf.behind_ms.to_i64_wrap() * 1000000
			less = if (least > 2 * one) one else 0
			behind = (line.behind - less).max(floor.min(line.behind))
			{ ..line, behind, pull: ns(step) - behind - line.play, least: no_least, since: now, came_at: now }
		} else {
			{ ..line, pull, least, came_at: now }
		}
	}
}

# One step of the time that the player sees. It runs a little faster or slower, by at most a half.
played : Snapshots -> Snapshots
played = |line| {
	one = line.conf.step_ns.to_i64_wrap()
	more = (line.pull // 24).max(-(one // 2)).min(one // 2)
	{ ..line, play: line.play + one + more, pull: line.pull - more }
}

seen_now : Snapshots -> Seen
seen_now = |line| {
	ns = |s| s.at_step().to_i64_wrap() * line.conf.step_ns.to_i64_wrap()
	n = line.states.len()
	var $i = n
	while $i > 1 and ns(line.states.get($i - 1) ?? Sheet.none) > line.play {
		$i = $i - 1
	}
	now = line.states.get(if ($i == 0) 0 else $i - 1) ?? Sheet.none
	match line.states.get($i) {
		Ok(next) if $i > 0 => {
			gap = ns(next) - ns(now)
			alpha = (line.play - ns(now)).to_f32() / gap.max(1).to_f32()
			Seen.between({ now, next, alpha: alpha.max(0).min(1) })
		}
		_ => Seen.at(now)
	}
}

# The step of the owner that the player saw when they made the pad, for `Pad.ago`.
seen_step : Snapshots -> U64
seen_step = |line| {
	newest = (line.states.last() ?? Sheet.none).at_step()
	if (line.play <= 0) 0 else ((line.play.to_u64_wrap() + line.conf.step_ns // 2) // line.conf.step_ns).min(newest)
}

# ------------------------------------------------------------ the steps

work : Snapshots, Snapshots.Ask -> (Snapshots, Snapshots.Answer)
work = |line, ask|
	match ask {
		Begin(tick) => if (line.is_owner()) (line, Owns({ draws: tick % line.conf.every == 0 })) else (line, Follows)
		News => news_taken(line)
		Draw({ seat, tick }) => draws(line, seat, tick)
		Drawn({ seat, draft }) => (sends(line, seat, draft), Done)
		Take({ seat, tick }) => taken(line, seat, tick)
		Newest =>
			match line.states.last() {
				Ok(sheet) if line.is_fresh => {
					mine = line.mine.drop_if(|m| m.number <= line.done)
					({ ..line, mine, is_fresh: False }, Corrects({ seen: Seen.at(sheet), pads: mine.map(|m| m.cells.drop_first(1)) }))
				}
				_ => (line, Done)
			}
		Give(cells) => {
			number = line.number + 1
			seen = seen_step(line).to_i32_wrap().minus_wrap(number.to_i32_wrap())
			kept = if (line.mine.len() >= mine_most) line.mine.drop_first(1) else line.mine
			({ ..line, number, mine: kept.append({ number, cells: [seen].concat(cells) }) }, Done)
		}
		Look => {
			after = played(line)
			(after, Shows(seen_now(after)))
		}
		Close => (if (line.number % line.conf.every == 0) says_pads(line) else line, Done)
	}

says_pads : Snapshots -> Snapshots
says_pads = |line| {
	got = (line.states.last() ?? Sheet.none).at_step()
	{ ..line, room: line.room.whisper(0, put_pads({ got, pads: line.mine.take_last(pads_in_word) })) }
}

news_taken : Snapshots -> (Snapshots, Snapshots.Answer)
news_taken = |line| {
	players = line.room.players()
	told = line.heard.fold(
		[],
		|out, one|
			match one {
				CameIn(seat) =>
					match players.find_first(|p| p.seat == seat) {
						Ok(player) => out.append(CameIn(player))
						Err(_) => out
					}
				WentOut(seat) => out.append(WentOut(seat))
			},
	)
	({ ..line, heard: [] }, Heard(told))
}

draws : Snapshots, U64, U64 -> (Snapshots, Snapshots.Answer)
draws = |line, seat, tick| {
	guest = guest_of(line, seat)
	if !guest.is_in or seat == line.room.me() or !line.room.is_there(seat) {
		(line, Done)
	} else {
		(line, Draws(guest.draft.begin(tick)))
	}
}

sends : Snapshots, U64, Draft -> Snapshots
sends = |line, seat, draft| {
	guest = guest_of(line, seat)
	new = draft.sheet()
	since = guest.sent.find_first(|s| s.at_step() == guest.got) ?? Sheet.none
	{ bytes, has } = Sheet.write({ since, new, most: line.conf.most, turn: guest.count })
	word = put_state({ step: new.at_step(), since: since.at_step(), done: guest.done, tables: new.table_count(), bytes })
	kept = if (guest.sent.len() >= sent_kept) guest.sent.drop_first(1) else guest.sent
	with_guest({ ..line, room: line.room.whisper(seat, word) }, seat, { ..guest, draft, sent: kept.append(has), count: guest.count + 1 })
}

# The pads of a seat for this step: one, or more when many wait, and none beyond the time of the owner.
taken : Snapshots, U64, U64 -> (Snapshots, Snapshots.Answer)
taken = |line, seat, tick| {
	guest = guest_of(line, seat)
	step_ns = line.conf.step_ns
	waits = guest.queue.len()
	# Pads that were left over in each step for a while only make the figure late.
	is_time = guest.steps >= spare_steps
	extra = if (is_time) guest.least.min(waits // 2) else if (waits > queue_most // 2) 1 else 0
	n = waits.min(1 + extra).min(guest.credit // step_ns)
	(least, steps) = if (is_time) (queue_most, 0) else (guest.least.min(waits - n), guest.steps + 1)
	if n == 0 {
		(with_guest(line, seat, { ..guest, least, steps }), Done)
	} else {
		oldest = (line.conf.back_ms * 1000000 + step_ns // 2) // step_ns
		pads = guest.queue.take_first(n).map(|p| { ..p, seen: (if (tick > p.seen) tick - p.seen else 0).min(oldest) })
		done = (pads.last() ?? { number: 0, seen: 0, cells: [] }).number
		(with_guest(line, seat, { ..guest, queue: guest.queue.drop_first(n), done, credit: guest.credit - n * step_ns, least, steps }), Pads(pads))
	}
}

owner_step : Game.World(w, ev, c), Game.Lens(w, Snapshots, Snapshots.Ask, Snapshots.Answer), Snapshots.Rules(w, i, ev, c, p), Game.Ctx(i), Bool -> Game.World(w, ev, c)
owner_step = |g, lens, rules, c, draws_now| {
	drawn = if (draws_now) draw_seats(g, lens, rules, c.tick, 1) else g
	told = match drawn.through(lens, News, work) {
		(g1, Heard(all)) => tell(g1, rules, all, 0)
		(g1, _) => g1
	}
	pad = told.read(|w| (rules.pad)(w, c.input))
	acted = (rules.act)(told, 0, Pad({ pad: same_pad(rules, pad), ago: 0 }))
	seats_act(acted, lens, rules, c.tick, 1)
}

# The pad as the owner reads it, so that each machine runs the same one.
same_pad : Snapshots.Rules(w, i, ev, c, p), p -> p
same_pad = |rules, pad| (rules.read)(Cells.of((rules.write)(Row.empty, pad).done()))

tell : Game.World(w, ev, c), Snapshots.Rules(w, i, ev, c, p), List([CameIn(Room.Player), WentOut(U64)]), U64 -> Game.World(w, ev, c)
tell = |g, rules, all, i|
	match all.get(i) {
		Ok(CameIn(player)) => tell((rules.act)(g, player.seat, Came(player)), rules, all, i + 1)
		Ok(WentOut(seat)) => tell((rules.act)(g, seat, Left), rules, all, i + 1)
		Err(_) => g
	}

draw_seats : Game.World(w, ev, c), Game.Lens(w, Snapshots, Snapshots.Ask, Snapshots.Answer), Snapshots.Rules(w, i, ev, c, p), U64, U64 -> Game.World(w, ev, c)
draw_seats = |g, lens, rules, tick, seat|
	if seat == Relay.max_hosted {
		g
	} else {
		match g.through(lens, Draw({ seat, tick }), work) {
			(g1, Draws(draft)) => {
				full = g1.read(|w| (rules.shows)(w, seat, draft))
				draw_seats(g1.through(lens, Drawn({ seat, draft: full }), work).0, lens, rules, tick, seat + 1)
			}
			(g1, _) => draw_seats(g1, lens, rules, tick, seat + 1)
		}
	}

seats_act : Game.World(w, ev, c), Game.Lens(w, Snapshots, Snapshots.Ask, Snapshots.Answer), Snapshots.Rules(w, i, ev, c, p), U64, U64 -> Game.World(w, ev, c)
seats_act = |g, lens, rules, tick, seat|
	if seat == Relay.max_hosted {
		g
	} else {
		match g.through(lens, Take({ seat, tick }), work) {
			(g1, Pads(pads)) => seats_act(pads_act(g1, rules, seat, pads, 0), lens, rules, tick, seat + 1)
			(g1, _) => seats_act(g1, lens, rules, tick, seat + 1)
		}
	}

pads_act : Game.World(w, ev, c), Snapshots.Rules(w, i, ev, c, p), U64, List(Snapshots.Pending), U64 -> Game.World(w, ev, c)
pads_act = |g, rules, seat, pads, i|
	match pads.get(i) {
		Ok(p) => pads_act((rules.act)(g, seat, Pad({ pad: (rules.read)(Cells.of(p.cells)), ago: p.seen })), rules, seat, pads, i + 1)
		Err(_) => g
	}

other_step : Game.World(w, ev, c), Game.Lens(w, Snapshots, Snapshots.Ask, Snapshots.Answer), Snapshots.Rules(w, i, ev, c, p), Game.Ctx(i) -> Game.World(w, ev, c)
other_step = |g, lens, rules, c| {
	right = match g.through(lens, Newest, work) {
		(g1, Corrects({ seen, pads })) => {
			put = g1.edit(|w| (rules.mine)(w, seen))
			pads.fold(put, |g2, cells| g2.edit(|w| (rules.own)(w, (rules.read)(Cells.of(cells)))))
		}
		(g1, _) => g1
	}
	cells = right.read(|w| (rules.write)(Row.empty, (rules.pad)(w, c.input)).done())
	(given, _) = right.through(lens, Give(cells), work)
	moved = given.edit(|w| (rules.own)(w, (rules.read)(Cells.of(cells))))
	shown = match moved.through(lens, Look, work) {
		(g1, Shows(seen)) => g1.edit(|w| (rules.apply)(w, seen))
		(g1, _) => g1
	}
	shown.through(lens, Close, work).0
}
