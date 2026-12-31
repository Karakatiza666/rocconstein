import phys.Phys
import phys.Sim
import phys.Wire
import rb.Game
import rb.Store
import Link
import Replay
import Slow

## Physics worlds as phases of the spec. A step has them in this order:
##
## | Phase | Work |
## | --- | --- |
## | `contacts` | take the results, hold the step until the world is ready, give out its events |
## | `Bodies.follow` | the entities get the poses of their bodies |
## | the phases of the game | rules, entities, events |
## | `Bodies.drive`, or `drive` | what the entities ask of their bodies |
## | `Owners.fill` | which entity a new body belongs to |
## | `Mirror.phase` | proxies in a cosmetic world |
## | `seal` | the batch of the step goes to the backend |
## | `effects` | the whole step of a cosmetic world |
##
## A game with several gameplay worlds has `contacts` and `seal` for each.
Loop :: [].{

	## What a frame lends to its steps. `post`: the command encoder. `mail`: the arrivals of the
	## frame. `cache`: what else the phases of the game need and a rollback must not touch, such as
	## streamed cells (`Game.run_with`). The rest is the room of the engine.
	Lent(p, m, k) : { post : p, mail : m, kind : [Vsync, Arrival(U32)], cache : k, events : List(Phys.Event), go : Bool, view : U64, lost : Bool, step : U64 }

	## `events`: an empty list with room for the events of one step. Give the `events` of the last
	## turn, so that no turn makes a new list.
	lend : p, m, [Vsync, Arrival(U32)], k, List(Phys.Event) -> Loop.Lent(p, m, k)
	lend = |post, mail, kind, cache, events| { post, mail, kind, cache, events, go: True, view: 0, lost: False, step: 0 }

	## The first phase of a gameplay world. The step waits until the world has the result that it
	## needs (`Game.held`). `react` gets each event of the results since the last step, once.
	contacts : Str, Game.Lens(w, Sim(b), Loop.Lent(p, m, k), Loop.Lent(p, m, k)), (Game.World(w, ev, c), Game.Ctx(i), Phys.Event -> Game.World(w, ev, c)) -> Game.Phase(w, i, ev, c, Loop.Lent(p, m, k))
		where [
			b.take : b, m, Sim.Seen, (Sim.Seen, Wire.Arrival, src -> Sim.Seen) -> (b, Sim.Seen),
			src.u32_at : src, U64 -> U32,
		]
	contacts = |name, sim, react| Game.custom(
		{
			name,
			turn: |w, x| turn_of(sim, w, x),
			ready: |w, x, _| ready_of(sim, w, x, Replay.none),
			run: |g, x, ctx| {
				(g2, y) = gate_of(sim, g, x, Replay.none)
				(react_all(g2, react, ctx, y.events, 0), y)
			},
		},
	)

	## `contacts` for a world with the latency `WhenReady`, whose steps read a view that depends on
	## the time of the results. The world of the game keeps a `Replay`, which notes the view of each
	## step. With a note of an earlier run, the steps read the same views as in that run.
	contacts_noted : Str, Game.Lens(w, Sim(b), Loop.Lent(p, m, k), Loop.Lent(p, m, k)), Game.Lens(w, Replay, {}, {}), (w -> Replay), (Game.World(w, ev, c), Game.Ctx(i), Phys.Event -> Game.World(w, ev, c)) -> Game.Phase(w, i, ev, c, Loop.Lent(p, m, k))
		where [
			b.take : b, m, Sim.Seen, (Sim.Seen, Wire.Arrival, src -> Sim.Seen) -> (b, Sim.Seen),
			src.u32_at : src, U64 -> U32,
		]
	contacts_noted = |name, sim, note, read_note, react| Game.custom(
		{
			name,
			turn: |w, x| turn_of(sim, w, x),
			ready: |w, x, _| ready_of(sim, w, x, read_note(w)),
			run: |g, x, ctx| {
				(g2, y) = gate_of(sim, g, x, g.read(read_note))
				view = y.view
				lost = y.lost
				# The step of the `Sim`, not `ctx.tick`: after a load, the `Sim` counts from 1.
				step = y.step
				g3 = g2.over(note, |n| n.push_new(step, view, lost))
				(react_all(g3, react, ctx, y.events, 0), y)
			},
		},
	)

	## For entities that hold a `Phys.Body` and no `Body`: `f` for each entity, with the world.
	drive : Str, Game.Lens(w, Sim(b), Store.Both(Store(e), {}), {}), (w -> Store(e)), (Sim(b), Store.Id, e -> Sim(b)) -> Game.Phase(w, i, ev, c, x)
	drive = |name, sim, store, f| Game.run(
		name,
		|g, _| g.through(sim, { r: g.read(store), q: {}, pad: [] }, |s, { r: all, .. }| (all.fold(s, f), {})).0,
	)

	## The last phase of a gameplay world: hand over what this step asked of it.
	seal : Str, Game.Lens(w, Sim(b), Loop.Lent(p, m, k), Loop.Lent(p, m, k)) -> Game.Phase(w, i, ev, c, Loop.Lent(p, m, k))
		where [
			b.send : b, p, U64, List(U8) -> (b, p),
			b.take : b, m, Sim.Seen, (Sim.Seen, Wire.Arrival, src -> Sim.Seen) -> (b, Sim.Seen),
			src.u32_at : src, U64 -> U32,
		]
	seal = |name, sim| Game.run_with(
		name,
		|g, x, _| g.through(sim, x, |s, { post, mail, kind, cache, events, go, view, lost, step }| {
			(s2, post2) = Link.seal(s, post, mail)
			(s2, { post: post2, mail, kind, cache, events, go, view, lost, step })
		}),
	)

	## The whole step of a cosmetic world, after `seal`. It never holds the game: without its
	## result, the world stands still for this step. `react` gets its events, for cues only.
	effects : Str, Game.Lens(w, Sim(b), Loop.Lent(p, m, k), Loop.Lent(p, m, k)), (Game.World(w, ev, c), Game.Ctx(i), Phys.Event -> Game.World(w, ev, c)) -> Game.Phase(w, i, ev, c, Loop.Lent(p, m, k))
		where [
			b.send : b, p, U64, List(U8) -> (b, p),
			b.take : b, m, Sim.Seen, (Sim.Seen, Wire.Arrival, src -> Sim.Seen) -> (b, Sim.Seen),
			src.u32_at : src, U64 -> U32,
		]
	effects = |name, sim, react| Game.custom(
		{
			name,
			turn: |w, x| turn_of(sim, w, x),
			ready: |w, x, _| (w, x, True),
			run: |g, x, ctx| {
				# Not `effects_from`: a second reference to the mail makes the step copy.
				(g2, y) = g.through(sim, x, |s, { post, mail, kind, cache, events, go, view, lost, step }| {
					(s2, post2, found) = Link.fx(s, post, mail, events.clear())
					(s2, { post: post2, mail, kind, cache, events: found, go, view, lost, step })
				})
				(react_all(g2, react, ctx, y.events, 0), y)
			},
		},
	)

	## `effects` for a world whose answers are not in the mail: `from` reads them. A world on the
	## GPU takes the readbacks of the frame, which `RoccoFrame.readbacks` reads.
	effects_from : Str, Game.Lens(w, Sim(b), Loop.Lent(p, m, k), Loop.Lent(p, m, k)), (Loop.Lent(p, m, k) -> n), (Game.World(w, ev, c), Game.Ctx(i), Phys.Event -> Game.World(w, ev, c)) -> Game.Phase(w, i, ev, c, Loop.Lent(p, m, k))
		where [
			b.send : b, p, U64, List(U8) -> (b, p),
			b.take : b, n, Sim.Seen, (Sim.Seen, Wire.Arrival, src -> Sim.Seen) -> (b, Sim.Seen),
			src.u32_at : src, U64 -> U32,
		]
	effects_from = |name, sim, from, react| Game.custom(
		{
			name,
			turn: |w, x| sim(w, x, |s, y| (Link.turn(s, y.kind, from(y)), y)),
			ready: |w, x, _| (w, x, True),
			run: |g, x, ctx| {
				# Taken before the call, which has `x` to itself.
				answers = from(x)
				(g2, y) = g.through(sim, x, |s, { post, mail, kind, cache, events, go, view, lost, step }| {
					(s2, post2, found) = Link.fx(s, post, answers, events.clear())
					(s2, { post: post2, mail, kind, cache, events: found, go, view, lost, step })
				})
				(react_all(g2, react, ctx, y.events, 0), y)
			},
		},
	)
}

