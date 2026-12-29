## The backend of a world in a Worker service (`Service`). `send` puts a `Post` record into
## the command list of the frame, so the batch goes out after the frame and nothing waits.
## `take` reads the answers of this port from the frame's mail (`Sim.take(input.mail)`); they
## arrive in a later turn. The pen needs `post` and the mail needs `fold` and `u32_at`, as
## `core.Encoder` and `core.Frame.Arrivals` have them.
##
## A lost or closed service gives lost steps, so the game reads `Lost` from `Sim.gate` and can
## open a new service.
##
## A service serves one world after the other, so a load needs no new service: the loaded
## world takes the backend of the world that runs (`Sim.backend_of`). The answers on their way
## for the old world must not reach the new one. So the stamp of a post holds, above the step, a
## hash of all batches that this port has posted, and `take` leaves out the answers to stamps that
## the world did not post. An answer depends only on these batches. So this holds also for a `Port`
## that the game kept from before the first step, and for a second `Port.new` with the same number:
## the worlds have equal stamps only while they posted equal batches, and then the answers are equal.
import cpu.CpuWorld
import cpu.Inline
import math.Vec3
import phys.Phys
import phys.Sim
import phys.Snapshot
import phys.Wire
import Fake
import Service

Port :: {
	id : U32,
	# The hash of all batches so far.
	chain : U64,
	# The stamps of the last `recent` posts of this world, and how many it posted.
	sent : List(U64),
	posts : U64,
}.{

	## One record of the mail, as `Frame.Arrival`: `tag` is the port and `stamp` the one of the post.
	Mail : { tag : U32, stamp : U64, frame : U64, status : U32, at : U64, len : U32 }

	## The backend of the service with this port number (`Worker.port_id`).
	new : U32 -> Port
	new = |id| { id, chain: 0, sent: [], posts: 0 }

	## The port number.
	port_id : Port -> U32
	port_id = |p| p.id

	## The service runs the CPU world, so the promises are the same.
	caps : Port -> Phys.Caps
	caps = |_| CpuWorld.caps

	## Post the batch of `step`. Its stamp has the step and the hash of all batches.
	send : Port, p, U64, List(U8) -> (Port, p) where [p.post : p, U32, U64, List(U8) -> p]
	send = |{ id, chain, sent, posts }, pen, step, batch| {
		next = hashed(chain, batch, 0)
		stamp = next.shr_zf_wrap(hash_shift).shl_wrap(step_bits).bitwise_or(step)
		first =
			match Wire.next(batch, Wire.first_record) {
				Next(Setup(_), _) => True
				_ => False
			}
		(kept, count) = if (first) (sent.clear(), 0) else (sent, posts)
		({ id, chain: next, sent: noted(kept, count, stamp), posts: count + 1 }, pen.post(id, stamp, batch))
	}

	## The answers of this port in the mail, in order. Other ports are left alone.
	take : Port, m, a, (a, Wire.Arrival, m -> a) -> (Port, a) where [m.fold : m, a, (a, Port.Mail -> a) -> a]
	take = |port, mail, acc, f| {
		{ id, chain, sent, posts } = port
		got = mail.fold(
			acc,
			|a, r|
				if r.tag == id and sent.contains(r.stamp) {
					f(a, { stamp: r.stamp.bitwise_and(step_mask), status: r.status, at: r.at, len: r.len }, mail)
				} else {
					a
				},
		)
		({ id, chain, sent, posts }, got)
	}
}

# The bits of a stamp that hold the step. Above them are the high 21 bits of the hash: the whole
# stamp stays below 2^53, because the web host keeps it in a JavaScript number.
step_bits : U8
step_bits = 32

hash_shift : U8
hash_shift = 43

# More than the posts that can wait for an answer: `Late` has at most 127 steps.
recent : U64
recent = 256

noted : List(U64), U64, U64 -> List(U64)
noted = |sent, count, stamp| if (sent.len() < recent) sent.append(stamp) else sent.set(count % recent, stamp) ?? []

