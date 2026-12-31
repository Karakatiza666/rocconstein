import core.Game
import core.Hash
import flock.Herd
import lockstep.Lockstep
import lockstep.Wire
import msgpack.MsgPack
import Match

## The matches that the tests of this folder play.
Checks := [].{}

# Both worlds have enough hashes in common, and all are equal.
same : Match, U64, U64 -> Bool
same = |m, a, b| {
	{ both, unequal } = m.compare(a, b)
	both > 8 and unequal == []
}

state_of : Match, U64, U64 -> [Here, Late(U64), Away(U64), Gone, NoSeat]
state_of = |m, i, seat|
	match m.line(i).look().seats.find_first(|s| s.seat == seat) {
		Ok({ state: Here, .. }) => Here
		Ok({ state: Late(ms), .. }) => Late(ms)
		Ok({ state: Away(ms), .. }) => Away(ms)
		Ok({ state: Gone, .. }) => Gone
		Err(_) => NoSeat
	}

# Two machines on a good line play, and their worlds stay the same.
expect {
	m = Match.new(2, Match.clean).begin().run(5000)
	{ both, unequal } = m.compare(0, 1)
	both > 8 and unequal == [] and m.world(0).orders > 5 and m.tick(0) > 90
}

# Three machines on a bad line: 200 ms from one to another, jitter and lost packets. The match runs at
# nearly its full speed and stays the same.
expect {
	m = Match.new(3, Match.rough(5)).begin().run(20000)
	one = m.compare(0, 1)
	two = m.compare(0, 2)
	one.both > 40 and one.unequal == [] and two.unequal == [] and m.tick(0) > 300 and m.world(0).orders > 20
}

# One sheep that is a little off on one machine: the match stops within 20 steps and a turn, and both
# machines name the store and the sheep.
expect {
	m = Match.new(2, Match.clean).begin().run(3000)
	at = m.tick(1)
	bad = m.with(1, |a| { ..a, game: Game.between(a.game, |g| g.over(Herd.at_sheep, |s| s.each({}, |one, _| if (one.seat == 1 and one.number == 3) { ..one, x: one.x + 0.001 } else one))) })
	after = bad.run(4000)
	report = |i|
		match after.line(i).look().split {
			Found(r) => Ok(r)
			_ => Err(None)
		}
	stopped = after.tick(0) == after.tick(1) and after.tick(0) <= at + 40
	match (report(0), report(1)) {
		(Ok(a), Ok(b)) => stopped and a == b and a.part == "sheep" and a.ids.len() > 0 and a.tick >= at and a.tick <= at + 20 and a.seats.len() == 2
		_ => False
	}
}

# A replay gives the hashes of the match, to its end.
expect {
	m = Match.new(2, Match.clean).begin().run(6000)
	bytes = m.line(0).replay_bytes()
	match Herd.line({}).replay(bytes) {
		Err(_) => False
		Ok(line) => {
			shown = Match.watch(200, line, 8000)
			look = shown.line(0).look()
			{ both, unequal } = Match.compare({ ..shown, machines: shown.machines.concat(m.machines) }, 0, 1)
			look.stage == Over(Ended) and look.split == Same and both > 8 and unequal == []
		}
	}
}

# A line that is lost for 10 s: the others see it and wait. After it is back the match goes on, and
# no order is lost or runs twice.
expect {
	cut = Match.few(2, Match.rough(3)).begin().run(4000).cut(1).run(10000)
	waits = match state_of(cut, 0, 1) {
		Late(ms) => ms > 5000 and ms < 10000
		_ => False
	}
	stood = cut.tick(0)
	calm = |m, i| m.with(i, |a| { ..a, is_busy: False })
	m = calm(calm(cut.join(1).run(6000), 0), 1).run(1000)
	waits and m.tick(0) > stood + 80 and same(m, 0, 1) and m.world(0).orders == m.world(1).orders and state_of(m, 0, 1) == Here
}

# A seat that leaves: its sheep walk on their own, on each machine from the same step.
expect {
	m = Match.few(3, Match.rough(4)).begin().run(3000).edit(1, |l| l.over_room(|r| r.leave())).run(5000)
	replayed = match Herd.line({}).replay(m.line(0).replay_bytes()) {
		Ok(line) => {
			shown = Match.watch(24, line, 9000)
			same({ ..shown, machines: shown.machines.concat(m.machines) }, 0, 1) and shown.world(0).left == 2
		}
		Err(_) => False
	}
	replayed and same(m, 0, 2) and m.world(0).left == 2 and m.world(2).left == 2 and state_of(m, 0, 1) == Gone and m.line(1).look().stage == Over(Quit) and m.tick(0) > 100
}

