import core.Game
import phys.Phys
import save.Save
import game.Reload
import scene.Rig
import Machines
import Yard

## What the machines of `Machines` do to crates and walkers, how they are saved, and what happens
## when a rig changes. The mutants of these checks are in tests/mutants/tests-rig.py.
Checks :: [].{}

still : { x : F32, z : F32 }
still = { x: 0, z: 0 }

State : Yard.State

begin : Rig.Built(Machines.State), Phys.Pose, List(Yard.Mover) -> State
begin = |built, at, movers| Game.start(Yard.rules(built), Yard.new(Yard.config, built, at, movers))

run : Rig.Built(Machines.State), State, U64, Machines.State -> State
run = |built, state, n, to| Yard.run(Yard.rules(built), state, n, |_| { to, walk: still })

near : F32, F32, F32 -> Bool
near = |a, b, tolerance| (a - b).abs() < tolerance

# ---- the crane and a walker on its platform

out_there : Machines.State
out_there = { ..Machines.home, slew: 1.2, luff: -0.3, reach: -1 }

rider : State
rider = run(Machines.crane, begin(Machines.crane, Phys.identity, [Yard.walker(0.4, 3.2, 5.3)]), 60, Machines.home)

# Where the walker is from the middle of the platform, in the space of the platform.
seat : State -> (F32, F32, F32)
seat = |state| {
	at = Machines.crane.pose(state.user.rig, Machines.names.platform)
	who = Yard.place(state.user, 0)
	(sin, cos) = (2 * at.qw * at.qy, 1 - 2 * at.qy * at.qy)
	(x, z) = (who.x - at.x, who.z - at.z)
	(x * cos - z * sin, who.y - at.y, x * sin + z * cos)
}

# The platform starts 2 m up. While the crane turns, luffs and lets the platform down, the walker
# keeps its place on it to some cm, and it is carried by meters.
expect {
	at = Machines.crane.pose(rider.user.rig, Machines.names.platform)
	near(at.y, 2, 0.001) and near(at.z, 5, 0.001) and near(Yard.place(rider.user, 0).y, 3.1, 0.02)
}
expect {
	(x0, y0, z0) = seat(rider)
	all = [20, 60, 60, 60, 60].fold((rider, True), |(state, held), n| {
		after = run(Machines.crane, state, n, out_there)
		(x, y, z) = seat(after)
		(after, held and near(x, x0, 0.05) and near(y, y0, 0.05) and near(z, z0, 0.05))
	})
	(Yard.place(all.0.user, 0).x - Yard.place(rider.user, 0).x) > 3 and all.1
}

# The joints arrive, the platform stays level, and the bodies are where the rig says.
expect {
	after = run(Machines.crane, rider, 300, out_there)
	{ rig, sim, .. } = after.user
	at = Machines.crane.pose(rig, Machines.names.platform)
	id = Machines.crane.body(rig, Machines.names.platform) ?? crash "the platform has no body"
	Machines.crane.arrived(rig, out_there) and Machines.crane.reached(rig, Machines.home) == out_there and near(at.qx, 0, 0.001) and near(at.qz, 0, 0.001) and sim.pose(id) == Ok(at)
}

# Halfway, the state that the rig reached is between the start and the target. In each step the
# view of the rig is the view of the physics world.
expect {
	half = run(Machines.crane, rider, 60, out_there)
	got = Machines.crane.reached(half.user.rig, Machines.home)
	id = Machines.crane.body(half.user.rig, Machines.names.boom) ?? crash "the boom has no body"
	near(got.slew, 0.6, 0.01) and near(got.luff, -0.3, 0.001) and !Machines.crane.arrived(half.user.rig, out_there)
		and half.user.sim.pose(id) == Ok(Machines.crane.pose(half.user.rig, Machines.names.boom))
}

# The same with a result that is two steps old.
expect {
	slow = Game.start(Yard.rules(Machines.crane), Yard.new({ ..Yard.config, latency: Fixed(2) }, Machines.crane, Phys.identity, []))
	half = run(Machines.crane, slow, 40, out_there)
	id = Machines.crane.body(half.user.rig, Machines.names.boom) ?? crash "the boom has no body"
	half.user.sim.pose(id) == Ok(Machines.crane.pose(half.user.rig, Machines.names.boom))
}

