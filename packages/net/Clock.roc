## The delay and the speed that fit the network, for a type where each seat says something for a turn
## ahead of time. A turn is a piece of time that the type chooses.
##
## Each seat measures how early the turns of the others come, and tells them now and then
## (`report`). From what the others tell, a seat chooses how many turns ahead it speaks (`ahead`).
## The difference between the two ways shows whose clock is behind, and `pace` brings the clocks
## together.
Clock :: { ahead : U64, late : I64, calm : U64, least : I64, settle : U64, pace : U64, seats : List(Clock.Times) }.{

	## Times before their use, in ms, below 0 for a turn that came too late. `worst`: the shortest since
	## the last report. `last`: that of the report before. `told`: what the seat says about the turns of
	## this one. `ahead`: how far ahead the seat speaks.
	Times : { worst : I64, last : I64, told : I64, ahead : U64 }

	## `ahead`: the delay at the start.
	new : { seats : U64, ahead : U64 } -> Clock
	new = |conf| { ahead: conf.ahead, late: 0, calm: 0, least: unknown, settle: 0, pace: 100, seats: List.repeat({ worst: unknown, last: unknown, told: unknown, ahead: conf.ahead }, conf.seats) }

	## The most turns ahead.
	most : U64
	most = 20

	ahead : Clock -> U64
	ahead = |c| c.ahead

	## The speed of the game in percent, 96 to 104.
	pace : Clock -> U64
	pace = |c| c.pace

	## A turn of a seat came so many ms before its use.
	came : Clock, U64, I64 -> Clock
	came = |c, seat, early_ms| { ..c, seats: c.seats.update(seat, |s| { ..s, worst: s.worst.min(early_ms) }) ?? [] }

	## A turn of another seat has its `ahead`, and `times` of a report or no bytes.
	heard : Clock, { from : U64, me : U64, ahead : U64, times : List(U8) } -> Clock
	heard = |c, { from, me, ahead: theirs, times }| {
		seats = c.seats.update(
			from,
			|s| {
				says = match times.get(me) {
					Ok(b) if b != no_time => b.to_i8_wrap().to_i64() * unit_ms
					_ => s.told
				}
				{ ..s, told: says, ahead: theirs }
			},
		) ?? []
		{ ..c, seats }
	}

	## The times for the other seats, one byte each, and the delay and speed for the turns after
	## `turn`. `others`: the seats that count, without this one. Call it about once in a second.
	report : Clock, { turn : U64, turn_ms : U64, others : List(U64) } -> (Clock, List(U8))
	report = |c, { turn, turn_ms, others }| {
		tuned = tune(c, turn, turn_ms.to_i64_wrap(), others.map(|i| c.seats.get(i) ?? { worst: unknown, last: unknown, told: unknown, ahead: 0 }))
		({ ..tuned, seats: c.seats.map(|s| { ..s, last: s.worst, worst: unknown }) }, c.seats.map(time_byte))
	}
}

unknown : I64
unknown = 0x7FFF_FFFF

# A time in a report is one byte of 4 ms.
unit_ms : I64
unit_ms = 4

no_time : U8
no_time = 127

# The delay grows until the turns come `spare_ms` before their use. A turn that comes in the frame of its
# use has the time 0, and nobody waits for it.
spare_ms : I64
spare_ms = 25

# One long frame of a machine makes one late report. The match stops once for it, and a longer delay
# would only make the next orders slow. So the delay grows after two late reports in a row, by what both
# of them missed. In the first seconds one is enough, because the delay does not fit the line yet.
start_ms : I64
start_ms = 5000

# The reports with a whole turn to spare before the delay shrinks. It shrinks by all the turns that were
# too many in each of them (`least`). A report with less takes `calm_loss` of them away.
calm_reports : U64
calm_reports = 10

calm_loss : U64
calm_loss = 3

# A change of the delay is in all reports after two of them, and after the way to the others and back,
# for which the delay itself is enough.
settle_ms : I64
settle_ms = 2000

