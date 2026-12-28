import phys.Phys
import phys.Sim
import cpu.Inline
import rb.Game
import rb.Store
import Bodies
import Body
import Loop
import Replay
import Slow

## Loads a save into a running game, so that nothing of the running game stays.
##
## A save holds what the sections of `save` name. All other parts of the world must be new: the
## `Sim`s with their walls, floors, geometry and joints, `Mirror`, `Owners` and `Replay`. So a load
## starts from the world of a new game, and the save replaces the parts that it holds:
##
##     Reload.game(state, {
##         fresh: |{}| new_world(seed, Sim.backend_of(state.user.sim)),
##         read: |base| Save.read_game(sections({}), base, file),
##         rejoin: [Reload.joints(sim, |g| make_ropes(Bodies.embody(g, crates, sim)))],
##     })
##
## The entities of the file wait for a body, and the first step makes it. `Game.load`, which
## `read_game` calls, stops the cues of the running game and keeps `Rewind` from going back to it.
##
## A `Sim` that resumed from the file (`Save.physics`) has its joints. So a function that makes
## joints comes with the world of its joints, and runs only when that world did not resume.
Reload :: [].{

	## What `rejoin` makes in one physics world. Make it with `joints`.
	Rejoin(w, ev, c) :: { run : Game.World(w, ev, c) -> Game.World(w, ev, c) }

	## `make` makes the joints between loaded entities in the world `sim`. It does not run when
	## `sim` resumed from the file, because the joints of the save are there. Call `Bodies.embody`
	## for a store before you use the handles of its bodies.
	joints : Game.Lens(w, Sim(b), {}, Bool), (Game.World(w, ev, c) -> Game.World(w, ev, c)) -> Reload.Rejoin(w, ev, c)
	joints = |sim, make| {
		run: |g| {
			(g2, resumed) = g.through(sim, {}, |s, _| (s, s.resumed()))
			if (resumed) g2 else make(g2)
		},
	}

	## The loaded game, or the error of `read`, and then the caller keeps `running`.
	##
	## `fresh`: the world as a new game builds it. Its entities must wait for their bodies
	## (`Body.new` with `spawn`, not `Bodies.spawn`), because a store of the file replaces them and
	## a body that they had would stay. With a physics world in a worker, `fresh` takes the backend
	## of the running world (`Sim.backend_of`), so the load uses the same service (`Port`).
	##
	## `rejoin`: the joints between the loaded entities, made before the first step. `[]` when the
	## game makes none.
	game : Game.State(w, i, ev, c), { fresh : ({} -> w), read : (Game.State(w, i, ev, c) -> Try(Game.State(w, i, ev, c), err)), rejoin : List(Reload.Rejoin(w, ev, c)) } -> Try(Game.State(w, i, ev, c), err)
	game = |running, { fresh, read, rejoin }| {
		loaded = read({ ..running, user: fresh({}) })?
		Ok(Game.between(loaded, |g| rejoin.fold(g, |acc, r| (r.run)(acc))))
	}
}

# ------------------------------------------------------------ tests

# A ball, and one that hangs on a rope from a point of the world.
Orb := { body : Body, hung : Bool }.{
	encoder_for : _
	parser_for : _

	body : Orb -> Body
	body = |o| o.body

	with_body : Orb, Body -> Orb
	with_body = |o, b| { ..o, body: b }

	spec : Orb -> Phys.Spec
	spec = |o| Phys.solid(Sphere({ r: 0.5 }), o.body.at)

	pose3 : Orb -> Store.Pose3
	pose3 = |o| o.body.at

	alive : Orb -> Bool
	alive = |_| True
}

W : { sim : Sim(Slow), orbs : Store(Orb), note : Replay }

X : Loop.Lent({}, Slow.Mail, {})

sim_of : Game.Lens(W, Sim(Slow), b, c)
sim_of = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

orbs : Game.Lens(W, Store(Orb), b, c)
orbs = |w, b, f| {
	(a, c) = f(w.orbs, b)
	({ ..w, orbs: a }, c)
}

note_of : Game.Lens(W, Replay, b, c)
note_of = |w, b, f| {
	(a, c) = f(w.note, b)
	({ ..w, note: a }, c)
}