# The platform goes through the middle of the wall at x = 1.8, 3 m above the floor, and the parts of
# the crane overlap: nothing stops it.
expect {
	after = run(Machines.crane, begin(Machines.crane, { ..Phys.identity, z: -4.5 }, []), 121, { ..out_there, reach: 0 })
	after.user.begun > 0 and near(Machines.crane.reached(after.user.rig, Machines.home).slew, 1.2, 0.001)
}

# ---- a door and what is in its way

door_open : Machines.State
door_open = { ..Machines.home, open: -2 }

# The open door, and then the things. The leaf goes from x = -3..-1 to x = -1..1, and the
# wall is at x = 1.8.
opened : Rig.Built(Machines.State), List(Yard.Mover) -> State
opened = |built, movers| run(built, with(run(built, begin(built, Phys.identity, []), 150, door_open), movers), 20, door_open)

with : State, List(Yard.Mover) -> State
with = |state, movers| { ..state, user: { ..state.user, things: movers.fold(state.user.things, |all, m| all.spawn3(m).0) } }

leaf_x : Rig.Built(Machines.State), State -> F32
leaf_x = |built, state| built.pose(state.user.rig, Machines.names.leaf).x

# A crate that can slide is pushed: the door shuts.
expect {
	pushing = run(Machines.door, opened(Machines.door, [Yard.crate(0.3, 0.2, 0.3, 0)]), 90, Machines.home)
	shut = run(Machines.door, pushing, 60, Machines.home)
	# The door that has opened again touches nothing.
	free = run(Machines.door, shut, 60, door_open)
	near(leaf_x(Machines.door, shut), 0, 0.001) and Yard.place(shut.user, 0).x > 1.25
		and pushing.user.rig.touches.len() == 1 and free.user.rig.touches.is_empty()
}

# A crate of 1.2 m between the leaf and the wall has no way out. The door stops at it, over and
# over, and the crate stays whole on the ground.
expect {
	start = opened(Machines.door, [Yard.crate(0.6, 1.1, 0.6, 0)])
	List.repeat({}, 40).fold((start, True), |(state, held), _| {
		after = run(Machines.door, state, 10, Machines.home)
		at = Yard.place(after.user, 0)
		(after, held and leaf_x(Machines.door, after) < -0.25 and near(at.y, 0.6, 0.05) and near(at.x, 1.1, 0.15))
	}).1
}

# A crate that fills the gap between the wall and the leaf has no room to move at all. The door stops.
expect {
	start = opened(Machines.door, [Yard.crate(0.6, 1.2, 0.6, 0)])
	after = run(Machines.door, start, 300, Machines.home)
	leaf_x(Machines.door, after) < -0.35 and near(Yard.place(after.user, 0).x, 1.2, 0.05)
}

# The door shuts through the parts of another rig, which are not things that it can push.
expect {
	before = opened(Machines.door, [])
	other = Machines.door.start({ ..Phys.identity, x: 1, z: 0.05 }, Machines.home)
	start = { ..before, user: { ..before.user, doors: [other], door_goals: [Machines.home] } }
	after = run(Machines.door, start, 200, Machines.home)
	after.user.begun > 0 and near(leaf_x(Machines.door, after), 0, 0.001)
}

# A walker of 0.8 m between the leaf and the wall, where the leaf leaves 0.4 m, is not crushed. When
# it goes away, the leaf goes on to its place.
expect {
	closed = { ..Machines.home, open: 0.4 }
	start = opened(Machines.door, [Yard.walker(1.2, 1, 0)])
	caught = List.repeat({}, 40).fold((start, True), |(state, held), _| {
		after = run(Machines.door, state, 10, closed)
		at = Yard.place(after.user, 0)
		(after, held and leaf_x(Machines.door, after) < 0.06 and near(at.y, 1, 0.01) and near(at.z, 0, 0.01) and at.x < 1.43)
	})
	gone = Yard.run(Yard.rules(Machines.door), caught.0, 60, |_| { to: closed, walk: { x: 0, z: 3 } })
	done = run(Machines.door, gone, 60, closed)
	caught.1 and near(leaf_x(Machines.door, done), 0.4, 0.001) and Yard.place(done.user, 0).z > 1.5
}