turn_of : Game.Lens(w, Sim(b), Loop.Lent(p, m, k), Loop.Lent(p, m, k)), w, Loop.Lent(p, m, k) -> (w, Loop.Lent(p, m, k))
	where [
		b.take : b, m, Sim.Seen, (Sim.Seen, Wire.Arrival, src -> Sim.Seen) -> (b, Sim.Seen),
		src.u32_at : src, U64 -> U32,
	]
turn_of = |sim, w, x| sim(w, x, |s, y| (Link.turn(s, y.kind, y.mail), y))

# `Game.one` runs no `turn`, so a world that cannot run looks into the mail here too.
ready_of : Game.Lens(w, Sim(b), Loop.Lent(p, m, k), Loop.Lent(p, m, k)), w, Loop.Lent(p, m, k), Replay -> (w, Loop.Lent(p, m, k), Bool)
	where [
		b.take : b, m, Sim.Seen, (Sim.Seen, Wire.Arrival, src -> Sim.Seen) -> (b, Sim.Seen),
		src.u32_at : src, U64 -> U32,
	]
ready_of = |sim, w, x, note| {
	(w2, y) = sim(w, x, |s, z| {
		(s2, go) = Link.ready_replay(if (s.can_run()) s else s.take(z.mail), note)
		(s2, { ..z, go })
	})
	go = y.go
	(w2, y, go)
}

