import phys.Phys
import phys.Sim
import phys.Wire
import rb.Game
import rb.Store
import Body
import Loop
import Slow
import Tie

## The entities of a store and their bodies in a physics world. `phases` puts all phases of the
## world around those of the game, with one line for each store:
##
##     stores: [Game.store3("crates", crates), Game.store3("players", players)],
##     phases: Bodies.phases(sim, touch, [
##         Bodies.pair("crates", crates, sim),
##         Bodies.pair("players", players, sim),
##     ], [
##         .. the rules, the steps of the entities, the events ..
##     ]),
##
## A game that needs another order writes the phases itself: `Loop.contacts`, `follow` for each
## store, its own phases, `drive` for each store, `Loop.seal`.
##
## An entity that waits for a body (`Body.new`, or a load) gets one in the next of the two
## phases, however it came into the store. When the world is full, it waits on. An entity that is
## dead in `drive` loses its body in the same step. If one of the two phases is missing, the game
## stops with a message in the first or second step that has an entity.
##
## The entity has the methods `body : e -> Body`, `with_body : e, Body -> e` and
## `spec : e -> Phys.Spec`. `spec` can leave the pose to the engine: the body starts at `body.at`.
Bodies :: [].{

	## The two phases of a store.
	Pair(w, i, ev, c, x) : { follow : Game.Phase(w, i, ev, c, x), drive : Game.Phase(w, i, ev, c, x) }

	## `follow` and `drive` for the store `name`.
	pair : Str, Game.Lens(w, Store(e), Store(e), Store(e)), Game.Lens(w, Sim(b), Store(e), Store(e)) -> Bodies.Pair(w, i, ev, c, x)
		where [e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec, e.alive : e -> Bool]
	pair = |name, all, sim| { follow: Bodies.follow("follow ${name}", all, sim), drive: Bodies.drive("drive ${name}", all, sim) }

	## All phases of a game with one physics world: `Loop.contacts` with `touch`, `follow` for
	## each store, `rules`, `drive` for each store, `Loop.seal`.
	phases : Game.Lens(w, Sim(b), Loop.Lent(p, m, k), Loop.Lent(p, m, k)), (Game.World(w, ev, c), Game.Ctx(i), Phys.Event -> Game.World(w, ev, c)), List(Bodies.Pair(w, i, ev, c, Loop.Lent(p, m, k))), List(Game.Phase(w, i, ev, c, Loop.Lent(p, m, k))) -> List(Game.Phase(w, i, ev, c, Loop.Lent(p, m, k)))
		where [
			b.send : b, p, U64, List(U8) -> (b, p),
			b.take : b, m, Sim.Seen, (Sim.Seen, Wire.Arrival, src -> Sim.Seen) -> (b, Sim.Seen),
			src.u32_at : src, U64 -> U32,
		]
	phases = |sim, touch, pairs, rules|
		[Loop.contacts("contacts", sim, touch)]
			.concat(pairs.map(|p| p.follow))
			.concat(rules)
			.concat(pairs.map(|p| p.drive))
			.append(Loop.seal("seal", sim))

	## In `phases`, after `Loop.contacts`: each entity gets the pose, the velocity and the ground
	## flag of its body. A body that is not in the view keeps what it has.
	follow : Str, Game.Lens(w, Store(e), Store(e), Store(e)), Game.Lens(w, Sim(b), Store(e), Store(e)) -> Game.Phase(w, i, ev, c, x)
		where [e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec]
	follow = |name, all, sim| Game.run(name, |g, _| both(g, all, sim, |s, list| {
		velocities = s.config().out.velocities
		list.each_with({ name, velocities }, { r: {}, q: s, pad: [] }, |_, e, c, _, world| follow_one(e, c, world))
	}))

	## In `phases`, after all steps that ask a body for something and before `Loop.seal`.
	drive : Str, Game.Lens(w, Store(e), Store(e), Store(e)), Game.Lens(w, Sim(b), Store(e), Store(e)) -> Game.Phase(w, i, ev, c, x)
		where [e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec, e.alive : e -> Bool]
	drive = |name, all, sim| Game.run(name, |g, _| both(g, all, sim, |s, list|
		list.each_with(name, { r: {}, q: s, pad: [] }, |_, e, n, _, world| drive_one(e, n, world))))

	## In `stores`, for a game that can kill an entity in a phase after `drive`: the body goes in
	## the batch of the next step. `Game.store3` is enough for other games.
	store : Str, Game.Lens(w, Store(e), U64, Store.Found(e)), Game.Lens(w, Sim(b), {}, {}) -> Game.Part(w, ev, c)
		where [e.pose3 : e -> Store.Pose3, e.alive : e -> Bool, e.body : e -> Body]
	store = |name, all, sim| Game.store_gone3(name, all, Bodies.gone(sim))

	## The hook of `store`, for `Game.store_gone` in 2D or for a hook of the game that does more.
	gone : Game.Lens(w, Sim(b), {}, {}) -> (Game.World(w, ev, c), Store.Id, e -> Game.World(w, ev, c))
		where [e.body : e -> Body]
	gone = |sim| |g, _, e| match e.body().id() {
		Ok(id) => g.over(sim, |s| s.remove(id))
		Err(_) => g
	}

	## A new entity that has its body at once. It is not made when the world is full. With
	## `World.spawn3`, it waits for room.
	spawn : Game.World(w, ev, c), Game.Lens(w, Store(e), {}, {}), Game.Lens(w, Sim(b), e, Try(e, [Full])), e -> Game.World(w, ev, c)
		where [e.pose3 : e -> Store.Pose3, e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec]
	spawn = |g, all, sim, item| {
		(g2, made) = g.through(sim, item, |s, e| link(e, "Bodies.spawn", s, Fresh))
		match made {
			Ok(e) => g2.spawn3(all, e)
			Err(Full) => g2
		}
	}

	## `spawn` for an entity on a joint, such as a lamp on a rope. `joint` makes the joint for the
	## body of the entity, and `hold` gives the entity the handle. The entity is not made when
	## the world has no room for the body or for the joint.
	spawn_joined : Game.World(w, ev, c), Game.Lens(w, Store(e), {}, {}), Game.Lens(w, Sim(b), e, Try(e, [Full])), e, { joint : Phys.Body -> Phys.JointSpec, hold : e, Phys.Joint -> e } -> Game.World(w, ev, c)
		where [e.pose3 : e -> Store.Pose3, e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec]
	spawn_joined = |g, all, sim, item, { joint, hold }| {
		(g2, made) = g.through(sim, item, |s, e| {
			(s2, linked) = link(e, "Bodies.spawn_joined", s, Fresh)
			match linked {
				Ok(e2) => joined(s2, e2, joint, hold)
				Err(Full) => (s2, Err(Full))
			}
		})
		match made {
			Ok(e) => g2.spawn3(all, e)
			Err(Full) => g2
		}
	}

	## After a load into a world with a new `Sim`: a body for each entity that waits, at its pose
	## and with its velocity. The next step does the same, so this is for a game that needs the
	## handles before it, such as for joints.
	embody : Game.World(w, ev, c), Game.Lens(w, Store(e), Store(e), Store(e)), Game.Lens(w, Sim(b), Store(e), Store(e)) -> Game.World(w, ev, c)
		where [e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec]
	embody = |g, all, sim| both(g, all, sim, |s, list|
		list.each_with({}, { r: {}, q: s, pad: [] }, |_, e, _, _, world| {
			kept = adopted(e, world)
			match kept.body().tie {
				Has(_) => (kept, world)
				_ => link_or_wait(kept, "Bodies.embody", world, Fresh)
			}
		}))
}