# `hash` with the words of `batch` from the byte `at` on.
hashed : U64, List(U8), U64 -> U64
hashed = |hash, batch, at|
	if at < batch.len() {
		x = hash.bitwise_xor(Wire.word_at(batch, at).to_u64()).plus_wrap(1).times_wrap(0x9E37_79B9_7F4A_7C15)
		hashed(x.bitwise_xor(x.shr_zf_wrap(29)), batch, at + 4)
	} else {
		hash.times_wrap(0xBF58_476D_1CE4_E5B9)
	}

step_mask : U64
step_mask = 0xFFFF_FFFF

# Tests: a fake service loop runs `Service` on the posted bytes and returns the answers as
# mail after `delay` turns. `Inline` is the reference; the views must be the same bits.

conf : Phys.Config
conf = { ..Phys.config(8), hash_every: 1, history: 16, keep: 4, out: { poses: All, velocities: True } }

ball : Phys.Spec
ball = { kind: Dynamic, shape: Sphere({ r: 0.5 }), material: 0, layer: 1, mask: 1, report: True, bullet: False, at: { ..Phys.identity, y: 2.0 } }

slab : Phys.Spec
slab = { ..ball, kind: Static, shape: Box({ hx: 10.0, hy: 1.0, hz: 10.0 }), report: False, at: { ..Phys.identity, y: -1.0 } }

floor : { id : U32, points : List(Vec3.Vec3), triangles : List(U32) }
floor = {
	id: 3,
	points: [{ x: -10.0, y: 0.0, z: -10.0 }, { x: 10.0, y: 0.0, z: -10.0 }, { x: 10.0, y: 0.0, z: 10.0 }, { x: -10.0, y: 0.0, z: 10.0 }],
	triangles: [0, 2, 1, 0, 3, 2],
}

## A config with room for the joints and the loaded ground of `play`.
rigged : Phys.Config
rigged = { ..conf, capacity: 12, joints_cap: 2, geometry_cap: 1 }

## Loaded ground of 4 m by 4 m, a ball and a character that fall on it, and two balls on ropes
## from the world: one holds, and one breaks at its first pull.
rig : Sim(b) -> Sim(b)
rig = |s| {
	flat = Heights({ side: 3, step: 2.0, data: List.repeat(0, 36) })
	(s1, loaded) = s.load(flat)
	match loaded {
		Ok(geometry) => {
			(s2, _) = s1.add({ ..slab, shape: Loaded(geometry), at: { ..Phys.identity, x: 20.0 } })
			(s3, _) = s2.add({ ..ball, at: { ..Phys.identity, x: 21.0, y: 0.7, z: 1.0 }, velocity: { ..Phys.still, vx: 0.5 } })
			(s4, _) = s3.add({ ..ball, kind: Character, shape: Capsule({ r: 0.4, half: 0.5 }), at: { ..Phys.identity, x: 22.5, y: 1.1, z: 2.5 } })
			hang(hang(s4, 30.0, Never), 34.0, Impulse(0.001))
		}
		Err(_) => s1
	}
}

hang : Sim(b), F32, [Never, Impulse(F32)] -> Sim(b)
hang = |s, x, break_at| {
	(s1, added) = s.add({ ..ball, at: { ..Phys.identity, x, y: 4.0 } })
	match added {
		Ok(body) => {
			(s2, _) = s1.join({ a: body, b: World, on_a: Phys.identity, on_b: { ..Phys.identity, x, y: 5.0 }, kind: Rope({ min: 0.0, max: 1.0, spring: Hard }), collide: False, break_at })
			s2
		}
		Err(_) => s1
	}
}

