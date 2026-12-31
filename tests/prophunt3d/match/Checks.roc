import math.Math
import round.Hall
import round.Round
import Party

## The matches that the tests of this folder play.
Checks := [].{}

at_owner : Party, U32 -> Hall.Motion
at_owner = |p, seat| (Round.figure_of(p.world(0), seat) ?? crash "no such figure").at

points : Party, U64, U32 -> U32
points = |p, i, seat| p.world(i).board.fold(0, |n, _, b| if (b.seat == seat) b.points else n)

crates_near : Party, U64, F32, F32 -> U64
crates_near = |p, i, x, z| p.world(i).things.fold(0, |n, _, t| if (t.kind == Round.crate and (t.x - x).abs() < 0.3 and (t.z - z).abs() < 0.3) n + 1 else n)

# The look from one place to another.
aim : Hall.Motion, { x : F32, y : F32, z : F32 } -> Hall.Pad
aim = |from, to| {
	eye = Round.eye_of(from, Hunter)
	(dx, dy, dz) = (to.x - eye.x, to.y - eye.y, to.z - eye.z)
	{ ..Hall.idle, yaw: Math.atan2({ x: dz, y: dx }), pitch: Math.atan2({ x: Math.sqrt(dx * dx + dz * dz), y: dy }) }
}

# The owner, a hunter 1 at the wall in the middle and a hider 2.
trio : Party
trio = Party.new([2, 1, 2], Party.clean, 0).put(1, { x: 0, y: 0.85, z: -5 })

# Each player gets the role of the card, and the computer fills the hiders up to three.
expect {
	w = trio.world(0)
	roles = w.figures.fold([], |l, _, f| l.append((f.seat, f.role))).sort_by(|(seat, _)| seat)
	roles == [(0, Hider), (1, Hunter), (2, Hider), (100, Hider)] and trio.world(1).me.role == Hunter and trio.world(2).me.role == Hider
		and w.things.len() == Round.prop_count + 3 and trio.world(1).board.len() == 4
}

# A hider behind the wall changes no byte that the hunter gets. The two matches differ only in what the
# hider does.
expect {
	after = |does| trio.put(2, { x: 0, y: 0.55, z: 3 }).run(500).with(1, |a| { ..a, keeps: True }).does(2, does).run(1000)
	a = after(Stands)
	b = after(Holds({ ..Hall.idle, fwd: 0.5, side: 1, yaw: 0.4 }))
	got = a.machine(1).got
	(at_owner(b, 2).x - at_owner(a, 2).x).abs() > 0.5 and got.len() > 15 and got == b.machine(1).got
}

# The control: in sight, the same way of the hider is in the bytes.
expect {
	after = |does| trio.put(2, { x: 1, y: 0.55, z: -2 }).run(500).with(1, |a| { ..a, keeps: True }).does(2, does).run(500).machine(1).got
	after(Stands) != after(Holds({ ..Hall.idle, fwd: 0.5, yaw: 0.4 }))
}

# A hider that stands in sight has the same numbers as a real crate, and nothing names it.
expect {
	p = trio.put(2, { x: 1, y: 0.55, z: -2 }).run(1500)
	seen = p.world(1).things.fold([], |l, _, t| if (t.kind == Round.crate) l.append(t) else l)
	hidden = p.world(1).figures.len() == 0 and p.world(1).things.fold(True, |ok, _, t| ok and t.seat == Round.nobody)
	crates_near(p, 1, 1, -2) == 1 and hidden and seen.all(|t| (t.y - 0.55).abs() < 0.001 and seen.all(|o| o.y == t.y) and t.qx == 0 and t.qz == 0)
}