# An entity with a body, on its joint. Without room for the joint, the body goes too.
joined : Sim(b), e, (Phys.Body -> Phys.JointSpec), (e, Phys.Joint -> e) -> (Sim(b), Try(e, [Full])) where [e.body : e -> Body]
joined = |sim, e, joint, hold|
	match e.body().id() {
		Err(_) => (sim, Err(Full))
		Ok(id) => {
			(sim2, made) = sim.join(joint(id))
			match made {
				Ok(handle) => (sim2, Ok(hold(e, handle)))
				Err(Full) => (sim2.remove(id), Err(Full))
				Err(Gone) => crash "Bodies.spawn_joined: the other body of the joint is not in the world"
				Err(Unsupported(why)) => crash "Bodies.spawn_joined: the physics world cannot hold the joint: ${why}"
			}
		}
	}

# Change a store and the physics world together. The store leaves the record for that time, with
# an empty one in its place, because a lens gives one field at a time.
both : Game.World(w, ev, c), Game.Lens(w, Store(e), Store(e), Store(e)), Game.Lens(w, Sim(b), Store(e), Store(e)), (Sim(b), Store(e) -> (Store(e), Sim(b))) -> Game.World(w, ev, c)
both = |g, all, sim, f| {
	(g1, taken) = g.through(all, Store.with_capacity(0), |s, empty| (empty, s))
	(g2, changed) = g1.through(sim, taken, |s, list| {
		(list2, s2) = f(s, list)
		(s2, list2)
	})
	g2.through(all, changed, |empty, s| (s, empty)).0
}

