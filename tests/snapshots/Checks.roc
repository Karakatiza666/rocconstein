import Arena
import Match

## The matches that the tests of this folder play.
Checks := [].{}

near : Arena.Spot, Arena.Spot, F32 -> Bool
near = |a, b, by| (a.x - b.x).abs() <= by and (a.y - b.y).abs() <= by

at_owner : Match, U64 -> Arena.Spot
at_owner = |m, seat| Arena.figure(m.world(0), seat) ?? { x: -999, y: -999 }

seats_seen : Match, U64 -> List(U32)
seats_seen = |m, i| m.world(i).others.fold([], |l, _, s| l.append(s.seat)).sort()

places : Arena.World -> List((F32, F32))
places = |w| w.others.fold([], |l, _, s| l.append((s.x, s.y)))

# The longest way that the own figure jumped in one step, in a match with a steady walk.
longest : List(Arena.Spot) -> F32
longest = |path| path.fold({ last: path.first() ?? { x: 0, y: 0 }, most: 0.F32 }, |s, p| { last: p, most: s.most.max((p.x - s.last.x).abs()).max((p.y - s.last.y).abs()) }).most

three : Match
three = Match.new({ n: 3, there: 3, dots: 20, line: Match.clean, dropped: 0 })

# Each player sees the others and the dots, and the own figure is where the owner has it.
expect {
	m = three.steer(1, 1, 0).run(1000).steer(1, 0, 0).run(400)
	w = m.world(1)
	seats_seen(m, 1) == [0, 2] and seats_seen(m, 2) == [0, 1] and w.shown.len() == 20 and near(w.me, at_owner(m, 1), 0) and w.me.x > 35
}

# The rate of the match does not depend on the line. On a bad one, with a tenth of the states lost, the
# player walks at the same speed, never jumps, and ends where the owner has the figure.
expect {
	m = Match.new({ n: 3, there: 3, dots: 40, line: Match.rough(5), dropped: 100 }).steer(1, 1, 0).run(4000)
	# Without the first steps, in which the figure gets its place.
	walked = m.world(1).path.drop_first(60)
	stopped = m.steer(1, 0, 0).run(1000)
	near(stopped.world(1).me, at_owner(stopped, 1), 0) and longest(walked) <= Arena.stride + 0.001 and stopped.world(1).me.x > 120 and seats_seen(stopped, 1) == []
}

# The own figure moves in the step of the pad, and not after the way to the owner and back.
expect {
	m = Match.new({ n: 2, there: 2, dots: 1, line: Match.rough(2), dropped: 0 })
	from = m.world(1).me.x
	m.steer(1, 1, 0).run(33).world(1).me.x > from
}

# A shot is judged by what the player saw: the owner looks up where the dot was at that time, and that
# is where the player saw it, though it moves on by 1 in 160 ms.
expect {
	m = Match.new({ n: 2, there: 2, dots: 5, line: Match.rough(7), dropped: 20 }).run(6000)
	from_guest = m.world(0).log.keep_if(|l| l.seat == 1 and l.saw >= 0 and l.ago < 48).drop_first(120)
	from_guest.len() > 100 and from_guest.all(|l| l.ago > 12) and from_guest.map(|l| (l.saw - l.was).abs()).fold(0.F32, |a, b| a.max(b)) < 0.12
}

# A player whose line is longer than `back_ms` gets the oldest view that is allowed.
expect {
	line = { ..Match.clean, delay_ms: 250 }
	m = Match.new({ n: 2, there: 2, dots: 5, line, dropped: 0 }).run(3000)
	m.world(0).log.keep_if(|l| l.seat == 1).drop_first(30).all(|l| l.ago == 48)
}

# What a seat may not see changes no byte that it gets. The figure 2 and the dots beyond 100 are out of
# sight for the seat 1, and in the second match the figure goes another way.
expect {
	after = |y| {
		away = Match.new({ n: 3, there: 3, dots: 100, line: Match.clean, dropped: 0 }).steer(2, 0, 1).run(5000)
		away.with(1, |a| { ..a, keeps: True }).steer(2, 0, y).run(2000)
	}
	(a, b) = (after(1), after(-0.1))
	got = a.machine(1).got
	seats_seen(a, 1) == [0] and at_owner(a, 2).y > at_owner(b, 2).y + 50 and got.len() > 30 and got == b.machine(1).got
}

# The control of the test above: a figure in sight does change the bytes.
expect {
	after = |y| three.with(1, |a| { ..a, keeps: True }).steer(2, 0, y).run(500).machine(1).got
	after(1) != after(-1)
}