gate_of : Game.Lens(w, Sim(b), Loop.Lent(p, m, k), Loop.Lent(p, m, k)), Game.World(w, ev, c), Loop.Lent(p, m, k), Replay -> (Game.World(w, ev, c), Loop.Lent(p, m, k))
gate_of = |sim, g, x, note| g.through(sim, x, |s, { post, mail, kind, cache, events, go, view: _, lost: _, step: _ }| {
	step = s.now()
	(s2, found, lost) = Link.gate_replay(s, note, events.clear())
	view = s2.view_step()
	(s2, { post, mail, kind, cache, events: found, go, view, lost, step })
})

react_all : Game.World(w, ev, c), (Game.World(w, ev, c), Game.Ctx(i), Phys.Event -> Game.World(w, ev, c)), Game.Ctx(i), List(Phys.Event), U64 -> Game.World(w, ev, c)
react_all = |g, f, ctx, events, i|
	match events.get(i) {
		Ok(event) => react_all(f(g, ctx, event), f, ctx, events, i + 1)
		Err(_) => g
	}

# ------------------------------------------------------------ tests

# Two balls touch in a gameplay world, and two in a cosmetic one. `log` has the order of what the
# phases do.
W : { sim : Sim(Slow), fx : Sim(Slow), note : Replay, log : List(Str) }

Y : Loop.Lent(List(U64), Slow.Mail, {})

sim_of : Game.Lens(W, Sim(Slow), b, c)
sim_of = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

fx_of : Game.Lens(W, Sim(Slow), b, c)
fx_of = |w, b, f| {
	(a, c) = f(w.fx, b)
	({ ..w, fx: a }, c)
}

note_of : Game.Lens(W, Replay, b, c)
note_of = |w, b, f| {
	(a, c) = f(w.note, b)
	({ ..w, note: a }, c)
}

wrote : Game.World(W, {}, [Nothing]), Str -> Game.World(W, {}, [Nothing])
wrote = |g, what| g.edit(|w| { ..w, log: w.log.append(what) })

touch : Str -> (Game.World(W, {}, [Nothing]), Game.Ctx(F32), Phys.Event -> Game.World(W, {}, [Nothing]))
touch = |who| |g, _, e| match e {
	Begin(_) => wrote(g, "${who} begin")
	Hit(_) => wrote(g, "${who} hit")
	_ => g
}

spec_with : Game.Phase(W, F32, {}, [Nothing], Y) -> Game.Spec(W, F32, {}, [Nothing], Y)
spec_with = |first| {
	step_ns: 10000000,
	max_steps: 4,
	events: 1,
	cues: { room: 1, window: 0 },
	stores: [],
	phases: [
		first,
		Game.run("rules", |g, ctx| wrote(g.over(sim_of, |s| s.drive(Phys.Body.make(0, 0), Kick({ ix: ctx.input + s.view_step().to_f32() / 10, iy: 0, iz: 0 }))), "rules")),
		Loop.seal("seal", sim_of),
		Loop.effects("effects", fx_of, touch("fx")),
	],
	huds: [],
	merge: |a, _| a,
}