# The input is a kick of each ball.
kick : Orb, Game.Ctx(F32) -> Orb
kick = |o, c| if (c.input == 0) o else { ..o, body: o.body.do(Kick({ ix: c.input, iy: 0, iz: 0 })) }

test_spec : Game.Spec(W, F32, {}, [Nothing], X)
test_spec = {
	step_ns: 16666667,
	max_steps: 1,
	events: 4,
	cues: { room: 4, window: 0 },
	stores: [Game.store3("orbs", orbs)],
	phases: [
		Loop.contacts_noted("contacts", sim_of, note_of, |w| w.note, |g, _, _| g),
		Bodies.follow("follow", orbs, sim_of),
		Game.each("kick", orbs, kick),
		Bodies.drive("drive", orbs, sim_of),
		Loop.seal("seal", sim_of),
	],
	huds: [],
	merge: |a, _| a,
}

config : Phys.Config
config = { ..Phys.config(8), joints_cap: 2, out: { poses: All, velocities: True }, latency: WhenReady({ max: 2 }) }

new_world : {} -> W
new_world = |{}| {
	empty : Store(Orb)
	empty = Store.with_capacity3(4)
	{ sim: Slow.start(config), orbs: empty, note: Replay.new(64) }
}

ropes : Game.World(W, {}, [Nothing]) -> Game.World(W, {}, [Nothing])
ropes = |g0| {
	g = Bodies.embody(g0, orbs, sim_of)
	hung = g.read(|w| w.orbs.fold([], |l, _, o| if (o.hung) l.append(o.body) else l))
	g.over(sim_of, |sim| hung.fold(sim, |s, body| match body.id() {
		Ok(id) => s.join({ a: id, b: World, on_a: Phys.identity, on_b: { ..Phys.identity, y: 6 }, kind: Rope({ min: 0, max: 1, spring: Hard }), collide: False, break_at: Never }).0
		Err(_) => s
	}))
}

orb : F32, Bool -> Orb
orb = |x, hung| { body: Body.new({ ..Phys.identity, x, y: 5 }), hung }

St : Game.State(W, F32, {}, [Nothing])

new_game : {} -> St
new_game = |{}| Game.between(Game.start(test_spec, new_world({})), |g| ropes(g.spawn3(orbs, orb(0, True)).spawn3(orbs, orb(4, False))))

input : U64 -> F32
input = |tick| if (tick % 7 == 0) 0.3 else 0

step_to : St, U64 -> St
step_to = |state, end|
	if (Game.tick(state) >= end) state else step_to(Game.one(test_spec, state, input(Game.tick(state) + 1), Loop.lend({}, Open, Vsync, {}, [])).0, end)

saved_and_loaded : Orb -> Orb
saved_and_loaded = |o| {
	back : Try(Orb, [InvalidJson(Str)])
	back = Json.parse(Json.to_str_try(o) ?? crash "the orb cannot be saved")
	back ?? crash "the orb does not load"
}

# The load of the orbs and the tick of `saved`, as `Save.read_game` does it.
load : St, St -> St
load = |running, saved| {
	kept = saved.user.orbs.fold([], |l, _, o| l.append(saved_and_loaded(o)))
	got = Reload.game(running, {
		fresh: new_world,
		read: |base| {
			user = { ..base.user, orbs: kept.fold(base.user.orbs, |s, o| s.spawn3(o).0) }
			read : Try(St, [Refused])
			read = Ok(Game.load(base, { user, events: saved.events }, Game.tick(saved)))
			read
		},
		rejoin: [Reload.joints(sim_of, ropes)],
	})
	got ?? crash "refused"
}

seen : St -> List((Phys.Pose, Body.Vec))
seen = |s| s.user.orbs.fold([], |l, _, o| l.append((o.body.at, o.body.v)))

# The load of a game that is later and of one that is earlier give the same run: nothing of the
# running game stays. The rope holds, and the kicks of the loaded game move the balls.
expect {
	saved = step_to(new_game({}), 30)
	later = step_to(load(step_to(saved, 90), saved), 60)
	earlier = step_to(load(new_game({}), saved), 60)
	hung = seen(later).first() ?? (Phys.identity, { x: 0, y: 0, z: 0 })
	Game.tick(later) == 60 and seen(later) == seen(earlier) and hung.0.y > 4.9
		and seen(later).map(|p| p.0.x) != seen(saved).map(|p| p.0.x)
}