## The script of a game, by gameplay step only. `ground` is the static body of step 1.
play : Sim(b), Phys.Shape -> Sim(b)
play = |s, ground| {
	step = s.now()
	if step == 1 {
		(s1, _) = s.add({ ..slab, shape: ground, at: if (ground == Mesh(3)) Phys.identity else slab.at })
		(s2, _) = s1.add(ball)
		(s3, _) = s2.add({ ..ball, at: { ..Phys.identity, x: 0.3, y: 3.5 } })
		s3
	} else if step == 3 {
		rig(s)
	} else if step == 6 {
		s.drive(Phys.Body.make(1, 0), Kick({ ix: 1.0, iy: 4.0, iz: 0.5 }))
	} else if step == 9 {
		(s1, _) = s.ask({ what: Ray({ dx: 0.0, dy: -1.0, dz: 0.0, len: 20.0 }), from: { ..Phys.identity, y: 10.0 }, mask: 1, at: Now })
		(s2, _) = s1.ask({ what: Overlap({ r: 3.0 }), from: Phys.identity, mask: 1, at: Past(5) })
		s2
	} else if step == 14 {
		s.remove(Phys.Body.make(2, 0))
	} else if step == 20 {
		(s1, _) = s.add({ ..ball, shape: Box({ hx: 0.4, hy: 0.4, hz: 0.4 }), at: { ..Phys.identity, x: -1.0, y: 1.0 } })
		s1
	} else {
		s
	}
}

floats : List(U64), List(F32) -> List(U64)
floats = |l, xs| xs.fold(l, |a, x| a.append(x.to_bits().to_u64()))

body_word : Phys.Body -> U64
body_word = |b| b.slot().to_u64() * 0x1_0000_0000 + b.gen().to_u64()

event_words : List(U64), Phys.Event -> List(U64)
event_words = |l, e|
	match e {
		Begin(p) => l.append(1).append(body_word(p.a)).append(body_word(p.b))
		End(p) => l.append(2).append(body_word(p.a)).append(body_word(p.b))
		Hit(p) => floats(l.append(3).append(body_word(p.a)).append(body_word(p.b)), [p.impulse, p.at.x, p.at.y, p.at.z, p.normal.x, p.normal.y, p.normal.z])
		Broke(j) => l.append(4).append(j.slot().to_u64()).append(j.gen().to_u64())
	}

answer_words : List(U64), [Pending, Ready(Phys.Answer), Gone] -> List(U64)
answer_words = |l, a|
	match a {
		Pending => l.append(10)
		Gone => l.append(11)
		Ready(Miss) => l.append(12)
		Ready(Hit(h)) => floats(l.append(13).append(body_word(h.body)), [h.x, h.y, h.z, h.nx, h.ny, h.nz])
	}

## Everything that gameplay can read after a gate, as words.
view_words : Sim(b) -> List(U64)
view_words = |s| {
	head = [s.now(), s.view_step(), s.hash(s.view_step()) ?? 0]
	posed = s.fold_bodies(
		head,
		|l, body, p| {
			v = s.velocity(body) ?? { vx: 0.0, vy: 0.0, vz: 0.0, wx: 0.0, wy: 0.0, wz: 0.0 }
			ground = if (s.grounded(body) ?? False) 1 else 0
			floats(l.append(body_word(body)).append(ground), [p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw, v.vx, v.vy, v.vz, v.wx, v.wy, v.wz])
		},
	)
	s.fold_events(posed, event_words) |> answer_words(s.answer(0)) |> answer_words(s.answer(1))
}

steps : U64
steps = 40

## The reference: the same script with `Inline`.
reference : Phys.Config, Phys.Shape -> List(List(U64))
reference = |c, ground| {
	var $s = Sim.start(c, Inline.new([floor])) ?? crash "refused"
	var $log = List.with_capacity(steps)
	while $s.now() <= steps {
		(s1, _) = $s.turn(Vsync).take({}).gate()
		$log = $log.append(view_words(s1))
		(s2, _) = play(s1, ground).seal({})
		$s = s2.take({})
	}
	$log
}

## One world in a fake host: a service, its mail in flight and the game's handle.
Run : {
	sim : Sim(Port),
	state : Service,
	flight : List(Fake.Sent),
	log : List(List(U64)),
	turn : U64,
	posts : U64,
	lane : CpuWorld.Lane,
	forked : Bool,
}

opened : Phys.Config, U32 -> Run
opened = |c, id| {
	sim: Sim.start(c, Port.new(id)) ?? crash "refused",
	state: Service.start(Service.start_bytes([floor])) ?? crash "no start",
	flight: [],
	log: [],
	turn: 0,
	posts: 0,
	lane: Service.lane(Service.start_bytes([floor])),
	forked: False,
}