plain_spec : Game.Spec(W, F32, {}, [Nothing], Y)
plain_spec = spec_with(Loop.contacts("contacts", sim_of, touch("sim")))

noted_spec : Game.Spec(W, F32, {}, [Nothing], Y)
noted_spec = spec_with(Loop.contacts_noted("contacts", sim_of, note_of, |w| w.note, touch("sim")))

ball : F32 -> Phys.Spec
ball = |x| { ..Phys.solid(Sphere({ r: 0.5 }), { ..Phys.identity, x, y: 0.5 }), report: True }

two_balls : Phys.Config -> Sim(Slow)
two_balls = |config| Slow.start(config).add(ball(0)).0.add(ball(0.6)).0

fresh : Phys.Config -> W
fresh = |config| { sim: two_balls(config), fx: two_balls({ ..config, class: Cosmetic }), note: Replay.new(8), log: [] }

fixed : Phys.Config
fixed = Phys.config(4)

# Turns at these milliseconds with this mail.
turns : Game.Spec(W, F32, {}, [Nothing], Y), Game.State(W, F32, {}, [Nothing]), List((U64, [Vsync, Arrival(U32)], Slow.Mail)) -> Game.State(W, F32, {}, [Nothing])
turns = |spec, state, list| list.fold(state, |s, (ms, kind, mail)| Game.step(spec, s, { now_ns: ms * 1000000, first: 0, later: 0 }, Loop.lend([], mail, kind, {}, [])).0)

# What the gameplay world and the rules wrote.
sim_log : Game.State(W, F32, {}, [Nothing]) -> List(Str)
sim_log = |s| s.user.log.keep_if(|line| !line.starts_with("fx"))

# A step gives out the events of the step before it, then runs the phases of the game, then the
# cosmetic world with its own events.
expect {
	s = turns(plain_spec, Game.start(plain_spec, fresh(fixed)), [(10, Vsync, Open), (30, Vsync, Open)])
	s.user.log == ["rules", "sim begin", "sim hit", "rules", "fx begin", "fx hit"]
		and s.user.sim.now() == 3 and s.user.fx.now() == 3 and !Game.held(s)
}

# A late world holds the step, and an arrival turn runs it. No contact is lost or comes twice.
expect {
	open = [(10, Vsync, Open), (20, Vsync, Open), (30, Vsync, Open), (40, Vsync, Open)]
	late = [(10, Vsync, Open), (20, Vsync, Shut), (30, Vsync, Shut), (31, Arrival(1), Open), (40, Vsync, Open)]
	slow = Game.start(plain_spec, fresh({ ..fixed, stall_frames: 20 }))
	on_time = turns(plain_spec, Game.start(plain_spec, fresh(fixed)), open)
	held = turns(plain_spec, slow, late.sublist({ start: 0, len: 3 }))
	done = turns(plain_spec, slow, late)
	Game.held(held) and Game.tick(held) == 1 and !Game.held(done) and Game.tick(done) == 3 and Game.tick(on_time) == 3
		and sim_log(done) == sim_log(on_time) and sim_log(done).contains("sim begin")
}

# A cosmetic world that is late does not hold the game.
expect {
	only_fx : Game.Spec(W, F32, {}, [Nothing], Y)
	only_fx = { ..plain_spec, phases: [Loop.effects("effects", fx_of, touch("fx"))] }
	s = turns(only_fx, Game.start(only_fx, fresh(fixed)), [(10, Vsync, Shut), (20, Vsync, Shut), (30, Vsync, Shut)])
	Game.tick(s) == 2 and !Game.held(s) and s.user.fx.now() == 2
}

# `effects_from` takes the answers from the place that `from` reads, and gives the events to `react`.
expect {
	spec : Game.Spec(W, F32, {}, [Nothing], Y)
	spec = { ..plain_spec, phases: [Loop.effects_from("effects", fx_of, |y| y.mail, touch("fx"))] }
	s = turns(spec, Game.start(spec, fresh(fixed)), [(10, Vsync, Open), (30, Vsync, Open)])
	s.user.log == ["fx begin", "fx hit"]
}

# The pen goes through all phases and comes back.
expect Game.one(plain_spec, Game.start(plain_spec, fresh(fixed)), 0, Loop.lend([7], Open, Vsync, {}, [])).1.post == [7]

Stone := { body : Phys.Body }.{
	pose : Stone -> Store.Pose
	pose = |_| { x: 0, y: 0, angle: 0 }
}