# A player comes while the match runs, sees it, leaves, and the next one has the seat.
expect {
	before = Match.new({ n: 3, there: 2, dots: 20, line: Match.rough(3), dropped: 20 }).run(1000)
	came = before.join(2).run(1500).steer(2, 1, 0).run(1000)
	left = came.edit(2, |l| l.over_room(|r| r.leave())).run(1000)
	back = left.again(2).run(1500)
	came.world(0).joined == [0, 1, 2] and seats_seen(came, 2) == [0, 1] and came.world(2).me.x > 30 and seats_seen(came, 1) == [0, 2]
		and left.world(0).left == [2] and seats_seen(left, 1) == [0] and back.world(0).joined == [0, 1, 2, 2] and near(back.world(2).me, { x: 20, y: 0 }, 0) and seats_seen(back, 1) == [0, 2]
}

# A line that is lost for 5 s: the figure stands at the owner, and the player goes on after it.
expect {
	cut = three.steer(1, 1, 0).run(500).cut(1).run(5000)
	stood = at_owner(cut, 1)
	back = cut.join(1).run(3000).steer(1, 0, 0).run(1000)
	near(stood, at_owner(cut.run(500), 1), 0) and back.world(0).left == [] and near(back.world(1).me, at_owner(back, 1), 0) and at_owner(back, 1).x > stood.x + 40
}

# When the owner leaves, the match is over for all.
expect {
	m = three.edit(0, |l| l.over_room(|r| r.leave())).run(500)
	m.world(1).line.room().stage() == Over(OwnerLeft) and m.world(2).line.room().stage() == Over(OwnerLeft)
}

# ---- a client with other code

put_pads : U64, U64, List(U8) -> List(U8)
put_pads = |last, count, pads| [17, (last % 128 + 128).to_u8_wrap(), (last // 128).to_u8_wrap(), 0, count.to_u8_wrap(), 4].concat(pads)

# It sends pads for many more steps than there are, each with a wide stride. The figure goes no faster
# than the time allows.
expect {
	from = at_owner(three, 1).x
	hasty = List.repeat({}, 200).fold_with_index(
		three,
		|m, _, i| {
			# Each pad: bits, and for the first one the numbers. dx is 9999.
			pads = [3, 0, 0x9E, 0x9C, 0x01].concat(List.repeat(0, 11))
			m.word(1, 0, put_pads(1000 + i * 12, 12, pads)).run(10)
		},
	)
	way = at_owner(hasty, 1).x - from
	way > 20 and way <= (2000 / 16.6 + 16) * Arena.stride
}

# The owner runs a word of pads only when it is whole and has at most 12 pads.
expect {
	way = |count, pads| at_owner(three.word(1, 0, put_pads(1000, count, pads)).run(400), 1).x - at_owner(three, 1).x
	pads = [3, 0, 0x9E, 0x9C, 0x01].concat(List.repeat(0, 11))
	way(12, pads) > 0 and way(12, pads.drop_last(1)) == 0 and way(12, pads.append(0)) == 0 and way(13, pads.append(0)) == 0
}

# A state that comes again after newer ones changes nothing.
expect {
	m = three.with(1, |a| { ..a, keeps: True }).steer(2, 1, 0).run(400)
	after = |bytes| m.edit(1, |l| l.over_room(|r| r.arrive(bytes))).run(100).world(1)
	old = m.machine(1).got.drop_last(3).last() ?? []
	plain = m.run(100).world(1)
	old.len() > 8 and places(after(old)) == places(plain) and after(old).line.look().behind_ms == plain.line.look().behind_ms
}

# Any bytes: the owner and the others play on, and the seat stays where it was.
expect {
	noisy = List.repeat({}, 300).fold_with_index(
		three,
		|m, _, i| {
			b = |k| ((i * 7919 + k * 104729 + i * k * 31) // 7 % 256).to_u8_wrap()
			bytes = [if (i % 4 == 0) b(0) else 17, b(1), b(2) % 3, b(3), b(4) % 14, b(5) % 6, b(6), b(7), b(8), b(9), b(10), b(11), b(12)].take_first(i % 14)
			m.word(1, 0, bytes).run(3)
		},
	)
	after = noisy.steer(2, 1, 0).run(500)
	w = after.world(0)
	w.left == [] and w.log.len() > 100 and near(after.world(2).me, at_owner(after, 2), 6) and after.world(2).me.x > 25 and after.world(1).line.room().stage() == Playing
}