## `opened` with a service that runs each step in parts on the fake host (`Service.here`).
opened_forked : Phys.Config, U32, CpuWorld.Forks -> Run
opened_forked = |c, id, forks| {
	r = opened(c, id)
	{ ..r, state: r.state.with_forks(forks), forked: True }
}

## One turn of the frame loop: the answers due now, at most one gameplay step, then the host
## runs the service on what the frame posted. `others`: mail of other ports.
turn : Run, Phys.Shape, U64, List(Fake.Sent) -> Run
turn = |r, ground, delay, others| {
	t = r.turn + 1
	due = r.flight.keep_if(|m| m.due <= t)
	later = r.flight.keep_if(|m| m.due > t)
	sim = r.sim.turn(Vsync).take(Fake.Mail.new(others.concat(due)))
	if !sim.can_run() {
		(held, _) = sim.gate()
		{ sim: held, state: r.state, flight: later, log: r.log, turn: t, posts: r.posts, lane: r.lane, forked: r.forked }
	} else {
		(s1, _) = sim.gate()
		log = r.log.append(view_words(s1))
		(s2, pen) = play(s1, ground).seal(Fake.Pen.new({}))
		var $state = r.state
		var $flight = later
		var $posts = r.posts
		var $lane = r.lane
		for p in pen.posts() {
			(state, lane, bytes) = if (r.forked) Service.here($state, $lane, p.bytes) else step_of($state, $lane, p.bytes)
			$state = state
			$lane = lane
			$flight = $flight.append({ due: t + delay, tag: p.port, stamp: p.stamp, status: 200, bytes })
			$posts = $posts + 1
		}
		{ sim: s2, state: $state, flight: $flight, log, turn: t, posts: $posts, lane: $lane, forked: r.forked }
	}
}

step_of : Service, CpuWorld.Lane, List(U8) -> (Service, CpuWorld.Lane, List(U8))
step_of = |state, lane, bytes| {
	(state2, answer) = state.step(bytes)
	(state2, lane, answer)
}

## Turns until `steps` gameplay steps ran, at most 400.
ported : Phys.Config, Phys.Shape, U64 -> Run
ported = |c, ground, delay| run_all(opened(c, 5), ground, delay)

run_all : Run, Phys.Shape, U64 -> Run
run_all = |r, ground, delay| {
	var $r = r
	while $r.log.len() < steps and $r.turn < 400 {
		$r = turn($r, ground, delay, [])
	}
	$r
}

## Bounds that fork every step into parts of one pair or one point.
split_all : U64 -> CpuWorld.Forks
split_all = |shuffle| { pairs: 0, points: 0, narrow_chunk: 1, solve_chunk: 1, most: 64, shuffle }

box : Phys.Shape
box = slab.shape

# The reference reads something: bodies move, events come and both asks hit.
expect {
	log = reference(conf, box)
	log.len() == steps and log.get(10) != log.get(30) and log.any(|w| w.contains(13)) and log.any(|w| w.len() > 45)
}

# The script's handles are live ones: the drive and the remove reach their bodies.
expect {
	r = ported(conf, box, 1)
	r.sim.pose(Phys.Body.make(1, 0)).is_ok() and r.sim.pose(Phys.Body.make(2, 0)) == Err(Gone)
}

# Port and Inline give the same bits, with no holds when the answer comes in the next turn.
expect {
	r = ported(conf, box, 1)
	r.log == reference(conf, box) and r.turn == steps and r.sim.hold_count() == 0 and r.posts == steps
}

# A later answer holds the step, never changes it.
expect {
	r = ported(conf, box, 3)
	r.log == reference(conf, box) and r.sim.hold_count() == 2 * (steps - 1)
}

# Fixed(2) holds nothing when the answer takes two turns.
expect {
	c = { ..conf, latency: Fixed(2) }
	r = ported(c, box, 2)
	r.log == reference(c, box) and r.sim.hold_count() == 0
}