# A press goes through the crate, and says so while it does.
expect {
	start = opened(Machines.press, [Yard.crate(0.6, 1.1, 0.6, 0)])
	jams = List.repeat({}, 125).fold((start, 0), |(state, n), _| {
		after = run(Machines.press, state, 1, Machines.home)
		(after, if (Machines.press.is_jammed(after.user.rig, Machines.names.leaf)) n + 1 else n)
	})
	near(leaf_x(Machines.press, jams.0), 0, 0.001) and jams.1 > 10
}

# ---- a lift

up : Machines.State
up = { ..Machines.home, open: 2 }

lift_at : Phys.Pose
lift_at = { ..Phys.identity, x: -8, y: 0.1 }

# A crate that sleeps on the lift goes up with it.
expect {
	asleep = run(Machines.lift, begin(Machines.lift, lift_at, [Yard.crate(0.3, -8, 0.5, 0)]), 200, Machines.home)
	risen = run(Machines.lift, asleep, 200, up)
	near(Yard.place(asleep.user, 0).y, 0.5, 0.02) and near(Yard.place(risen.user, 0).y, 2.5, 0.03)
}

# A lift that comes down stops at a crate of 1 m, which goes 7 cm into the ground at most, and at
# the head of a walker of 2 m, who does not move. The lower side is 0.1 m below the middle.
expect [(Yard.crate(0.5, -8, 0.5, 0), 0.5, 0.93), (Yard.walker(-8, 1, 0), 1, 1.95)].all(
	|(mover, y, least)| {
		raised = run(Machines.lift, begin(Machines.lift, lift_at, []), 250, { ..Machines.home, open: 3 })
		List.repeat({}, 200).fold((with(raised, [mover]), True), |(state, held), _| {
			after = run(Machines.lift, state, 2, Machines.home)
			(after, held and Machines.lift.pose(after.user.rig, Machines.names.leaf).y - 0.1 > least - 0.01 and near(Yard.place(after.user, 0).y, y, 0.07))
		}).1
	},
)

# ---- a tape, a save, a rig that changed