# A line that does not come back: after 30 s the relay says that the seat left, and the match goes on.
expect {
	m = Match.few(2, Match.clean).begin().run(2000).cut(1).run(34000)
	m.world(0).left == 2 and m.tick(0) > 80 and state_of(m, 0, 1) == Gone
}

# A machine that sleeps while its line stands: the others vote it out after 30 s and go on. It learns
# that when it wakes.
expect {
	m = Match.few(3, Match.clean).begin().run(2000).with(2, |a| { ..a, sleeps: True }).run(20000)
	stood = m.tick(0)
	later = m.run(14000)
	woken = later.with(2, |a| { ..a, sleeps: False }).run(500)
	later.tick(0) > stood + 20 and same(later, 0, 1) and later.world(1).left == 4 and woken.line(2).look().stage == Over(Dropped)
}

# One seat alone does not vote another out: with 3 seats it takes two votes.
expect {
	m = Match.few(3, Match.clean).begin().run(2000).with(2, |a| { ..a, sleeps: True }).run(3000)
	heard = m.tick(0)
	forged = List.repeat({}, 40).fold_with_index(m, |acc, _, i| acc.inject(0, Wire.drop({ seat: 2, heard: heard + i }))).run(1000)
	forged.world(0).left == 0 and forged.world(1).left == 0
}

# A pause of one player stops all in the same step, and another player ends it.
expect {
	held = Match.few(2, Match.rough(6)).begin().run(3000).edit(1, |l| l.pause(True)).run(2000)
	at = held.tick(0)
	is_held = |i| held.line(i).look().pause == PausedBy(1)
	still = held.run(3000)
	m = still.edit(0, |l| l.pause(False)).run(4000)
	is_held(0) and is_held(1) and held.tick(1) == at and still.tick(0) == at and still.tick(1) == at and m.tick(0) > at + 40 and m.line(1).look().pause == Runs and same(m, 0, 1)
}

# Against the computer: speed 3 gives 3 times the steps, a pause gives none, an order runs in the next
# turn, and the replay has the same hashes.
expect {
	m1 = Match.solo(24).run(3000)
	m3 = m1.edit(0, |l| l.at_speed(300)).run(3000)
	held = m3.edit(0, |l| l.pause(True)).run(1000)
	(one, three) = (m1.tick(0), m3.tick(0) - m1.tick(0))
	bytes = held.line(0).replay_bytes()
	match Herd.line({}).replay(bytes) {
		Err(_) => False
		Ok(line) => {
			shown = Match.watch(24, line, 13000)
			one >= 57 and one <= 61 and three >= 170 and three <= 182 and held.tick(0) <= m3.tick(0) + 1 and held.line(0).look().pause == Held and m3.world(0).orders > 3
				and same({ ..shown, machines: shown.machines.concat(held.machines) }, 0, 1)
		}
	}
}

# A jump in a replay runs many steps in a frame and gives the same world as the match.
expect {
	m = Match.few(2, Match.clean).begin().run(20000)
	match Herd.line({}).replay(m.line(0).replay_bytes()) {
		Err(_) => False
		Ok(line) => {
			begun = Match.watch(24, line, 100)
			jumps = begun.edit(0, |l| l.jump(150)).run(400)
			at = jumps.tick(0)
			end = jumps.run(3000)
			at >= 150 and at <= 170 and !(jumps.line(0).is_jumping()) and same({ ..end, machines: end.machines.concat(m.machines) }, 0, 1)
		}
	}
}

# A replay with one byte of an order changed stops at the first hash that differs, or is refused.
# None of them crashes.
expect {
	m = Match.few(2, Match.clean).begin().run(4000)
	bytes = m.line(0).replay_bytes()
	List.repeat({}, 24).map_with_index(|_, i| (i * 7919 + 13) % bytes.len()).all(
		|at| {
			bad = bytes.update(at, |b| b.bitwise_xor(0x11)) ?? []
			match Herd.line({}).replay(bad) {
				Err(_) => True
				Ok(line) => Match.watch(24, line, 300).tick(0) > 0
			}
		},
	)
}