# A mesh reaches the service in its start bytes.
expect ported(conf, Mesh(3), 1).log == reference(conf, Mesh(3))

# Joints, loaded geometry and a character in the service: the bits of `Inline`, also in parts.
# The reference has a `Broke` event (4) and a body on the ground.
expect {
	want = reference(rigged, box)
	parts = run_all(opened_forked(rigged, 5, split_all(5)), box, 1)
	ported(rigged, box, 1).log == want and parts.log == want and rig_seen(Sim.start(rigged, Inline.new([floor])) ?? crash "refused") == { broke: 1, grounded: True }
}

rig_seen : Sim(Inline) -> { broke : U64, grounded : Bool }
rig_seen = |sim| {
	var $s = sim
	var $broke = 0.U64
	var $grounded = False
	while $s.now() <= steps {
		(s1, _) = $s.turn(Vsync).take({}).gate()
		$broke = s1.fold_events($broke, |n, e| match e {
			Broke(_) => n + 1
			_ => n
		})
		$grounded = s1.fold_bodies(False, |any, body, _| any or (s1.grounded(body) ?? False))
		(s2, _) = play(s1, box).seal({})
		$s = s2.take({})
	}
	{ broke: $broke, grounded: $grounded }
}

# The mail of another port is not read, also when it comes first with the same stamp.
expect {
	var $r = opened(conf, 5)
	while $r.log.len() < steps and $r.turn < 400 {
		others = $r.flight.map(|m| { ..m, tag: 6, status: 11, bytes: [] })
		$r = turn($r, box, 1, others)
	}
	$r.log == reference(conf, box)
}

# The frame gets the batch, the port and the step.
expect {
	s = opened(conf, 9).sim
	(s1, _) = s.turn(Vsync).take(Fake.Mail.new([])).gate()
	(_, pen) = s1.seal(Fake.Pen.new({}))
	pen.posts().map(|p| (p.port, p.stamp.bitwise_and(step_mask), Wire.batch_head(p.bytes))) == [(9, 1, Ok({ step: 1, epoch: 0 }))] and Port.new(9).port_id() == 9
}

# A lost answer: the step is `Lost`, not a hold forever. Its bytes, here a good result, are
# not read.
expect {
	r = turn(opened(conf, 5), box, 100, [])
	s = r.sim.turn(Vsync).take(Fake.Mail.new(r.flight.map(|m| { ..m, status: 11 })))
	s.gate().1 == Lost({ step: 1, view: 0 })
}

# Snapshot and correction through the mail: the same hashes as `Inline`.
expect {
	r = ported(conf, box, 1)
	(s1, ticket) = r.sim.turn(Vsync).take(Fake.Mail.new(r.flight)).gate().0.snapshot()
	(s2, pen) = s1.seal(Fake.Pen.new({}))
	(state, sent) = serve(r.state, pen)
	(s3, got) = s2.turn(Vsync).take(Fake.Mail.new(sent)).take_snapshot()
	match got {
		Snapshot(snap) => {
			(s4, pen2) = s3.gate().0.correct(steps - 2, snap.bytes).seal(Fake.Pen.new({}))
			(_, sent2) = serve(state, pen2)
			s5 = s4.turn(Vsync).take(Fake.Mail.new(sent2)).gate().0
			ticket == 1 and snap.step == steps + 1 and Snapshot.decode(snap.bytes).is_ok() and s5.view_step() == steps + 2 and s5.hash(steps + 2).is_ok()
		}
		NoSnapshot => False
	}
}

serve : Service, Fake.Pen -> (Service, List(Fake.Sent))
serve = |state, pen| {
	var $state = state
	var $sent = []
	var $lane = Service.lane([])
	for p in pen.posts() {
		(state2, lane2, bytes) = if (state.forks().pairs == 0) Service.here($state, $lane, p.bytes) else step_of($state, $lane, p.bytes)
		$lane = lane2
		$state = state2
		$sent = $sent.append({ due: 0, tag: p.port, stamp: p.stamp, status: 200, bytes })
	}
	($state, $sent)
}