follow_one : e, { name : Str, velocities : Bool }, Sim(b) -> (e, Sim(b))
	where [e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec]
follow_one = |saved, { name, velocities }, sim| {
	e = adopted(saved, sim)
	b = e.body()
	match b.tie {
		Has({ id, stage }) => {
			match stage {
				Followed => crash "${name}: the bodies were followed in the step before and not driven. Put `Bodies.drive` for this store into `phases`, once, before `Loop.seal`"
				Dead => crash "${name}: a dead entity is still in its store. Put the store into the `stores` of the spec"
				_ => {}
			}
			at = sim.pose(id) ?? b.at
			grounded = sim.grounded(id) ?? b.grounded
			moved = if velocities {
				match sim.velocity(id) {
					Ok(u) => { ..b, at, grounded, v: { x: u.vx, y: u.vy, z: u.vz }, spin: { x: u.wx, y: u.wy, z: u.wz } }
					Err(_) => { ..b, at, grounded }
				}
			} else {
				{ ..b, at, grounded }
			}
			(e.with_body(moved.linked(id, Followed)), sim)
		}
		_ => link_or_wait(e, name, sim, Followed)
	}
}

drive_one : e, Str, Sim(b) -> (e, Sim(b))
	where [e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec, e.alive : e -> Bool]
drive_one = |saved, name, sim| {
	e = adopted(saved, sim)
	b = e.body()
	match b.tie {
		Has({ id, stage }) => {
			if stage == Driven {
				crash "${name}: the bodies were driven in the step before and did not follow since. Put `Bodies.follow` for this store into `phases`, once, after `Loop.contacts`"
			}
			if e.alive() {
				(e.with_body({ ..b, ask: Rest }.linked(id, Driven)), asked(sim, id, b))
			} else {
				(e.with_body(b.linked(id, Dead)), sim.remove(id))
			}
		}
		_ => if e.alive() link_driven(e, name, sim) else (e, sim)
	}
}

asked : Sim(b), Phys.Body, Body -> Sim(b)
asked = |sim, id, b| match b.ask {
	Do(what) => sim.drive(id, what)
	Rest => sim
}

# A body for an entity that came in this step, with what it asks already.
link_driven : e, Str, Sim(b) -> (e, Sim(b)) where [e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec]
link_driven = |e, name, sim| {
	(e2, sim2) = link_or_wait(e, name, sim, Driven)
	b = e2.body()
	match b.id() {
		Ok(id) => (e2.with_body({ ..b, ask: Rest }), asked(sim2, id, b))
		Err(_) => (e2, sim2)
	}
}