# A loaded game notes its steps, although its tick and the step of its `Sim` differ, and the same
# load with the note and the inputs runs the same again.
expect {
	saved = step_to(new_game({}), 30)
	run = step_to(load(saved, saved), 50)
	inputs = (31.U64).to(50).fold([], |l, tick| l.append(input(tick)))
	again = load(run, saved)
	replayed = Replay.play_from(test_spec, { ..again, user: { ..again.user, note: run.user.note } }, 31, inputs, Loop.lend({}, Open, Vsync, {}, [])).0
	early = Replay.play_from(test_spec, again, 40, inputs, Loop.lend({}, Open, Vsync, {}, [])).0
	run.user.note.len() == 20 and run.user.note.view_at(20) != Free and Game.tick(replayed) == 50 and seen(replayed) == seen(run)
		and Game.tick(early) == 30
}

# A load with the state of the physics world, on `Inline`.

H : { sim : Sim(Inline), orbs : Store(Orb) }

Y : Loop.Lent({}, {}, {})

held_sim : Game.Lens(H, Sim(Inline), b, c)
held_sim = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

held_orbs : Game.Lens(H, Store(Orb), b, c)
held_orbs = |w, b, f| {
	(a, c) = f(w.orbs, b)
	({ ..w, orbs: a }, c)
}

held_spec : Game.Spec(H, F32, {}, [Nothing], Y)
held_spec = {
	step_ns: 16666667,
	max_steps: 1,
	events: 4,
	cues: { room: 4, window: 0 },
	stores: [Game.store3("orbs", held_orbs)],
	phases: [
		Loop.contacts("contacts", held_sim, |g, _, _| g),
		Bodies.follow("follow", held_orbs, held_sim),
		Game.each("kick", held_orbs, kick),
		Bodies.drive("drive", held_orbs, held_sim),
		Loop.seal("seal", held_sim),
	],
	huds: [],
	merge: |a, _| a,
}

held_world : {} -> H
held_world = |{}| {
	sim = Sim.start({ ..Phys.config(8), joints_cap: 2, out: { poses: All, velocities: True } }, Inline.new([])) ?? crash "refused"
	empty : Store(Orb)
	empty = Store.with_capacity3(4)
	{ sim: sim.add({ ..Phys.solid(Box({ hx: 20, hy: 1, hz: 20 }), { ..Phys.identity, y: -1 }), kind: Static }).0, orbs: empty }
}

# Ropes for the hung orbs.
held_ropes : Game.World(H, {}, [Nothing]) -> Game.World(H, {}, [Nothing])
held_ropes = |g0| {
	g = Bodies.embody(g0, held_orbs, held_sim)
	hung = g.read(|w| w.orbs.fold([], |l, _, o| if (o.hung) l.append(o.body) else l))
	g.over(held_sim, |sim| hung.fold(sim, |s, body| match body.id() {
		Ok(id) => s.join({ a: id, b: World, on_a: Phys.identity, on_b: { ..Phys.identity, y: 6 }, kind: Rope({ min: 0, max: 1, spring: Hard }), collide: False, break_at: Never }).0
		Err(_) => s
	}))
}

Hs : Game.State(H, F32, {}, [Nothing])

held_game : {} -> Hs
held_game = |{}| Game.between(Game.start(held_spec, held_world({})), |g| held_ropes(g.spawn3(held_orbs, orb(0, True)).spawn3(held_orbs, orb(4, False))))

held_to : Hs, U64 -> Hs
held_to = |state, end|
	if (Game.tick(state) >= end) state else held_to(Game.one(held_spec, state, input(Game.tick(state) + 1), Loop.lend({}, {}, Vsync, {}, [])).0, end)

# The game after step `n`, with the state of its world as a save holds it.
held_save : U64 -> (Hs, List(U8))
held_save = |n| {
	before = held_to(held_game({}), n - 1)
	held = held_to({ ..before, user: { ..before.user, sim: before.user.sim.checkpoint() } }, n)
	({ ..held, user: { ..held.user, sim: held.user.sim.release() } }, held.user.sim.freeze() ?? [])
}