# The steps in parts (the fork path of a host with a pool, docs/design/perf/cpu-physics.md 8.2)
# give the bits of `Inline`: parts in part order, and parts in a shuffled order on new or used
# lanes, with the answers in part order; also with a mesh ground and a later answer.
expect {
	want = reference(conf, box)
	[0, 5, 77].all(|seed| run_all(opened_forked(conf, 5, split_all(seed)), box, 1).log == want)
}

expect run_all(opened_forked(conf, 5, split_all(3)), Mesh(3), 1).log == reference(conf, Mesh(3))

expect {
	r = run_all(opened_forked(conf, 5, split_all(0)), box, 3)
	r.log == reference(conf, box) and r.sim.hold_count() == 2 * (steps - 1)
}

# With the bounds of a pool (`CpuWorld.pooled`), this small world makes no part: `begin` ends
# the batch at once, with the answer of `step`.
expect {
	s = Service.start([]) ?? crash "no start"
	batch = Wire.put_batch_head([], 1, 0)
	(s1, k, parts) = Service.begin(s, batch)
	(_, want) = s.step(batch)
	Service.ended(k) and parts.is_empty() and Service.answer(s1) == want
}

# Snapshot and correction in parts: the same view as the serial service.
expect {
	corrected = |r0| {
		r = run_all(r0, box, 1)
		(s1, _) = r.sim.turn(Vsync).take(Fake.Mail.new(r.flight)).gate().0.snapshot()
		(s2, pen) = s1.seal(Fake.Pen.new({}))
		(state, sent) = serve(r.state, pen)
		(s3, got) = s2.turn(Vsync).take(Fake.Mail.new(sent)).take_snapshot()
		match got {
			Snapshot(snap) => {
				(s4, pen2) = s3.gate().0.correct(steps - 2, snap.bytes).seal(Fake.Pen.new({}))
				(_, sent2) = serve(state, pen2)
				s5 = s4.turn(Vsync).take(Fake.Mail.new(sent2)).gate().0
				view_words(s5)
			}
			NoSnapshot => []
		}
	}
	a = corrected(opened(conf, 5))
	b = corrected(opened_forked(conf, 5, split_all(9)))
	!a.is_empty() and a == b
}

# freeze and resume through the mail.

## Turns until `n` gameplay steps ran, at most 400.
ran : Run, U64, U64 -> Run
ran = |r, delay, n| {
	var $r = r
	while $r.log.len() < n and $r.turn < 400 {
		$r = turn($r, box, delay, [])
	}
	$r
}

## The bytes of the world after step `n`: a checkpoint, then turns until they are there.
frozen_at : Phys.Config, U64, U64 -> (Run, List(U8))
frozen_at = |c, delay, n| {
	before = ran(opened(c, 5), delay, n - 1)
	var $r = ran({ ..before, sim: before.sim.checkpoint() }, delay, n)
	while $r.sim.freeze().is_err() and $r.turn < 400 {
		$r = turn($r, box, delay, [])
	}
	($r, $r.sim.freeze() ?? [])
}

## A new game in a new service: the loaded ground that `rig` uses, then the state of the bytes.
resumed_in : Phys.Config, List(U8) -> Run
resumed_in = |c, bytes| {
	r = opened(c, 6)
	(grounded, _) = r.sim.load(Heights({ side: 3, step: 2.0, data: List.repeat(0, 36) }))
	{ ..r, sim: grounded.resume(bytes) ?? r.sim }
}

# A world saved through the mail, with its answers one or three turns late, goes on in a new
# service with the bits of the run that was not saved. So does the saved world after `release`.
expect {
	want = reference(rigged, box)
	[1, 3].all(|delay| {
		(held, bytes) = frozen_at(rigged, delay, 30)
		loaded = ran(resumed_in(rigged, bytes), delay, steps - 30)
		went_on = ran({ ..held, sim: held.sim.release() }, delay, steps)
		held.log == want.take_first(30) and loaded.sim.now() == steps + 1 and loaded.log == want.drop_first(30) and went_on.log == want
	})
}