link_or_wait : e, Str, Sim(b), Tie.Stage -> (e, Sim(b)) where [e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec]
link_or_wait = |e, name, sim, stage| {
	(sim2, made) = link(e, name, sim, stage)
	(made ?? e, sim2)
}

# An entity of a save keeps its body in a world that resumed from that save.
adopted : e, Sim(b) -> e where [e.body : e -> Body, e.with_body : e, Body -> e]
adopted = |e, sim| {
	b = e.body()
	match b.tie {
		Saved({ id, stage, .. }) => if (sim.resumed() and sim.shape(id).is_ok()) e.with_body(b.linked(id, stage)) else e
		_ => e
	}
}

is_loaded : Tie -> Bool
is_loaded = |tie| match tie {
	Loaded(_) => True
	Saved(_) => True
	_ => False
}

# The entity with a body of its own, from its `spec`, at the pose that its `Body` has.
link : e, Str, Sim(b), Tie.Stage -> (Sim(b), Try(e, [Full])) where [e.body : e -> Body, e.with_body : e, Body -> e, e.spec : e -> Phys.Spec]
link = |e, name, sim, stage| {
	b = e.body()
	wanted = e.spec()
	# A loaded body goes on with the velocity that the world gave it. Without `out.velocities`
	# the world gave none, and only the spec can know it.
	velocity = if sim.config().out.velocities and is_loaded(b.tie) {
		{ vx: b.v.x, vy: b.v.y, vz: b.v.z, wx: b.spin.x, wy: b.spin.y, wz: b.spin.z }
	} else {
		Phys.velocity_of(wanted)
	}
	spec : Phys.Spec
	spec = { ..wanted, at: b.at, velocity }
	(sim2, added) = sim.add(spec)
	match added {
		Ok(id) => {
			started = { ..b, v: { x: velocity.vx, y: velocity.vy, z: velocity.vz }, spin: { x: velocity.wx, y: velocity.wy, z: velocity.wz } }
			(sim2, Ok(e.with_body(started.linked(id, stage))))
		}
		Err(Full) => (sim2, Err(Full))
		Err(Unsupported(why)) => crash "${name}: the physics world cannot hold the `spec` of an entity: ${why}"
	}
}

# ------------------------------------------------------------ tests

# A crate falls. `kick` is what its step asks. It dies in the step `dies`, before or after `drive`.
Crate := { body : Body, kick : F32, dies : [Never, Early(U64), Late(U64)], hp : U32 }.{
	encoder_for : _
	parser_for : _

	body : Crate -> Body
	body = |c| c.body

	with_body : Crate, Body -> Crate
	with_body = |c, b| { ..c, body: b }

	spec : Crate -> Phys.Spec
	spec = |_| Phys.solid(Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), Phys.identity)

	pose3 : Crate -> Store.Pose3
	pose3 = |c| c.body.at

	alive : Crate -> Bool
	alive = |c| c.hp > 0
}

W : { sim : Sim(Slow), crates : Store(Crate) }

X : Loop.Lent({}, Slow.Mail, {})

crates : Game.Lens(W, Store(Crate), b, c)
crates = |w, b, f| {
	(a, c) = f(w.crates, b)
	({ ..w, crates: a }, c)
}

sim_of : Game.Lens(W, Sim(Slow), b, c)
sim_of = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

test_spec : Game.Spec(W, List(Crate), {}, [Nothing], X)
test_spec = {
	step_ns: 16666667,
	max_steps: 1,
	events: 4,
	cues: { room: 4, window: 0 },
	stores: [Bodies.store("crates", crates, sim_of)],
	phases: [
		Loop.contacts("contacts", sim_of, |g, _, _| g),
		Bodies.follow("follow", crates, sim_of),
		Game.each("kick", crates, |c, _| if (c.kick == 0) c else { ..c, body: c.body.do(Kick({ ix: c.kick, iy: 0, iz: 0 })), kick: 0 }),
		Game.each("die early", crates, |c, ctx| if (c.dies == Early(ctx.tick)) { ..c, hp: 0 } else c),
		Game.run("spawn", |g, ctx| ctx.input.fold(g, |acc, c| acc.spawn3(crates, c))),
		Bodies.drive("drive", crates, sim_of),
		Game.each("die late", crates, |c, ctx| if (c.dies == Late(ctx.tick)) { ..c, hp: 0 } else c),
		Loop.seal("seal", sim_of),
	],
	huds: [],
	merge: |a, b| a.concat(b),
}