Quarry : { sim : Sim(Slow), stones : Store(Stone) }

quarry_sim : Game.Lens(Quarry, Sim(Slow), b, c)
quarry_sim = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ ..w, sim: a }, c)
}

# `drive` runs `f` for each entity.
expect {
	spec : Game.Spec(Quarry, F32, {}, [Nothing], Y)
	spec = { step_ns: 10000000, max_steps: 4, events: 1, cues: { room: 1, window: 0 }, stores: [], phases: [Loop.drive("drive", quarry_sim, |w| w.stones, |s, _, stone| s.remove(stone.body))], huds: [], merge: |a, _| a }
	empty : Store(Stone)
	empty = Store.with_capacity(2)
	stones = empty.spawn({ body: Phys.Body.make(1, 0) }).0
	sim = Game.one(spec, Game.start(spec, { sim: two_balls(fixed), stones }), 0, Loop.lend([], Open, Vsync, {}, [])).0.user.sim
	sim.pose(Phys.Body.make(1, 0)) == Err(Gone) and sim.pose(Phys.Body.make(0, 0)).is_ok()
}

# A world whose steps read the newest view.
when_ready : Phys.Config
when_ready = { ..fixed, latency: WhenReady({ max: 2 }), hash_every: 1, stall_frames: 20 }

inputs : List(F32)
inputs = [0.5, 0, -1, 0, 0.25, 0]

# One step for each input. The mail decides which view the step reads.
recorded : List(Slow.Mail) -> Game.State(W, F32, {}, [Nothing])
recorded = |mails| inputs.map2(mails, |i, m| (i, m)).fold(
	Game.start(noted_spec, fresh(when_ready)),
	|s, (input, mail)| {
		turned = { ..s, user: { ..s.user, sim: Link.turn(s.user.sim, Vsync, mail) } }
		Game.one(noted_spec, turned, input, Loop.lend([], mail, Vsync, {}, [])).0
	},
)

views : Game.State(W, F32, {}, [Nothing]) -> List([At(U64), Free])
views = |s| [1, 2, 3, 4, 5, 6].map(|step| s.user.note.view_at(step))

# The state after the last step. The rules read the view, so other views give another state.
end_hash : Game.State(W, F32, {}, [Nothing]) -> Try(U64, [Gone, NotHashed])
end_hash = |s| Link.turn(s.user.sim, Vsync, Open).hash(6)

# The replay of a run reads the same views and gives the same world, also when all results come at
# once.
expect {
	run = recorded([Open, Shut, Shut, Open, Shut, Shut])
	again = Replay.play(noted_spec, Game.start(noted_spec, { ..fresh(when_ready), note: run.user.note }), inputs, Loop.lend([], Open, Vsync, {}, [])).0
	Game.tick(run) == 6 and Game.tick(again) == 6 and views(again) == views(run)
		and sim_log(again) == sim_log(run) and end_hash(again) == end_hash(run)
}

# A run whose results come at other times is a different one.
expect {
	run = recorded([Open, Shut, Shut, Open, Shut, Shut])
	other = recorded([Open, Open, Open, Open, Open, Open])
	views(run) != views(other) and end_hash(run) != end_hash(other)
}

# `play` stops at a step whose result is not there, and goes on from it with the next mail.
expect {
	start = Game.start(plain_spec, fresh({ ..fixed, stall_frames: 20 }))
	first = Replay.play(plain_spec, start, inputs, Loop.lend([], Shut, Vsync, {}, [])).0
	all = Replay.play(plain_spec, first, inputs, Loop.lend([], Open, Vsync, {}, [])).0
	Game.held(first) and Game.tick(first) == 1 and Game.tick(all) == 6 and !Game.held(all)
}

# A turn takes the results that waited, so its step reads the newest view and not that of step 1.
expect {
	mails = [(10, Vsync, Open), (20, Vsync, Shut), (30, Vsync, Open)]
	turns(noted_spec, Game.start(noted_spec, fresh(when_ready)), mails).user.note.view_at(2) == At(1)
		and turns(noted_spec, Game.start(noted_spec, fresh(when_ready)), [(10, Vsync, Open), (20, Vsync, Shut), (30, Vsync, Shut), (40, Vsync, Open)]).user.note.view_at(3) == At(2)
}