## The world `old` goes on to step `n` with a kick that the saved game does not have, and then
## loads `bytes` into its own port, while answers of its last steps are on their way.
reloaded : Run, List(U8), U64 -> Run
reloaded = |old, bytes, n| {
	kicked = old.sim.release().drive(Phys.Body.make(1, 0), Kick({ ix: 3.0, iy: 2.0, iz: 0.0 }))
	went = ran({ ..old, sim: kicked }, 3, n)
	fresh = Sim.start(rigged, went.sim.backend_of()) ?? crash "refused"
	(grounded, _) = fresh.load(Heights({ side: 3, step: 2.0, data: List.repeat(0, 36) }))
	{ ..went, sim: grounded.resume(bytes) ?? crash "not resumed", log: [] }
}

# No answer of the world that ran before the load reaches the loaded one, whether the load goes
# back some steps, to the step of the save, or comes twice.
expect {
	want = reference(rigged, box).drop_first(30)
	(held, bytes) = frozen_at(rigged, 3, 30)
	later = reloaded(held, bytes, 40)
	at_once = reloaded(held, bytes, 31)
	twice = reloaded(ran(reloaded(held, bytes, 40), 3, 3), bytes, 5)
	!later.flight.is_empty() and [later, at_once, twice].all(|r| ran(r, 3, steps - 30).log == want)
}

# A new world on the service of another world has none of its bodies, joints and geometry: it
# runs as on a new service, also from a save with no physics state.
expect {
	old = ran(opened(conf, 5), 3, 30)
	# A wall in the way of the falling balls, in a slot that the new world does not fill.
	(walled, _) = old.sim.add({ ..slab, shape: Box({ hx: 3.0, hy: 0.2, hz: 3.0 }), at: { ..Phys.identity, y: 2.0 } })
	went = ran({ ..old, sim: walled }, 3, 35)
	fresh = Sim.start(conf, went.sim.backend_of()) ?? crash "refused"
	ran({ ..went, sim: fresh, log: [] }, 1, steps).log == reference(conf, box)
}

# A game that starts a second world from the port number, or from a `Port` that it kept, while
# answers of the first one are on their way: none of them reaches the second world.
expect {
	old = opened(conf, 5)
	(walled, _) = old.sim.add({ ..slab, shape: Box({ hx: 3.0, hy: 0.2, hz: 3.0 }), at: { ..Phys.identity, y: 2.0 } })
	went = turn({ ..old, sim: walled }, box, 3, [])
	fresh = Sim.start(conf, Port.new(5)) ?? crash "refused"
	went.flight.len() == 1 and ran({ ..went, sim: fresh, log: [] }, 3, steps).log == reference(conf, box)
}

# The stamps are whole JavaScript numbers. Two worlds with equal batches post equal stamps, and one
# other batch changes all stamps after it.
expect {
	stamps = |r| ran(r, 1, 12).flight.map(|m| m.stamp)
	old = opened(conf, 5)
	kicked = { ..old, sim: old.sim.add(ball).0 }
	stamps(old).all(|n| n < 0x20_0000_0000_0000) and stamps(old) == stamps(opened(conf, 5)) and stamps(kicked) != stamps(old) and stamps(old).map(|n| n.bitwise_and(step_mask)) == stamps(kicked).map(|n| n.bitwise_and(step_mask))
}

# A port remembers its last posts only, in a list that does not grow.
expect {
	all = List.repeat(0.U8, 300).fold(([], 0), |(l, n), _| (noted(l, n, n), n + 1)).0
	all.len() == recent and all.contains(299) and all.contains(44) and !all.contains(43)
}

# Until the snapshot comes the world is held and `awaiting` says so. A lost result ends the wait.
expect {
	before = ran(opened(conf, 5), 5, 3)
	stuck = ran({ ..before, sim: before.sim.checkpoint() }, 5, 4)
	lost = stuck.sim.turn(Vsync).take(Fake.Mail.new(stuck.flight.map(|m| { ..m, status: 11 })))
	stuck.sim.awaiting() and !stuck.sim.can_run() and !lost.awaiting() and lost.freeze() == Err(NotReady) and lost.release().gate().1 != Hold
}

# A busy host: answers that come late, several at once, in another order and twice.