time_byte : Clock.Times -> U8
time_byte = |s| if (s.worst == unknown) no_time else (s.worst // unit_ms).max(-128).min(126).to_i8_wrap().to_u8_wrap()

tune : Clock, U64, I64, List(Clock.Times) -> Clock
tune = |c, turn, whole, others| {
	mine = c.ahead.to_i64_wrap()
	least_told = others.fold(unknown, |least, s| least.min(s.told))
	# Half of the difference between the two ways is how far this clock is behind the other one, when
	# the network takes the same time both ways.
	known = others.keep_if(|s| s.told != unknown and s.last != unknown)
	behind = known.fold(0.I64, |sum, s| sum + ((s.last - s.ahead.to_i64_wrap() * whole) - (s.told - mine * whole)) // 2)
	drift = if (known.is_empty()) 0 else behind // known.len().to_i64_wrap()
	c1 = { ..c, pace: (100 + (drift // 30).max(-4).min(4)).to_u64_wrap() }
	settled = |ahead| { ..c1, ahead, late: 0, calm: 0, least: unknown, settle: turn + (settle_ms // whole).to_u64_wrap() + 2 * ahead }
	if least_told == unknown or turn < c.settle {
		c1
	} else if least_told < 0 and (c.late < 0 or turn.to_i64_wrap() * whole < start_ms) {
		missed = if (c.late < 0) least_told.max(c.late) else least_told
		more = ((spare_ms - missed + whole - 1) // whole).to_u64_wrap()
		settled((c.ahead + more).min(Clock.most))
	} else if least_told < whole or c.ahead == 1 {
		calm = if (c.calm > calm_loss) c.calm - calm_loss else 0
		{ ..c1, late: least_told.min(0), calm, least: if (calm == 0) unknown else c.least }
	} else if c.calm + 1 < calm_reports {
		{ ..c1, late: 0, calm: c.calm + 1, least: c.least.min(least_told) }
	} else {
		less = (c.least.min(least_told) // whole).to_u64_wrap()
		settled(if (c.ahead > less) c.ahead - less else 1)
	}
}

# ------------------------------------------------------------ tests

# What seat 1 tells seat 0: its turns come `ms` early.
told : Clock, I64 -> Clock
told = |c, ms| c.heard({ from: 1, me: 0, ahead: 3, times: [(ms // 4).to_i8_wrap().to_u8_wrap(), no_time] })

next : Clock, U64 -> Clock
next = |c, turn| c.report({ turn, turn_ms: 100, others: [1] }).0

fresh : Clock
fresh = Clock.new({ seats: 2, ahead: 3 })

reports : Clock, U64, List(I64) -> Clock
reports = |c, from, all| all.fold_with_index(c, |acc, ms, i| next(told(acc, ms), from + i * 10))

# Too late by 160 ms: 185 ms are missing, so two turns more, and then no change until it can show.
expect {
	c = next(told(fresh, -160), 10)
	c.ahead() == 5 and next(told(c, -160), 30).ahead() == 5 and next(told(c, -160), 40).ahead() == 7 and next(told(next(told(c, -160), 40), -160), 70).ahead() == 7 and next(told(c, -512), 40).ahead() == 11 and reports(fresh, 10, List.repeat(-512, 40)).ahead() == 20
}

# After the first seconds, one late report changes nothing. Two in a row count, by the smaller time that
# was missing.
expect {
	reports(fresh, 10, [-40]).ahead() == 4 and reports(fresh, 60, [-400]).ahead() == 3 and reports(fresh, 60, [-400, -40]).ahead() == 4 and reports(fresh, 60, [-40, -400]).ahead() == 4 and reports(fresh, 60, [-400, -400]).ahead() == 8 and reports(fresh, 60, [-40, 60, -40, 120, -40, 0, 0, 0]).ahead() == 3
}

# Ten reports with a turn to spare make the delay shorter. One without costs three of them.
expect {
	nine = reports(fresh, 10, List.repeat(180, 9))
	nine.ahead() == 3 and reports(nine, 100, [180]).ahead() == 2 and reports(nine, 100, [99, 180, 180, 180]).ahead() == 3 and reports(nine, 100, [99, 180, 180, 180, 180]).ahead() == 2 and reports(fresh, 10, List.repeat(180, 200)).ahead() == 1
}

# It shrinks at once by all the turns that no report needed: 9 turns with 460 ms to spare, once 380.
expect {
	long = next(told(fresh, -500), 10)
	long.ahead() == 9 and reports(long, 50, [460, 460, 460, 460, 380, 460, 460, 460, 460, 460]).ahead() == 6
}

# The turns of seat 1 come 200 ms early, and those of seat 0 come 40 ms early: the clock of seat 0 is
# 80 ms behind, so it runs faster. The other seat sees the opposite.
expect {
	c = next(told(fresh.came(1, 200), 40), 10)
	d = next(told(c, 40), 20)
	e = next(told(next(told(fresh.came(1, 40), 200), 10), 200), 20)
	c.pace() == 100 and d.pace() == 102 and e.pace() == 98
}

# The shortest time since the last report goes out, and no time for a seat that said nothing.
expect {
	c = fresh.came(1, 90).came(1, -9).came(1, 400)
	(d, times) = c.report({ turn: 10, turn_ms: 100, others: [1] })
	times == [no_time, 254] and d.report({ turn: 20, turn_ms: 100, others: [1] }).1 == [no_time, no_time]
}

# A seat that is not in the list does not count.
expect told(fresh, -300).report({ turn: 10, turn_ms: 100, others: [] }).0.ahead() == 3