# `contacts_noted` gives out the same events as `contacts`.
expect {
	open = [(10, Vsync, Open), (30, Vsync, Open)]
	noted = turns(noted_spec, Game.start(noted_spec, fresh(fixed)), open)
	sim_log(noted) == sim_log(turns(plain_spec, Game.start(plain_spec, fresh(fixed)), open)) and sim_log(noted).contains("sim begin")
}

# A replay holds a step until the view of its note is there, where a run without a note goes on.
expect {
	run = recorded([Open, Open, Open, Open, Open, Open])
	late = |note| [Open, Shut, Shut].fold(
		Game.start(noted_spec, { ..fresh(when_ready), note }),
		|s, mail| Game.one(noted_spec, s, 0, Loop.lend([], mail, Vsync, {}, [])).0,
	)
	Game.held(late(run.user.note)) and !Game.held(late(Replay.new(8)))
}

# A game on a busy host: turns at uneven times, some before the last one, and mail that comes late.

restless_config : Phys.Config
restless_config = { ..fixed, hash_every: 1, stall_frames: 100 }

restless_world : Phys.Config -> W
restless_world = |config| {
	ground = { ..Phys.solid(Box({ hx: 20, hy: 1, hz: 20 }), { ..Phys.identity, y: -1 }), kind: Static }
	{ ..fresh(config), sim: two_balls(config).add(ground).0 }
}

# Each 80 steps the rules kick a ball up and to the middle of the ground, so that contacts begin
# again.
restless : Game.Spec(W, F32, {}, [Nothing], Y)
restless = {
	..plain_spec,
	phases: [
		Loop.contacts("contacts", sim_of, touch("sim")),
		Game.run("rules", |g, _| g.over(sim_of, |s| if (s.now() % 80 == 0) hop(s) else s)),
		Loop.seal("seal", sim_of),
	],
}

hop : Sim(Slow) -> Sim(Slow)
hop = |s| {
	ball0 = Phys.Body.make(0, 0)
	x = (s.pose(ball0) ?? Phys.identity).x
	s.drive(ball0, Kick({ ix: 0 - x * 0.3, iy: 2, iz: 0 }))
}

random_after : U64 -> U64
random_after = |x| x * 48271 % 2147483647

below : U64, U64 -> U64
below = |random, n| random // 64 % n

Busy : { got : Game.State(W, F32, {}, [Nothing]), want : Game.State(W, F32, {}, [Nothing]), random : U64, now_ms : U64, wrong : U64, held : U64, back : U64 }

# One turn, 0 to 24 ms after the last one or up to 5 ms before it. `want` runs the same steps with
# results that are never late.
busy_turn : Busy -> Busy
busy_turn = |b| {
	r1 = random_after(b.random)
	r2 = random_after(r1)
	r3 = random_after(r2)
	back = below(r1, 8) == 0
	now_ms = if (back) b.now_ms - below(r2, 6) else b.now_ms + below(r2, 25)
	mail = if (below(r1.bitwise_xor(r3), 3) == 0) Open else Shut
	kind = if (back or below(r3, 2) == 0) Vsync else Arrival(1)
	got = turns(restless, b.got, [(now_ms, kind, mail)])
	want = stepped(b.want, Game.tick(got))
	view = got.user.sim.view_step()
	same = Game.tick(got) == 0 or got.user.sim.hash(view) == want.user.sim.hash(view)
	{ got, want, random: r3, now_ms, wrong: b.wrong + (if (same) 0 else 1), held: b.held + (if (Game.held(got)) 1 else 0), back: b.back + (if (back) 1 else 0) }
}

stepped : Game.State(W, F32, {}, [Nothing]), U64 -> Game.State(W, F32, {}, [Nothing])
stepped = |state, tick| {
	var $s = state
	while Game.tick($s) < tick {
		$s = Game.one(restless, $s, 0, Loop.lend([], Open, Vsync, {}, [])).0
	}
	$s
}

# 10,000 turns: the same hashes and the same contacts as with results that are never late.
expect {
	config = { ..restless_config, latency: Fixed(2) }
	start = Game.start(restless, restless_world(config))
	var $b = { got: start, want: start, random: 7, now_ms: 1000, wrong: 0, held: 0, back: 0 }
	var $t = 0
	while $t < 10000 {
		$b = busy_turn($b)
		$t = $t + 1
	}
	$b.wrong == 0 and Game.tick($b.got) > 4000 and $b.held > 1000 and $b.back > 1000
		and sim_log($b.got).len() > 100 and sim_log($b.got) == sim_log($b.want)
}