## The next number of a fixed sequence, 1 to 2^31 - 2.
random_after : U64 -> U64
random_after = |x| x * 48271 % 2147483647

## `random % n`, from the high bits.
below : U64, U64 -> U64
below = |random, n| random // 64 % n

## A game with no end: a ball that is kicked each 50 steps and one that is replaced each 90.
play_on : Sim(b) -> Sim(b)
play_on = |s| {
	step = s.now()
	if step == 1 {
		s.add(slab).0.add(ball).0.add({ ..ball, at: { ..Phys.identity, x: 0.3, y: 3.5 } }).0
	} else if step % 90 == 0 {
		old = s.fold_bodies(Phys.Body.make(0, 0), |last, body, _| if (body.slot() > 1) body else last)
		s.remove(old).add({ ..ball, at: { ..Phys.identity, x: -0.2, y: 3.0 } }).0
	} else if step % 50 == 0 {
		s.drive(Phys.Body.make(1, 0), Kick({ ix: 0.0, iy: 2.0, iz: 0.0 }))
	} else {
		s
	}
}

Busy : { sim : Sim(Port), state : Service, flight : List(Fake.Sent), want : Sim(Inline), random : U64, steps : U64, wrong : U64, joined : U64, swapped : U64, again : U64 }

## `count` turns, vsync and arrival, each with at most one step. The delay of an answer is 0 to 5
## turns. `want` is an `Inline` world that runs the same steps: `wrong` counts the steps whose
## view is another one.
busy : Phys.Config, U64, U64 -> Busy
busy = |c, seed, count| {
	r = opened(c, 5)
	var $b = { sim: r.sim, state: r.state, flight: [], want: Sim.start(c, Inline.new([floor])) ?? crash "refused", random: seed, steps: 0, wrong: 0, joined: 0, swapped: 0, again: 0 }
	var $t = 1
	while $t <= count {
		$b = busy_turn($b, $t)
		$t = $t + 1
	}
	$b
}

busy_turn : Busy, U64 -> Busy
busy_turn = |b, t| {
	r1 = random_after(b.random)
	r2 = random_after(r1)
	r3 = random_after(r2)
	due = b.flight.keep_if(|m| m.due <= t)
	later = b.flight.keep_if(|m| m.due > t)
	many = due.len() > 1
	swap = many and below(r1, 2) == 0
	mail = Fake.Mail.new(if (swap) due.rev() else due)
	kind = if (below(r2, 3) == 0) Arrival(1) else Vsync
	twice = !due.is_empty() and below(r3, 4) == 0
	taken = b.sim.turn(kind).take(mail)
	sim = if (twice) taken.take(mail) else taken
	counted = {
		..b,
		flight: later,
		random: r3,
		joined: b.joined + (if (many) 1 else 0),
		swapped: b.swapped + (if (swap) 1 else 0),
		again: b.again + (if (twice) 1 else 0),
	}
	(s1, _) = sim.gate()
	if !sim.can_run() {
		{ ..counted, sim: s1 }
	} else {
		(w1, _) = b.want.turn(Vsync).take({}).gate()
		wrong = if (view_words(s1) == view_words(w1)) 0 else 1
		(s2, pen) = play_on(s1).seal(Fake.Pen.new({}))
		(w2, _) = play_on(w1).seal({})
		(state, sent) = serve(b.state, pen)
		flight = later.concat(sent.map(|m| { ..m, due: t + 1 + below(r1, 6) }))
		{ ..counted, sim: s2, want: w2.take({}), state, flight, steps: b.steps + 1, wrong: b.wrong + wrong }
	}
}

patient : Phys.Config
patient = { ..conf, stall_frames: 100 }

# 10,000 turns on a busy host: each step that runs reads the bits of `Inline`.
expect {
	b = busy({ ..patient, latency: Fixed(2) }, 7, 10000)
	b.wrong == 0 and b.steps > 3000 and b.joined > 200 and b.swapped > 100 and b.again > 500
}

expect {
	b = busy(patient, 11, 10000)
	b.wrong == 0 and b.steps > 2000 and b.again > 500
}