crate_at : F32 -> Crate
crate_at = |x| { body: Body.new({ ..Phys.identity, x, y: 9 }), kick: 0, dies: Never, hp: 1 }

test_config : U32 -> Phys.Config
test_config = |n| { ..Phys.config(n), out: { poses: All, velocities: True } }

world_of : U32, List(Crate) -> W
world_of = |capacity, list| {
	empty : Store(Crate)
	empty = Store.with_capacity3(8)
	{ sim: Slow.start(test_config(capacity)), crates: list.fold(empty, |s, c| s.spawn3(c).0) }
}

# The world after one step for each input.
after_steps : W, List(List(Crate)) -> W
after_steps = |w, inputs| inputs.fold(Game.start(test_spec, w), |state, input| Game.one(test_spec, state, input, Loop.lend({}, Open, Vsync, {}, [])).0).user

bodies_of : W -> List(Body)
bodies_of = |w| w.crates.fold([], |l, _, c| l.append(c.body))




# An entity of the first store and one that a step spawns: each gets one body, and falls.
expect {
	w = after_steps(world_of(8, [crate_at(1)]), [[crate_at(5)], [], []])
	falls = bodies_of(w).map(|b| (b.at.x, b.at.y < 9, b.v.y < 0, b.id().is_ok()))
	changes = Slow.changes(w.sim)
	falls == [(1, True, True, True), (5, True, True, True)] and changes == [{ added: [0, 1], removed: [] }, { added: [], removed: [] }, { added: [], removed: [] }]
}

# The entity has the pose of the view.
expect {
	w = after_steps(world_of(8, [crate_at(1)]), [[], [], [], []])
	bodies_of(w).map(|b| Ok(b.at)) == bodies_of(w).map(|b| w.sim.pose(b.id() ?? Phys.Body.make(9, 9)))
}

# What an entity asks is handed over once, also in the step that gives it its body.
expect {
	old = bodies_of(after_steps(world_of(8, [{ ..crate_at(0), kick: 2 }]), [[], [], []]))
	new = bodies_of(after_steps(world_of(8, []), [[{ ..crate_at(0), body: Body.new(Phys.identity).do(Kick({ ix: 2, iy: 0, iz: 0 })) }], [], []]))
	old.map(|b| (b.v.x > 1.9 and b.v.x < 2.1, b.ask)) == [(True, Rest)] and new.map(|b| (b.v.x > 1.9 and b.v.x < 2.1, b.ask)) == [(True, Rest)]
}

# An entity that dies before `drive` loses its body in the batch of the same step, one that dies
# after it in the next batch. Each body goes once.
expect {
	w = after_steps(world_of(8, [{ ..crate_at(0), dies: Early(2) }, { ..crate_at(3), dies: Late(2) }, crate_at(6)]), [[], [], [], []])
	Slow.changes(w.sim).map(|c| c.removed) == [[], [0], [1], []] and w.crates.len() == 1
}

# An entity that is dead before it had a body gets none.
expect {
	w = after_steps(world_of(8, []), [[{ ..crate_at(0), hp: 0 }], []])
	Slow.changes(w.sim).all(|c| c.added == []) and w.crates.len() == 0
}