# A seat that says anything at all: no crash, the others stay the same, and its own match goes on.
expect {
	start = Match.few(3, Match.clean).begin().run(1000)
	noise = |m, i| {
		h = Hash.start.u64(i).done()
		kind = [3.U8, 16, 17, 18, 16, 200].get(h % 6) ?? 0
		body = List.repeat({}, h // 8 % 40).map_with_index(|_, k| (Hash.start.u64(i).u64(k).done() % (if (h // 1024 % 2 == 0) 8 else 256)).to_u8_wrap())
		m.inject(2, [kind].concat(body)).run(10)
	}
	m = List.repeat({}, 400).fold_with_index(start, |acc, _, i| noise(acc, i)).run(3000)
	same(m, 0, 1) and m.tick(0) > 80
}

# Orders that no rule allows do nothing on any machine: a place that is no number, and too many.
expect {
	m = Match.solo(24)
	nan = 0.F32 / 0
	given = m.edit(0, |l| l.give(Go({ first: 0, count: 0xFFFF_FFFF, x: nan, y: 1 })) ?? l).with(0, |a| { ..a, is_busy: False }).run(2000)
	given.world(0).orders == 0 and given.tick(0) > 30
}

# The first seat cannot start a match with a machine of other rules.
expect {
	other = Lockstep.new({ rules: 2, step_ns: Herd.step_ns, turn: 2, every: 20 })
	m = Match.few(1, Match.clean)
	both = other.over_room(|r| r.enter({ room: "meadow", how: Make(2) }, { name: "a", ready: True, pick: 0 }))
	both.room().rules() != m.line(0).room().rules() and (
		match Herd.line({}).replay(Match.solo(24).run(500).line(0).replay_bytes()) {
			Ok(_) => True
			Err(_) => False
		}
	) and other.replay(Match.solo(24).run(500).line(0).replay_bytes()).is_err()
}

# The line is gone for good: this player goes on alone, with its orders, and the others are gone.
expect {
	m = Match.few(2, Match.clean).begin().run(2000).cut(0).run(3000)
	stood = m.tick(0)
	alone = m.edit(0, |l| l.over_room(|r| r.give_up()).go_alone()).run(3000)
	alone.tick(0) > stood + 50 and alone.world(0).left == 2 and alone.line(0).room().role() == Alone
}

# A seat that says 80 turns at once: at most 40 of them count, because a machine keeps 64 turns. The
# match then waits for that seat.
expect {
	m = Match.few(2, Match.clean).begin().with(0, |a| { ..a, is_busy: False }).with(1, |a| { ..a, is_busy: False, sleeps: True }).run(2000)
	from = m.tick(0)
	order : Herd.Order
	order = Go({ first: 0, count: 1, x: 5, y: 5 })
	turn = |n| Wire.turn({ turn: n, ahead: 3, pause: False, print: No, times: [] }).concat(MsgPack.encode(order))
	flood = List.repeat({}, 80).fold_with_index(m, |acc, _, i| acc.inject(1, turn(from + i))).run(6000)
	count = flood.world(0).orders - m.world(0).orders
	count >= 16 and count <= 40
}

# The votes of all others for a turn that the seat has passed since do not count.
expect {
	m = Match.few(3, Match.clean).begin().run(2000)
	voted = m.inject(0, Wire.drop({ seat: 2, heard: 1 })).inject(1, Wire.drop({ seat: 2, heard: 1 })).run(1000)
	voted.world(0).left == 0 and voted.line(2).look().stage == Playing and voted.tick(0) > m.tick(0) + 10
}

# A machine with 4 frames a second runs several turns in one frame. A pause in the middle of them
# holds at the same step as on the others.
expect {
	stood = |ms| {
		m = Match.few(2, Match.clean).with(1, |a| { ..a, frame_ms: 250 }).begin().run(ms).edit(0, |l| l.pause(True)).run(3000)
		m.tick(0) == m.tick(1) and m.line(1).look().pause == PausedBy(0)
	}
	[2000, 2050, 2100, 2150, 2200].all(stood)
}

# A replay in a world that is a little different stops at the next hash and names the part.
expect {
	m = Match.few(2, Match.clean).begin().run(8000)
	match Herd.line({}).replay(m.line(0).replay_bytes()) {
		Err(_) => False
		Ok(line) => {
			begun = Match.watch(24, line, 1500)
			at = begun.tick(0)
			bad = begun.with(0, |a| { ..a, game: Game.between(a.game, |g| g.over(Herd.at_sheep, |s| s.each({}, |one, _| { ..one, x: one.x + 0.5 }))) }).run(4000)
			match bad.line(0).look().split {
				Found(r) => r.part == "sheep" and r.tick > at - 2 and r.tick <= at + 20 and bad.tick(0) <= at + 22
				_ => False
			}
		}
	}
}