# The hunter finds a hider that walks by, on a line with 100 to 200 ms: the shot goes to where the
# hunter saw the crate, and the crate is somewhere else by then.
expect {
	p = Party.new([2, 1, 2], Party.rough(4), 20).put(1, { x: 0, y: 0.85, z: -6 }).put(2, { x: -2.5, y: 0.55, z: -2 }).does(2, Holds({ ..Hall.idle, fwd: 1, yaw: 1.5707964 })).run(900)
	w = p.world(1)
	seen = w.things.fold({ x: 99.F32, y: 0.F32, z: 0.F32 }, |at, _, t| if (t.kind == Round.crate and (t.z + 2).abs() < 0.1 and t.y < 0.6) { x: t.x, y: t.y, z: t.z } else at)
	# So far the crate is ahead at the owner, more than half of its width.
	lead = at_owner(p, 2).x - seen.x
	fired = p.does(1, Holds({ ..aim(w.me.at, seen), fire: True })).run(20).does(1, Stands).run(800)
	lead > 0.4 and points(fired, 0, 1) == 3 and points(fired, 1, 1) == 3 and fired.world(1).me.shot.what == Found
}

# A shot at a prop costs a point, and one at the wall nothing. The next shot comes after the cooldown.
expect {
	shoots = |p, x, y, z| p.does(1, Holds({ ..aim(p.world(1).me.at, { x, y, z }), fire: True })).run(200).does(1, Stands).run(200)
	rich = trio.over(0, |w| { ..w, board: w.board.each({}, |b, _| if (b.seat == 1) { ..b, points: 5 } else b) }).run(200)
	prop = rich.world(1).things.fold({ x: 0.F32, y: 0.F32, z: 0.F32 }, |at, _, t| if (at.x == 0) { x: t.x, y: t.y, z: t.z } else at)
	at_prop = shoots(rich, prop.x, prop.y, prop.z)
	at_wall = shoots(rich, 0, 2.5, 0)
	points(at_prop, 0, 1) == 4 and points(at_wall, 0, 1) == 5 and at_wall.world(1).me.shot.count == 1
}

# A hider that was found hides again where the hunter does not see it, each time.
expect {
	finds = |p| {
		there = p.put(2, { x: 1, y: 0.55, z: -2 }).run(500)
		there.does(1, Holds({ ..aim(there.world(1).me.at, { x: 1, y: 0.55, z: -2 }), fire: True })).run(100).does(1, Stands).run(500)
	}
	is_hidden = |p| {
		at = at_owner(p, 2)
		!Hall.sees(Round.eye_of(at_owner(p, 1), Hunter), { x: at.x, y: at.y, z: at.z }, 0.55) and crates_near(p, 1, at.x, at.z) == 0
	}
	all = List.repeat({}, 5).fold(
		{ p: trio, good: 0.U64 },
		|acc, _| {
			p = finds(acc.p)
			{ p, good: if (is_hidden(p)) acc.good + 1 else acc.good }
		},
	)
	points(all.p, 0, 1) == 15 and all.good == 5
}

# Where the own figure stops, there it is at the owner: no state moves it afterwards.
expect {
	walks = Party.new([2, 1, 2], Party.rough(6), 0).put(1, { x: 0, y: 0.85, z: -9 }).does(1, Holds({ ..Hall.idle, fwd: 1 })).run(1500)
	at = walks.world(1).me.at
	rests = walks.does(1, Stands).run(1500)
	at.z > -6 and rests.world(1).me.at.z == at.z and at_owner(rests, 1).z == at.z
}

# The own figure of each player is where the owner has it, on a bad line and with jumps and walls.
expect {
	p = Party.new([1, 2, 1], Party.rough(9), 100).does(1, Roams(1)).does(2, Roams(2)).run(5000).does(1, Stands).does(2, Stands).run(1200)
	same = |i| {
		(a, b) = (p.world(i.to_u64()).me.at, at_owner(p, i))
		a.x == b.x and a.y == b.y and a.z == b.z
	}
	same(1) and same(2)
}

# Who joins and leaves: the figure goes, the computer comes back, and the owner's leaving ends it.
expect {
	gone = trio.edit(2, |l| l.over_room(|r| r.leave())).run(500)
	over = gone.edit(0, |l| l.over_room(|r| r.leave())).run(500)
	hiders = gone.world(0).figures.fold([], |l, _, f| if (f.role == Hider) l.append(f.seat) else l)
	hiders.sort() == [0, 100, 101] and gone.world(1).board.len() == 4 and over.world(1).line.room().stage() == Over(OwnerLeft)
}