# In a full world, an entity waits until there is room, and then falls from its own place.
expect {
	full = after_steps(world_of(1, [{ ..crate_at(0), dies: Early(2) }, crate_at(4)]), [[]])
	later = after_steps(world_of(1, [{ ..crate_at(0), dies: Early(2) }, crate_at(4)]), [[], [], [], []])
	bodies_of(full).map(|b| b.id().is_ok()) == [True, False]
		and bodies_of(later).map(|b| (b.id(), b.at.x, b.at.y < 9)) == [(Ok(Phys.Body.make(0, 1)), 4, True)]
}

# `spawn` gives the body at once, and makes nothing in a full world.
expect {
	spec : Game.Spec(W, List(Crate), {}, [Nothing], X)
	spec = { ..test_spec, phases: [Game.run("spawn", |g, ctx| ctx.input.fold(g, |acc, c| Bodies.spawn(acc, crates, sim_of, c)))] }
	(state, _) = Game.one(spec, Game.start(spec, world_of(1, [])), [crate_at(1), crate_at(2)], Loop.lend({}, Open, Vsync, {}, []))
	bodies_of(state.user).map(|b| (b.id(), b.at.x)) == [(Ok(Phys.Body.make(0, 0)), 1)]
}

# `phases` and `pair` run the phases in the order that `test_spec` writes out.
expect {
	# A rule that counts the steps in which it sees the crate below its start.
	sees : Game.Phase(W, List(Crate), {}, [Nothing], X)
	sees = Game.each("sees", crates, |c, _| if (c.body.at.y < 9) { ..c, hp: c.hp + 1 } else c)
	rules = [sees].concat(test_spec.phases.drop_first(2).take_first(3))
	spec : Game.Spec(W, List(Crate), {}, [Nothing], X)
	spec = { ..test_spec, phases: Bodies.phases(sim_of, |g, _, _| g, [Bodies.pair("crates", crates, sim_of)], rules) }
	run = |s| [[], [], [], []].fold(Game.start(s, world_of(8, [{ ..crate_at(1), kick: 2, dies: Early(3) }, crate_at(5)])), |state, input| Game.one(s, state, input, Loop.lend({}, Open, Vsync, {}, [])).0).user
	made = run(spec)
	wanted = run({ ..test_spec, phases: test_spec.phases.take_first(2).concat(rules).concat([Bodies.drive("drive", crates, sim_of), Loop.seal("seal", sim_of)]) })
	facts = |w| w.crates.fold([], |l, _, c| l.append((c.hp, c.body.at, c.body.v, c.body.id())))
	facts(made) == facts(wanted) and Slow.changes(made.sim) == Slow.changes(wanted.sim) and bodies_of(made).len() == 1
}

# `spawn_joined` gives the entity its body and the handle of its joint. Without room for the body
# or for the joint, nothing is made, and no body is left behind.
expect {
	hung : U32, U32 -> W
	hung = |capacity, joints| {
		spec : Game.Spec(W, List(Crate), {}, [Nothing], X)
		spec = { ..test_spec, phases: [Game.run("spawn", |g, ctx| ctx.input.fold(g, |acc, c| Bodies.spawn_joined(acc, crates, sim_of, c, { joint: test_rope, hold: |e, joint| { ..e, hp: 100 + joint.slot() } })))] }
		start : W
		start = { sim: Slow.start({ ..test_config(capacity), joints_cap: joints }), crates: Store.with_capacity3(8) }
		Game.one(spec, Game.start(spec, start), [crate_at(1), crate_at(2), crate_at(3)], Loop.lend({}, Open, Vsync, {}, [])).0.user
	}
	seen = |w| w.crates.fold([], |l, _, c| l.append((c.hp, c.body.id(), c.body.at.x)))
	first = (100, Ok(Phys.Body.make(0, 0)), 1)
	second = (101, Ok(Phys.Body.make(1, 0)), 2)
	in_world = |w| [0.U32, 1, 2].count_if(|i| [0.U32, 1, 2].any(|gen| w.sim.shape(Phys.Body.make(i, gen)).is_ok()))
	seen(hung(2, 8)) == [first, second] and seen(hung(8, 2)) == [first, second] and in_world(hung(8, 2)) == 2
}