held_load : Hs, List(U8) -> Hs
held_load = |saved, bytes| {
	kept = saved.user.orbs.fold([], |l, _, o| l.append(saved_and_loaded(o)))
	got = Reload.game(held_game({}), {
		fresh: held_world,
		read: |base| {
			sim = base.user.sim.resume(bytes) ?? base.user.sim
			user = { sim, orbs: kept.fold(base.user.orbs, |s, o| s.spawn3(o).0) }
			read : Try(Hs, [Refused])
			read = Ok(Game.load(base, { user, events: saved.events }, Game.tick(saved)))
			read
		},
		rejoin: [Reload.joints(held_sim, held_ropes)],
	})
	got ?? crash "refused"
}

held_seen : Hs -> List((Phys.Pose, Body.Vec, Try(Phys.Body, [Waits])))
held_seen = |s| s.user.orbs.fold([], |l, _, o| l.append((o.body.at, o.body.v, o.body.id())))

# With the state of the world, the entities of a save keep their bodies and the run has the same
# bits. Without it they get new ones, with the pose and velocity of the step before.
expect {
	(saved, bytes) = held_save(30)
	want = held_seen(held_to(saved, 90))
	exact = held_to(held_load(saved, bytes), 90)
	rough = held_to(held_load(saved, []), 90)
	!bytes.is_empty() and held_seen(exact) == want and held_seen(rough).len() == want.len() and held_seen(rough) != want
}

# The ropes are those of the saved world, not two of them, and a game saved again loads again.
expect {
	(saved, bytes) = held_save(30)
	loaded = held_load(saved, bytes)
	spec : Phys.JointSpec
	spec = { a: Phys.Body.make(1, 0), b: World, on_a: Phys.identity, on_b: Phys.identity, kind: Ball({ swing: 3, twist: 3 }), collide: False, break_at: Never }
	joined = loaded.user.sim.join(spec).1
	loaded.user.sim.resumed() and joined == Ok(Phys.Joint.make(1, 0))
}

# A world whose answers come late, as from a Worker, with `WhenReady`: the save holds the game
# until the snapshot is there, and the loaded game goes on with the bits of the saved one.

late_turn : St, Slow.Mail -> St
late_turn = |state, mail| Game.one(test_spec, state, input(Game.tick(state) + 1), Loop.lend({}, mail, Vsync, {}, [])).0

late_turns : St, Slow.Mail, U64 -> St
late_turns = |state, mail, n| if (n == 0) state else late_turns(late_turn(state, mail), mail, n - 1)

late_load : St, St, List(U8) -> St
late_load = |running, saved, bytes| {
	kept = saved.user.orbs.fold([], |l, _, o| l.append(saved_and_loaded(o)))
	got = Reload.game(running, {
		fresh: new_world,
		read: |base| {
			sim = base.user.sim.resume(bytes) ?? base.user.sim
			user = { ..base.user, sim, orbs: kept.fold(base.user.orbs, |s, o| s.spawn3(o).0) }
			read : Try(St, [Refused])
			read = Ok(Game.load(base, { user, events: saved.events }, Game.tick(saved)))
			read
		},
		rejoin: [Reload.joints(sim_of, ropes)],
	})
	got ?? crash "refused"
}

expect {
	before = step_to(new_game({}), 30)
	marked = { ..before, user: { ..before.user, sim: before.user.sim.checkpoint() } }
	# No answer comes for six turns, so the snapshot of the step is not there, and the game holds.
	waiting = late_turns(marked, Shut, 6)
	held = late_turn(waiting, Open)
	arrived = late_turn(held, Open)
	bytes = arrived.user.sim.freeze() ?? []
	saved = { ..arrived, user: { ..arrived.user, sim: arrived.user.sim.release() } }
	loaded = late_load(new_game({}), saved, bytes)
	want = held_seen_late(late_turns(saved, Open, 40))
	waiting.user.sim.awaiting() and waiting.user.sim.freeze() == Err(NotReady) and !bytes.is_empty()
		and loaded.user.sim.resumed() and Game.tick(loaded) == Game.tick(saved) and held_seen_late(late_turns(loaded, Open, 40)) == want
}

held_seen_late : St -> List((Phys.Pose, Body.Vec, Try(Phys.Body, [Waits])))
held_seen_late = |s| s.user.orbs.fold([], |l, _, o| l.append((o.body.at, o.body.v, o.body.id())))