busy : U64 -> Yard.Input
busy = |tick| {
	n = (tick // 40) % 3
	to = if (n == 0) out_there else if (n == 1) { ..Machines.home, slew: -0.7, reach: -2 } else { ..Machines.home, slew: 2 }
	{ to, walk: if (tick % 100 < 20) { x: 0.5, z: 0.2 } else still }
}

busy_start : State
busy_start = {
	first = begin(Machines.crane, Phys.identity, [Yard.walker(0.4, 3.2, 5.3), Yard.crate(0.3, -0.4, 2.4, 4.6), Yard.crate(0.3, 4, 0.3, 3)])
	doors = [6, 12].map(|z| Machines.door.start({ ..Phys.identity, x: -20, z }, Machines.home))
	{ ..first, user: { ..first.user, doors, door_goals: [door_open, Machines.home] } }
}

# All numbers of the world that the game sees.
text : State -> Str
text = |state| {
	{ rig, doors, things, sim, .. } = state.user
	bodies = things.fold([], |l, _, t| l.append((t.body.at, t.body.v, t.body.spin)))
	Str.inspect((rig, doors, bodies, sim.fold_bodies([], |l, _, at| l.append(at))))
}

# The same input gives the same bits.
expect {
	of = |n| Yard.run(Yard.rules(Machines.crane), busy_start, n, busy)
	text(of(150)) == text(of(150)) and text(of(150)) != text(of(151))
}

sections : {} -> List(Save.Section(Yard.W))
sections = |_| [Save.store3("things", 16, Yard.things), Save.value("rig", Yard.rig), Save.value("doors", Yard.doors), Save.physics("sim", Yard.sim)]

# A world with nothing of the running game, but with the goals of its doors.
fresh : Rig.Built(Machines.State) -> Yard.W
fresh = |built| { ..Yard.new(Yard.config, built, Phys.identity, []), door_goals: [door_open, Machines.home] }

loaded : Rig.Built(Machines.State), State, List(U8) -> State
loaded = |built, running, file| Reload.game(running, { fresh: |{}| fresh(built), read: |base| Save.read_game(sections({}), base, file), rejoin: [] }) ?? crash "the save does not load"

# A save in the middle of a movement, with the state of the physics world: the loaded game goes on
# with the bits of the game that was saved.
expect {
	rules = Yard.rules(Machines.crane)
	before = Yard.run(rules, busy_start, 55, busy)
	marked = Yard.run(rules, { ..before, user: { ..before.user, sim: before.user.sim.checkpoint() } }, 1, busy)
	file = Save.write_game(sections({}), marked)
	on = { ..marked, user: { ..marked.user, sim: marked.user.sim.release() } }
	again = loaded(Machines.crane, Yard.run(rules, busy_start, 9, busy), file)
	ends = |state| text(Yard.run(rules, state, 90, busy))
	again.user.sim.resumed() and !Machines.crane.arrived(marked.user.rig, busy(56).to) and ends(on) == ends(again)
}

# Without that state, the rig gets new bodies where it stood.
expect {
	rules = Yard.rules(Machines.crane)
	before = Yard.run(rules, busy_start, 55, busy)
	again = loaded(Machines.crane, before, Save.write_game(sections({}), before))
	next = Yard.run(rules, again, 2, busy)
	place = |state| Machines.crane.pose(state.user.rig, Machines.names.platform)
	!again.user.sim.resumed() and bodies_in(next) == bodies_in(before) and place(again) == place(before) and near(place(next).x, place(before).x, 0.12)
		and Machines.crane.body(again.user.rig, Machines.names.boom) == Err(Waits) and Machines.crane.body(next.user.rig, Machines.names.boom).is_ok()
}

bodies_in : State -> U64
bodies_in = |state| state.user.sim.fold_bodies(0, |n, _, _| n + 1)

# A save of a door, loaded with a door that has other limits, another shape and a leaf more: the
# old leaf keeps its value at the new limit, the new one starts at its state, and the old bodies
# are gone.
expect {
	moving = run(Machines.door, begin(Machines.door, Phys.identity, []), 110, door_open)
	file = |state| Save.write_game(sections({}), state)
	marked = run(Machines.door, { ..moving, user: { ..moving.user, sim: moving.user.sim.checkpoint() } }, 1, door_open)
	olds = [loaded(Machines.wide_door, marked, file(marked)), loaded(Machines.wide_door, moving, file(moving)), moving]
	olds.map(
		|old| {
			first = old.user.rig
			after = run(Machines.wide_door, old, 3, { ..Machines.home, open: -1, reach: 2 })
			got = Machines.wide_door.reached(after.user.rig, Machines.home)
			# Before its first step, the picture has a place for the new leaf too.
			looks = Machines.wide_door.scenery(first, 1, 0, |n, _, _| n + 1)
			got.open == -1 and got.reach == 2 and bodies_in(after) == 4 and looks == 2
		},
	) == [True, True, True]
}

# ---- a full world

# A world with room for the floor, the wall and two bodies: the crane waits outside of it with
# none of its four, moves for the picture, and comes in when the world is loaded with more room.
expect {
	small = Game.start(Yard.rules(Machines.crane), Yard.new({ ..Yard.config, capacity: 4 }, Machines.crane, Phys.identity, []))
	after = run(Machines.crane, small, 30, out_there)
	bodies_in(after) == 2 and Machines.crane.body(after.user.rig, Machines.names.boom) == Err(Waits) and near(Machines.crane.reached(after.user.rig, Machines.home).slew, 0.3, 0.001)
}

# ---- many copies

# Three doors with one phase: two have goals of their own, and the one with no goal stands still.
expect {
	first = begin(Machines.lift, lift_at, [])
	doors = [6, 12, 18].map(|z| Machines.door.start({ ..Phys.identity, x: -20, z }, Machines.home))
	game = { ..first, user: { ..first.user, doors, door_goals: [door_open, { ..Machines.home, open: -1 }] } }
	after = run(Machines.lift, game, 150, Machines.home)
	after.user.doors.map(|m| (Machines.door.reached(m, Machines.home).open, Machines.door.pose(m, Machines.names.leaf).x)) == [(-2, -22), (-1, -21), (0, -20)]
		and bodies_in(after) == 2 + 1 + 2
}