test_rope : Phys.Body -> Phys.JointSpec
test_rope = |held| { a: held, b: World, on_a: Phys.identity, on_b: Phys.identity, kind: Rope({ min: 0, max: 1, spring: Hard }), collide: False, break_at: Never }

saved_and_loaded : Crate -> Crate
saved_and_loaded = |c| {
	back : Try(Crate, [InvalidJson(Str)])
	back = Json.parse(Json.to_str_try(c) ?? crash "the crate cannot be saved")
	back ?? crash "the crate does not load"
}

# A load: each entity gets a body at its pose with its velocity, by `embody` or in the next step.
# The handles of the old world are not used.
expect {
	before = after_steps(world_of(8, [{ ..crate_at(1), kick: 2 }, crate_at(4)]), [[], [], [], []])
	kept = before.crates.fold([], |l, _, c| l.append(saved_and_loaded(c)))
	loaded = world_of(8, kept)
	spec : Game.Spec(W, List(Crate), {}, [Nothing], X)
	spec = { ..test_spec, phases: [Game.run("load", |g, _| Bodies.embody(Bodies.embody(g, crates, sim_of), crates, sim_of)), Loop.seal("seal", sim_of)] }
	made = Game.one(spec, Game.start(spec, loaded), [], Loop.lend({}, Open, Vsync, {}, [])).0.user
	next = after_steps(loaded, [[], []])
	waits = bodies_of(loaded).all(|b| b.id() == Err(Waits))
	still_there = |a, b| a.at == b.at and a.v == b.v and a.spin == b.spin
	same = List.map2(bodies_of(before), bodies_of(made), still_there).all(|ok| ok)
	moves = List.map2(bodies_of(before), bodies_of(next), |a, b| (b.at.x - a.at.x - a.v.x / 60).abs() < 0.001 and b.at.y < a.at.y and b.v.y < a.v.y).all(|ok| ok)
	waits and same and moves and Slow.changes(made.sim) == [{ added: [0, 1], removed: [] }] and (bodies_of(before).get(0) ?? Body.new(Phys.identity)).v.x > 1.9
}

# Without `out.velocities`, a loaded entity starts with the velocity of its spec.
expect {
	fast : F32 -> Sim(Slow)
	fast = |_| Slow.start(Phys.config(4))
	Thrown.first_v(Thrown.({ body: { ..Body.new(Phys.identity), tie: Loaded(0) } }), fast(0)) == 7
		and Thrown.first_v(Thrown.({ body: { ..Body.new(Phys.identity), tie: Loaded(0) } }), Slow.start(test_config(4))) == 0
		and Thrown.first_v(Thrown.({ body: Body.new(Phys.identity) }), Slow.start(test_config(4))) == 7
}

Thrown := { body : Body }.{
	body : Thrown -> Body
	body = |t| t.body

	with_body : Thrown, Body -> Thrown
	with_body = |_, b| { body: b }

	spec : Thrown -> Phys.Spec
	spec = |_| { ..Phys.solid(Sphere({ r: 1 }), Phys.identity), velocity: { ..Phys.still, vx: 7 } }

	first_v : Thrown, Sim(Slow) -> F32
	first_v = |t, world| match link(t, "test", world, Fresh).1 {
		Ok(made) => made.body.v.x
		Err(_) => -1
	}
}

# The handle that a save held means nothing in a world that did not resume from it, also when a
# body of that world has the same handle.
expect {
	world = Slow.start(test_config(4)).add(Phys.solid(Sphere({ r: 1 }), Phys.identity)).0
	held : Thrown
	held = Thrown.({ body: { ..Body.new(Phys.identity), tie: Saved({ id: Phys.Body.make(0, 0), stage: Driven, asks: 0 }) } })
	world.shape(Phys.Body.make(0, 0)).is_ok() and adopted(held, world).body.id() == Err(Waits)
}
