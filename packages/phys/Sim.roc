## The main-side handle of one physics world: the same type and functions for every backend
## `b`. The backend is a value with three methods; the game never sees where the world runs.
##
## | Method | Meaning |
## | --- | --- |
## | `caps : b -> Phys.Caps` | what it can do |
## | `send : b, p, U64, List(U8) -> (b, p)` | hand over the batch of a step (`p`: the frame's encoder) |
## | `take : b, m, a, (a, Wire.Arrival, src -> a) -> (b, a)` | fold the answers that arrived (`m`: the frame's input); `src` has `u32_at` |
##
## In each frame-loop turn: `turn`, then `take`; then for each owed step `gate`, and unless it
## holds, gameplay (`add`, `drive`, `ask`, reads) and `seal`. With several worlds, call
## `can_run` on all of them before the first `gate`: a gate gives out its events only once.
##
## `add` gives the handle at once, and a backend never refuses a record inside a step.
import core.Late
import math.Vec3
import Cast
import Fake
import Frozen
import Phys
import Ring
import Slots
import Snapshot
import Wire

Sim(b) :: {
	world : Sim.World(b),
	build : Sim.Build,
	seen : Sim.Seen,
}.{

	World(b) : { backend : b, limits : Phys.Config, able : Phys.Caps, side : Sim.Side }

	## `mark`: the step of a `checkpoint`, 0 for none. `prelude`: after `resume`, the first batch
	## of the new world, which goes out before the step.
	Side : { mark : U64, prelude : List(U8) }

	## The step being built. `ids`: the next ask id. `asks`: the asks of this step.
	Build : { step : U64, epoch : U32, out : List(U8), bodies : Slots(Sim.Placed), joints : Slots(Sim.Joined), geometry : Slots({}), ids : U32, asks : U32, tickets : U32 }

	## What the main side keeps of a body. `at`: its pose at `add`.
	Placed : { kind : Phys.Kind, shape : Phys.Shape, layer : U32, at : Phys.Pose }

	Joined : { a : Phys.Body, b : [World, To(Phys.Body)], has_motor : Bool }

	## The results. `done`: the last step whose events the gate gave out. `broke_from`: the first
	## step whose `Broke` events the gate did not read, which a correction moves back.
	Seen : {
		late : Late,
		ring : Ring,
		asked : List({ step : U64, first : U32, count : U32 }),
		view : U64,
		from : U64,
		done : U64,
		broke_from : U64,
		snapshot : Sim.Stored,
	}

	Stored : [NoSnapshot, Snapshot({ ticket : U32, step : U64, bytes : List(U8) })]

	## `Ready(n)`: run the step on the view of result n. `Lost`: a result does not come; run
	## the step on the older `view`. `Hold`: do not run it in this turn.
	Gate : [Ready(U64), Lost({ step : U64, view : U64 }), Hold]

	## Refused when the backend cannot meet the config (`Phys.admit`).
	start : Phys.Config, b -> Try(Sim(b), [Refused(List(Str))]) where [b.caps : b -> Phys.Caps]
	start = |wanted, backend| {
		able = backend.caps()
		Phys.admit(wanted, able)?
		late = Late.new({ latency: wanted.latency, max_steps: wanted.max_steps, stall_frames: wanted.stall_frames }).map_err(|_| Refused(["latency: k or max must be 1 or 2"]))?
		rows = late.capacity() + wanted.keep.to_u64()
		out = Wire.put_setup(Wire.put_batch_head(List.with_capacity(4096), 1, 0), wanted)
		nothing = { kind: Static, shape: Sphere({ r: 0.0 }), layer: 0, at: Phys.identity }
		no_joint = { a: Phys.Body.make(0, 0), b: World, has_motor: False }
		Ok({
			world: { backend, limits: wanted, able, side: { mark: 0, prelude: [] } },
			build: { step: 1, epoch: 0, out, bodies: Slots.new(wanted.capacity, if (wanted.keep == 0) 0 else wanted.keep.to_u64() + 2, nothing), joints: Slots.new(wanted.joints_cap, 0, no_joint), geometry: Slots.new(wanted.geometry_cap, wanted.history.to_u64(), {}), ids: 0, asks: 0, tickets: 0 },
			seen: {
				late,
				ring: Ring.new(rows, wanted),
				asked: List.repeat({ step: 0, first: 0, count: 0 }, rows),
				view: 0,
				from: 1,
				done: 0,
				broke_from: 1,
				snapshot: NoSnapshot,
			},
		})
	}

	caps : Sim(b) -> Phys.Caps
	caps = |s| s.world.able

	config : Sim(b) -> Phys.Config
	config = |s| s.world.limits

	## The step being built: the stamp of every add, drive and ask.
	now : Sim(b) -> U64
	now = |s| s.build.step

	## Spawn a body in this step. On `Err` nothing changes.
	add : Sim(b), Phys.Spec -> (Sim(b), Try(Phys.Body, [Unsupported(Str), Full]))
	add = |s, spec|
		match admitted(s, spec) {
			Err(Unsupported(why)) => (s, Err(Unsupported(why)))
			Ok(_) => {
				{ world, build, seen } = s
				{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
				(bodies2, got) = bodies.add({ kind: spec.kind, shape: spec.shape, layer: spec.layer, at: spec.at }, step)
				match got {
					Ok(key) => ({ world, build: { step, epoch, out: Wire.put_spawn(out, key.slot, key.gen, spec), bodies: bodies2, joints, geometry, ids, asks, tickets }, seen }, Ok(Phys.Body.make(key.slot, key.gen)))
					Err(Full) => ({ world, build: { step, epoch, out, bodies: bodies2, joints, geometry, ids, asks, tickets }, seen }, Err(Full))
				}
			}
		}

	## Remove a body and its joints in this step. A stale handle does nothing.
	remove : Sim(b), Phys.Body -> Sim(b)
	remove = |s, body| {
		{ world, build, seen } = s
		{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
		(bodies2, removed) = bodies.remove(key_of(body), step)
		out2 = if (removed) Wire.put_remove(out, body.slot(), body.gen()) else out
		joints2 = if (removed) drop_joints(joints, body, step) else joints
		{ world, build: { step, epoch, out: out2, bodies: bodies2, joints: joints2, geometry, ids, asks, tickets }, seen }
	}

	## Put a drive on a body for this step. A stale handle does nothing.
	drive : Sim(b), Phys.Body, Phys.Drive -> Sim(b)
	drive = |s, body, what| {
		{ world, build, seen } = s
		{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
		out2 = if (bodies.live(key_of(body))) Wire.put_drive(out, body.slot(), body.gen(), what) else out
		{ world, build: { step, epoch, out: out2, bodies, joints, geometry, ids, asks, tickets }, seen }
	}

	## Give the world geometry in this step, for bodies of the shape `Loaded`. The bytes go into
	## the batch of the step. On `Err` nothing changes. `Full`: `geometry_cap` is in use, or was
	## in the last `history` steps.
	load : Sim(b), Phys.Collider -> (Sim(b), Try(Phys.Geometry, [Unsupported(Str), Full]))
	load = |s, collider| {
		(tag, fits) =
			match collider {
				Triangles(bytes) => (Triangles, Wire.collider_fits(bytes, 0, bytes.len(), Triangles))
				Heights(h) => (Heights, Wire.collider_fits(h.data, 0, h.data.len(), Heights({ side: h.side, step: h.step })))
			}
		if !s.world.able.geometry.contains(tag) {
			(s, Err(Unsupported("geometry")))
		} else if !fits {
			(s, Err(Unsupported("geometry: the bytes do not have the size of the collider")))
		} else {
			{ world, build, seen } = s
			{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
			(geometry2, got) = geometry.add({}, step)
			match got {
				Ok(key) => {
					handle = Phys.Geometry.make(key.slot, key.gen)
					({ world, build: { step, epoch, out: Wire.put_load(out, handle, collider), bodies, joints, geometry: geometry2, ids, asks, tickets }, seen }, Ok(handle))
				}
				Err(Full) => ({ world, build: { step, epoch, out, bodies, joints, geometry: geometry2, ids, asks, tickets }, seen }, Err(Full))
			}
		}
	}

	## Take geometry out of the world in this step. A body that still has it touches nothing. A
	## stale handle does nothing.
	unload : Sim(b), Phys.Geometry -> Sim(b)
	unload = |s, handle| {
		{ world, build, seen } = s
		{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
		(geometry2, removed) = geometry.remove({ slot: handle.slot(), gen: handle.gen() }, step)
		out2 = if (removed) Wire.put_unload(out, handle) else out
		{ world, build: { step, epoch, out: out2, bodies, joints, geometry: geometry2, ids, asks, tickets }, seen }
	}

	## Join two bodies, or a body and the world, in this step. On `Err` nothing changes. `Full`:
	## the world has `joints_cap` joints. `Gone`: a body of the joint is not there. The handle is
	## stale after `unjoin`, the removal of a body, or the gate that gives out `Broke`.
	join : Sim(b), Phys.JointSpec -> (Sim(b), Try(Phys.Joint, [Unsupported(Str), Full, Gone]))
	join = |s, spec| {
		both_live = s.build.bodies.live(key_of(spec.a)) and (
			match spec.b {
				World => True
				To(body) => s.build.bodies.live(key_of(body))
			}
		)
		match Phys.admit_joint(spec, s.world.able) {
			Err(Unsupported(why)) => (s, Err(Unsupported(why)))
			Ok(_) =>
				if !both_live {
					(s, Err(Gone))
				} else {
					{ world, build, seen } = s
					{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
					(joints2, got) = joints.add({ a: spec.a, b: spec.b, has_motor: Phys.has_motor(spec.kind) }, step)
					match got {
						Ok(key) => {
							handle = Phys.Joint.make(key.slot, key.gen)
							({ world, build: { step, epoch, out: Wire.put_join(out, handle, spec), bodies, joints: joints2, geometry, ids, asks, tickets }, seen }, Ok(handle))
						}
						Err(Full) => ({ world, build: { step, epoch, out, bodies, joints: joints2, geometry, ids, asks, tickets }, seen }, Err(Full))
					}
				}
		}
	}

	## Remove a joint in this step. A stale handle does nothing.
	unjoin : Sim(b), Phys.Joint -> Sim(b)
	unjoin = |s, joint| {
		{ world, build, seen } = s
		{ world, build: Sim.without_joint(build, joint), seen }
	}

	without_joint : Sim.Build, Phys.Joint -> Sim.Build
	without_joint = |build, joint| {
		{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
		(joints2, removed) = joints.remove({ slot: joint.slot(), gen: joint.gen() }, step)
		out2 = if (removed) Wire.put_unjoin(out, joint) else out
		{ step, epoch, out: out2, bodies, joints: joints2, geometry, ids, asks, tickets }
	}

	## Change the motor of a `Hinge` or a `Slide` from this step on. It does nothing for another
	## joint, a stale handle, or a backend without motors.
	steer : Sim(b), Phys.Joint, Phys.Motor -> Sim(b)
	steer = |s, joint, motor| {
		{ world, build, seen } = s
		{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
		steers =
			match joints.find({ slot: joint.slot(), gen: joint.gen() }) {
				Ok(j) => j.has_motor and world.able.joints.contains(Motor)
				Err(_) => False
			}
		out2 = if (steers) Wire.put_steer(out, joint, motor) else out
		{ world, build: { step, epoch, out: out2, bodies, joints, geometry, ids, asks, tickets }, seen }
	}

	## Ask a query in this step; the id finds the answer in a later view. `Full`: the step has
	## `asks_cap` asks. `Past(n)` needs a world with history, and n in it.
	ask : Sim(b), Phys.Ask -> (Sim(b), Try(U32, [Unsupported(Str), Full]))
	ask = |s, query| {
		history = s.world.limits.history.to_u64()
		past_ok =
			match query.at {
				Now => True
				Past(n) => n >= 1 and n < s.build.step and n + history >= s.build.step
			}
		if !past_ok {
			(s, Err(Unsupported("past: the step is not in the history of the world")))
		} else if s.build.asks >= s.world.limits.asks_cap {
			(s, Err(Full))
		} else {
			{ world, build, seen } = s
			{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
			out2 = Wire.put_ask(out, ids, query)
			({ world, build: { step, epoch, out: out2, bodies, joints, geometry, ids: ids.plus_wrap(1), asks: asks + 1, tickets }, seen }, Ok(ids))
		}
	}

	## Ask for a snapshot of this step. It comes in a later turn (`take_snapshot`).
	snapshot : Sim(b) -> (Sim(b), U32)
	snapshot = |s| {
		{ world, build, seen } = s
		{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
		ticket = tickets.plus_wrap(1)
		({ world, build: { step, epoch, out: Wire.put_snapshot(out, ticket), bodies, joints, geometry, ids, asks, tickets: ticket }, seen }, ticket)
	}

	## Net: restore `snapshot` of step n and run again from n + 1. The results come again with
	## a higher epoch and replace the old ones. It does nothing for a step not yet sealed or a
	## backend that cannot restore. The body handles of the main side do not change.
	correct : Sim(b), U64, List(U8) -> Sim(b)
	correct = |s, n, data| {
		if n >= s.build.step or !s.world.able.restore {
			return s
		}
		{ world, build, seen } = s
		{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
		epoch2 = epoch.plus_wrap(1)
		out2 = Wire.put_correct(Wire.patch(out, 12, epoch2), n, data)
		{ world, build: { step, epoch: epoch2, out: out2, bodies, joints, geometry, ids, asks, tickets }, seen }
	}

	## The backend as it is now, for what lies outside `Sim` (a draw from the buffers of a GPU
	## world). Do not keep it past the next `seal` or `take`: a second reference makes them copy.
	backend_of : Sim(b) -> b
	backend_of = |s| s.world.backend

	## End of gameplay step `now`: hand its batch to the backend.
	seal : Sim(b), p -> (Sim(b), p) where [b.send : b, p, U64, List(U8) -> (b, p)]
	seal = |s, pen| {
		{ world, build, seen } = s
		{ backend: before, limits, able, side } = world
		{ mark, prelude } = side
		{ step, epoch, out, bodies, joints, geometry, ids, asks, tickets } = build
		{ late, ring, asked, view, from, done, broke_from, snapshot: stored } = seen
		# The result of the prelude has the step of a held row and no higher epoch, so it is
		# ignored.
		(backend, pen1) = if (prelude.is_empty()) (before, pen) else before.send(pen, step - 1, prelude)
		# `Full` or `Stale` cannot come when each step has a gate; the result is then lost.
		late2 =
			match late.ask(step) {
				Ok(l) => l
				Err(_) => late
			}
		asked2 = asked.set(step % asked.len(), { step, first: ids.minus_wrap(asks), count: asks }) ?? []
		(backend2, pen2) = backend.send(pen1, step, out)
		next = step + 1
		out2 = Wire.put_batch_head(out.clear(), next, epoch)
		(
			{
				world: { backend: backend2, limits, able, side: { mark, prelude: [] } },
				build: { step: next, epoch, out: out2, bodies, joints, geometry, ids, asks: 0, tickets },
				seen: { late: late2, ring, asked: asked2, view, from, done, broke_from, snapshot: stored },
			},
			pen2,
		)
	}

	## Start a turn of the frame loop.
	turn : Sim(b), [Vsync, Arrival(U32)] -> Sim(b)
	turn = |s, cause| {
		{ world, build, seen } = s
		{ late, ring, asked, view, from, done, broke_from, snapshot: stored } = seen
		late2 = late.turn(if (cause == Vsync) Vsync else Arrival)
		{ world, build, seen: { late: late2, ring, asked, view, from, done, broke_from, snapshot: stored } }
	}

	## Take the results that arrived.
	take : Sim(b), m -> Sim(b)
		where [
			b.take : b, m, Sim.Seen, (Sim.Seen, Wire.Arrival, src -> Sim.Seen) -> (b, Sim.Seen),
			src.u32_at : src, U64 -> U32,
		]
	take = |s, mail| {
		{ world, build, seen } = s
		{ backend, limits, able, side } = world
		sealed = build.step
		velocities = limits.out.velocities
		(backend2, seen2) = backend.take(mail, seen, |v, arrival, src| Sim.receive(v, arrival, src, sealed, velocities))
		{ world: { backend: backend2, limits, able, side }, build, seen: seen2 }
	}

	## One arrival. `sealed`: the step being built; only steps before it have results.
	receive : Sim.Seen, Wire.Arrival, src, U64, Bool -> Sim.Seen where [src.u32_at : src, U64 -> U32]
	receive = |seen, arrival, src, sealed, velocities| {
		{ late, ring, asked, view, from, done, broke_from, snapshot: stored } = seen
		var $late = late
		var $ring = ring
		var $stored = stored
		var $broke_from = broke_from
		var $at = arrival.at
		var $left = arrival.len.to_u64()
		var $last = 0.U64
		var $more = True
		if arrival.status != Late.status_done {
			(l, _) = $late.arrive(arrival.stamp, arrival.status)
			$late = l
			$more = False
		}
		while $more {
			match Wire.head(src, $at, $left, velocities) {
				Ok(h) => {
					rows = asked.len()
					if h.step > $last and h.step < sealed and h.step + rows >= sealed {
						(r, written) = $ring.write(src, $at, h)
						$ring = r
						if written == Written {
							(l, _) = $late.arrive(h.step, Late.status_done)
							$late = l
							$broke_from = $broke_from.min(h.step)
							if h.snapshot_at != 0 {
								$stored = Snapshot(Sim.read_snapshot(src, $at + h.snapshot_at.to_u64(), h.step))
							}
						}
					}
					end = Wire.result_end(src, $at, h, velocities)
					$more = h.step > $last and end < $left
					$last = h.step
					$at = $at + end
					$left = if (end < $left) $left - end else 0
				}
				Err(_) => {
					# A broken first result is a lost one. After a result, the rest is padding.
					if $last == 0 {
						(l, _) = $late.arrive(arrival.stamp, 0)
						$late = l
					}
					$more = False
				}
			}
		}
		{ late: $late, ring: $ring, asked, view, from, done, broke_from: $broke_from, snapshot: $stored }
	}

	read_snapshot : src, U64, U64 -> { ticket : U32, step : U64, bytes : List(U8) } where [src.u32_at : src, U64 -> U32]
	read_snapshot = |src, at, step| {
		len = src.u32_at(at + 4).to_u64()
		var $bytes = List.with_capacity(len)
		var $i = 0.U64
		while $i < len {
			word = src.u32_at(at + 8 + $i / 4 * 4)
			shift = (($i % 4) * 8).to_u8_wrap()
			$bytes = $bytes.append(word.shr_zf_wrap(shift).to_u8_wrap())
			$i = $i + 1
		}
		{ ticket: src.u32_at(at), step, bytes: $bytes }
	}

	## The newest snapshot that came, once.
	take_snapshot : Sim(b) -> (Sim(b), Sim.Stored)
	take_snapshot = |s| {
		{ world, build, seen } = s
		{ late, ring, asked, view, from, done, broke_from, snapshot: stored } = seen
		({ world, build, seen: { late, ring, asked, view, from, done, broke_from, snapshot: NoSnapshot } }, stored)
	}

	## Ask for the state of this step, to save it, and hold the world after the step until
	## `release`. So the entities of the game and the bodies stay those of one step, also when
	## the snapshot comes some turns later, as from a Worker. It does nothing for a backend that
	## cannot restore.
	checkpoint : Sim(b) -> Sim(b)
	checkpoint = |s| {
		if !s.world.able.restore {
			return s
		}
		(asked, _) = s.snapshot()
		{ world, build, seen } = asked
		{ backend, limits, able, side } = world
		{ world: { backend, limits, able, side: { ..side, mark: build.step } }, build, seen }
	}

	## Let the game go on after a `checkpoint`.
	release : Sim(b) -> Sim(b)
	release = |s| {
		{ world, build, seen } = s
		{ backend, limits, able, side } = world
		{ world: { backend, limits, able, side: { ..side, mark: 0 } }, build, seen }
	}

	## True while the snapshot of a `checkpoint` can still come: save later. It is False
	## without a checkpoint, and when the result of the step is lost.
	awaiting : Sim(b) -> Bool
	awaiting = |s| {
		mark = s.world.side.mark
		if mark == 0 or s.has_snapshot(mark) {
			False
		} else {
			mark == s.build.step or s.seen.late.pending_step(mark)
		}
	}

	waits_for_release : Sim(b) -> Bool
	waits_for_release = |s| s.world.side.mark != 0 and s.build.step > s.world.side.mark

	has_snapshot : Sim(b), U64 -> Bool
	has_snapshot = |s, step|
		match s.seen.snapshot {
			Snapshot(got) => got.step == step
			NoSnapshot => False
		}

	## The state of a world after its `checkpoint` step, as bytes that `resume` takes.
	## `NotReady`: no checkpoint, its snapshot is not there, or a call changed the world since
	## the step.
	freeze : Sim(b) -> Try(List(U8), [NotReady])
	freeze = |s| {
		n = s.world.side.mark
		if n == 0 or s.build.step != n + 1 or s.build.out.len() != Wire.first_record or !s.seen.ring.holds(n) {
			return Err(NotReady)
		}
		stored =
			match s.seen.snapshot {
				Snapshot(got) =>
					if got.step == n {
						got.bytes
					} else {
						return Err(NotReady)
					}
				NoSnapshot => {
					return Err(NotReady)
				}
			}
		keep = s.world.limits.keep.to_u64()
		oldest = if (n > keep) n - keep else 1
		var $step = if (s.seen.view != 0 and s.seen.view < oldest) s.seen.view else oldest
		var $rows = []
		var $asked = []
		while $step <= n {
			match s.seen.ring.saved($step) {
				Ok(row) => {
					$rows = $rows.append(row)
				}
				Err(_) => {}
			}
			match s.seen.asked.get($step % s.seen.asked.len()) {
				Ok(a) =>
					if a.step == $step and a.count != 0 {
						$asked = $asked.append(a)
					}
				Err(_) => {}
			}
			$step = $step + 1
		}
		Ok(
			Frozen.encode({
				config: config_bytes(s.world.limits),
				step: n,
				epoch: s.build.epoch,
				ids: s.build.ids,
				tickets: s.build.tickets,
				view: s.seen.view,
				from: s.seen.from,
				done: s.seen.done,
				broke_from: s.seen.broke_from,
				bodies: s.build.bodies.parts(),
				joints: s.build.joints.parts(),
				geometry: s.build.geometry.parts(),
				asked: $asked,
				rows: $rows,
				snapshot: stored,
			}),
		)
	}

	## A world that goes on from the bytes of `freeze`, with the same bits. `s` is a world as a
	## new game makes it, before its first `seal`: its config and loaded geometry must be those
	## of the frozen world, and its bodies and joints are dropped for the saved ones. `Other`:
	## the bytes are of another backend, version, config or geometry. `BadState`: they are
	## damaged.
	resume : Sim(b), List(U8) -> Try(Sim(b), [Other, BadState])
	resume = |s, bytes| {
		if !s.world.able.restore or s.build.step != 1 {
			return Err(Other)
		}
		f = Frozen.decode(bytes).map_err(|e| if (e == Other) Other else BadState)?
		if f.config != config_bytes(s.world.limits) {
			return Err(Other)
		}
		n = f.step
		state = Snapshot.decode(f.snapshot).map_err(|_| BadState)?
		match Snapshot.private_for(state, s.world.able.name, s.world.able.version) {
			Ok(_) => {}
			Err(_) => {
				return Err(Other)
			}
		}
		{ world, build, seen } = s
		bodies = build.bodies.from_parts(f.bodies).map_err(|_| BadState)?
		joints = build.joints.from_parts(f.joints).map_err(|_| BadState)?
		if f.geometry.entries.map(|e| (e.gen, e.died)) != build.geometry.parts().entries.map(|e| (e.gen, e.died)) {
			return Err(Other)
		}
		geometry = build.geometry.from_parts(f.geometry).map_err(|_| BadState)?
		if state.step != n or f.view > f.done or f.done > n or f.from > f.done + 1 or !Frozen.fits(state, bodies, joints, geometry) {
			return Err(BadState)
		}
		rows = seen.asked.len()
		var $ring = seen.ring
		for row in f.rows {
			if row.head.step > n or row.head.step + rows <= n {
				return Err(BadState)
			}
			$ring = $ring.restore(row).map_err(|_| BadState)?
		}
		if !$ring.holds(n) {
			return Err(BadState)
		}
		var $asked = seen.asked
		for a in f.asked {
			if a.step > n or a.step + rows <= n {
				return Err(BadState)
			}
			$asked = $asked.set(a.step % rows, a) ?? []
		}
		ring = $ring
		late = seen.late.resume({ asked: n, done: f.done, view: f.view }, |step| ring.holds(step)).map_err(|_| BadState)?
		{ step: _, epoch: _, out, bodies: _, joints: _, geometry: _, ids: _, asks: _, tickets: _ } = build
		prelude = Wire.patch(Wire.patch(Wire.patch(out, 4, n.to_u32_wrap()), 8, n.shr_zf_wrap(32).to_u32_wrap()), 12, 0)
		head = Wire.put_batch_head(List.with_capacity(f.snapshot.len() + 64), n + 1, f.epoch)
		{ backend, limits, able, side: _ } = world
		Ok({
			world: { backend, limits, able, side: { mark: 0, prelude } },
			build: { step: n + 1, epoch: f.epoch, out: Wire.put_correct(head, n, f.snapshot), bodies, joints, geometry, ids: f.ids, asks: 0, tickets: f.tickets },
			seen: { late, ring, asked: $asked, view: f.view, from: f.from, done: f.done, broke_from: f.broke_from, snapshot: NoSnapshot },
		})
	}

	## True from a `resume` until the first `seal`: the handles of the saved world are valid, and
	## the joints are there.
	resumed : Sim(b) -> Bool
	resumed = |s| !s.world.side.prelude.is_empty()

	## True when `gate` does not hold.
	can_run : Sim(b) -> Bool
	can_run = |s| !s.waits_for_release() and s.seen.late.can_run(s.build.step)

	## Before gameplay step `now`. It never waits.
	gate : Sim(b) -> (Sim(b), Sim.Gate)
	gate = |s| {
		if s.waits_for_release() {
			return (s, Hold)
		}
		{ world, build, seen } = s
		{ late, ring, asked, view, from, done, broke_from, snapshot: stored } = seen
		(late2, got) = late.gate(build.step)
		Sim.gated(world, build, { late: late2, ring, asked, view, from, done, broke_from, snapshot: stored }, got)
	}

	# The views of a gate's answer.
	gated : Sim.World(b), Sim.Build, Sim.Seen, Late.Gate -> (Sim(b), Sim.Gate)
	gated = |world, build, seen, got| {
		{ late: late2, ring, asked, view, from, done, broke_from, snapshot: stored } = seen
		match got {
			Ready(r) => {
				build2 = Sim.without_broken(build, ring, broke_from, r.to)
				({ world, build: build2, seen: { late: late2, ring, asked, view: r.view, from: r.from, done: r.to, broke_from: broke_from.max(r.to + 1), snapshot: stored } }, Ready(r.view))
			}
			Lost(r) => {
				build2 = Sim.without_broken(build, ring, broke_from, r.to)
				({ world, build: build2, seen: { late: late2, ring, asked, view: r.view, from: r.from, done: r.to, broke_from: broke_from.max(r.to + 1), snapshot: stored } }, Lost({ step: r.step, view: r.view }))
			}
			Hold => ({ world, build, seen: { late: late2, ring, asked, view, from, done, broke_from, snapshot: stored } }, Hold)
		}
	}

	# The slots of the joints that broke in the results of these steps are free again. The batch
	# removes them too: after a correction the joint may not have broken in the backend.
	without_broken : Sim.Build, Ring, U64, U64 -> Sim.Build
	without_broken = |build, ring, first, last| {
		var $build = build
		var $n = if ($build.joints.is_empty()) last + 1 else first
		while $n <= last {
			$build = ring.fold_broken($n, $build, Sim.without_joint)
			$n = $n + 1
		}
		$build
	}

	## True when `gate_view(v)` does not hold.
	can_run_view : Sim(b), U64 -> Bool
	can_run_view = |s, v| !s.waits_for_release() and s.seen.late.can_run_view(v)

	## `gate` of a replay: the step reads result `v`, as the recorded run did (`Late.gate_view`).
	gate_view : Sim(b), U64 -> (Sim(b), Sim.Gate)
	gate_view = |s, v| {
		if s.waits_for_release() {
			return (s, Hold)
		}
		{ world, build, seen } = s
		{ late, ring, asked, view, from, done, broke_from, snapshot: stored } = seen
		(late2, got) = late.gate_view(v)
		Sim.gated(world, build, { late: late2, ring, asked, view, from, done, broke_from, snapshot: stored }, got)
	}

	## The shape of a body, as `add` got it.
	shape : Sim(b), Phys.Body -> Try(Phys.Shape, [Gone])
	shape = |s, body| {
		if !s.build.bodies.live(key_of(body)) {
			return Err(Gone)
		}
		entry = s.build.bodies.entry(body.slot()).map_err(|_| Gone)?
		Ok(entry.item.shape)
	}

	## The kind of a body, as `add` got it.
	kind : Sim(b), Phys.Body -> Try(Phys.Kind, [Gone])
	kind = |s, body| Ok(s.build.bodies.find(key_of(body))?.kind)

	## A step held in this turn: the frame asks for an arrival turn (`on_arrival`).
	held : Sim(b) -> Bool
	held = |s| s.seen.late.held()

	## Holds of vsync turns.
	hold_count : Sim(b) -> U64
	hold_count = |s| s.seen.late.hold_count()

	## Steps that ran in an arrival turn.
	late_count : Sim(b) -> U64
	late_count = |s| s.seen.late.late_count()

	## The step of the result that the running gameplay step reads (0: the start).
	view_step : Sim(b) -> U64
	view_step = |s| s.seen.view

	## The pose of a body in the view. Before the first result, a body added at load has the
	## pose of its spec. `NotInView`: added after the view, or not in the pose set.
	pose : Sim(b), Phys.Body -> Try(Phys.Pose, [Gone, NotInView])
	pose = |s, body| {
		if !s.build.bodies.live(key_of(body)) {
			return Err(Gone)
		}
		entry = s.build.bodies.entry(body.slot()).map_err(|_| Gone)?
		view = s.seen.view
		if view == 0 and entry.born == 1 {
			Ok(entry.item.at)
		} else if view < entry.born {
			Err(NotInView)
		} else {
			s.seen.ring.pose(view, body.slot()).map_err(|_| NotInView)
		}
	}

	## The velocity of a body in the view, for a world with `out.velocities`.
	velocity : Sim(b), Phys.Body -> Try(Phys.Velocity, [Gone, NotInView])
	velocity = |s, body| {
		if !s.build.bodies.live(key_of(body)) {
			return Err(Gone)
		}
		entry = s.build.bodies.entry(body.slot()).map_err(|_| Gone)?
		view = s.seen.view
		if view < entry.born {
			Err(NotInView)
		} else {
			s.seen.ring.velocity(view, body.slot()).map_err(|_| NotInView)
		}
	}

	## True for a character that stands on the ground in the view. False for other bodies.
	grounded : Sim(b), Phys.Body -> Try(Bool, [Gone, NotInView])
	grounded = |s, body| {
		if !s.build.bodies.live(key_of(body)) {
			return Err(Gone)
		}
		entry = s.build.bodies.entry(body.slot()).map_err(|_| Gone)?
		view = s.seen.view
		if view < entry.born {
			Err(NotInView)
		} else {
			s.seen.ring.grounded(view, body.slot()).map_err(|_| NotInView)
		}
	}

	## The bodies of the view that still have the same handle, in slot order.
	fold_bodies : Sim(b), a, (a, Phys.Body, Phys.Pose -> a) -> a
	fold_bodies = |s, acc, f| {
		view = s.seen.view
		s.seen.ring.fold_poses(
			view,
			acc,
			|a, slot, p|
				match s.build.bodies.entry(slot) {
					Ok(e) => if (e.born <= view and e.died == 0) f(a, Phys.Body.make(slot, e.gen), p) else a
					Err(_) => a
				},
		)
	}

	## Every event of the results since the last view, in step order. A lost result has none.
	fold_events : Sim(b), a, (a, Phys.Event -> a) -> a
	fold_events = |s, acc, f| {
		var $acc = acc
		var $n = s.seen.from
		while $n <= s.seen.done {
			$acc = s.seen.ring.fold_events($n, $acc, f)
			$n = $n + 1
		}
		$acc
	}

	## The answer of ask `id`: ready from the first view at or after its step.
	answer : Sim(b), U32 -> [Pending, Ready(Phys.Answer), Gone]
	answer = |s, id| {
		# Unsealed asks of this step.
		if id.minus_wrap(s.build.ids.minus_wrap(s.build.asks)) < s.build.asks {
			return Pending
		}
		var $i = 0.U64
		while $i < s.seen.asked.len() {
			match s.seen.asked.get($i) {
				Ok(a) =>
					if id.minus_wrap(a.first) < a.count {
						return
							if a.step > s.seen.done {
								Pending
							} else {
								match s.seen.ring.answer(a.step, id) {
									Ok(found) => Ready(found)
									Err(_) => Gone
								}
							}
					}
				Err(_) => {}
			}
			$i = $i + 1
		}
		Gone
	}

	## A query on the main thread against view n, one of the last `keep` before the current
	## one or the current one. It sees the bodies in the poses of that view (not `Hull`,
	## `Mesh` or `Loaded`), and ignores `at` of the ask.
	ray_at : Sim(b), U64, Phys.Ask -> Try(Phys.Answer, [Gone])
	ray_at = |s, n, query| {
		view = s.seen.view
		if n == 0 or n > view or n + s.world.limits.keep.to_u64() < view or !s.seen.ring.holds(n) {
			return Err(Gone)
		}
		origin = { x: query.from.x, y: query.from.y, z: query.from.z }
		best =
			s.seen.ring.fold_poses(
				n,
				Miss,
				|acc, slot, p|
					match s.build.bodies.entry(slot) {
						Ok(e) => {
							there = e.born <= n and (e.died == 0 or n < e.died) and query.mask.bitwise_and(e.item.layer) != 0
							if !there {
								acc
							} else {
								got =
									match query.what {
										Ray(r) => {
											dir = Vec3.normalize({ x: r.dx, y: r.dy, z: r.dz })
											if (dir == Vec3.zero) Miss else Cast.ray(e.item.shape, p, origin, dir, r.len)
										}
										Overlap(o) => Cast.overlap(e.item.shape, p, origin, o.r)
									}
								nearer =
									match (got, acc) {
										(Hit(h), Found(f)) => h.t < f.t
										(Hit(_), Miss) => True
										(Miss, _) => False
									}
								match got {
									Hit(h) => if (nearer) Found({ t: h.t, body: Phys.Body.make(slot, e.gen), point: h.point, normal: h.normal }) else acc
									Miss => acc
								}
							}
						}
						Err(_) => acc
					},
			)
		match best {
			Miss => Ok(Miss)
			Found(f) => Ok(Hit({ body: f.body, x: f.point.x, y: f.point.y, z: f.point.z, nx: f.normal.x, ny: f.normal.y, nz: f.normal.z }))
		}
	}

	## The state hash of result n, for lockstep checks.
	hash : Sim(b), U64 -> Try(U64, [Gone, NotHashed])
	hash = |s, n|
		match s.seen.ring.row(n) {
			Ok(r) => {
				every = s.world.limits.hash_every.to_u64()
				if (every != 0 and n % every == 0) Ok(r.hash) else Err(NotHashed)
			}
			Err(_) => Err(Gone)
		}
}

# What two worlds must have in common to go on from each other's state.
config_bytes : Phys.Config -> List(U8)
config_bytes = |c| {
	(kind, k) =
		match c.latency {
			Fixed(n) => (0, n)
			WhenReady({ max }) => (1, max)
		}
	Wire.put(Wire.put(Wire.put(Wire.put(Wire.put_setup([], c), kind), k), c.keep), c.max_steps)
}

key_of : Phys.Body -> Slots.Key
key_of = |body| { slot: body.slot(), gen: body.gen() }

admitted : Sim(b), Phys.Spec -> Try({}, [Unsupported(Str)])
admitted = |s, spec| {
	loaded =
		match spec.shape {
			Loaded(g) => s.build.geometry.live({ slot: g.slot(), gen: g.gen() })
			_ => True
		}
	if (loaded) Phys.admit_body(spec, s.world.able) else Err(Unsupported("shape: the geometry is not loaded"))
}

# The joints of a removed body are gone with it, in slot order.
drop_joints : Slots(Sim.Joined), Phys.Body, U64 -> Slots(Sim.Joined)
drop_joints = |joints, body, step| {
	var $joints = joints
	var $slot = 0.U32
	end = if ($joints.is_empty()) 0 else $joints.touched().to_u32_wrap()
	while $slot < end {
		key =
			match $joints.entry($slot) {
				Ok(e) => if (e.died == 0 and (e.item.a == body or e.item.b == To(body))) Found(e.gen) else Other
				Err(_) => Other
			}
		match key {
			Found(gen) => {
				($joints, _) = $joints.remove({ slot: $slot, gen }, step)
			}
			Other => {}
		}
		$slot = $slot + 1
	}
	$joints
}

# Tests.

ball : Phys.Spec
ball = { kind: Dynamic, shape: Sphere({ r: 1.0 }), material: 0, layer: 1, mask: 1, report: True, bullet: False, at: Phys.identity }

posed : F32 -> Phys.Pose
posed = |z| { ..Phys.identity, z }

ball_at : F32 -> Phys.Spec
ball_at = |z| { ..ball, at: posed(z) }

cfg : Phys.Config
cfg = { ..Phys.config(8), history: 16, keep: 4, hash_every: 2, events_cap: 4, asks_cap: 2, stall_frames: 2 }

new_sim : Phys.Config -> Sim(Fake)
new_sim = |c| Sim.start(c, Fake.new(Fake.cpu)) ?? crash "refused"

spawn : Sim(Fake), Phys.Spec -> (Sim(Fake), Phys.Body)
spawn = |s, spec| {
	(s2, got) = s.add(spec)
	(s2, got ?? Phys.Body.make(99, 99))
}

## One whole turn: gate, then when it runs, seal; the answers arrive as `mail` says.
frame : Sim(Fake), Fake.Mail -> (Sim(Fake), Sim.Gate)
frame = |s, mail| {
	(s1, g) = s.turn(Vsync).take(mail).gate()
	if g == Hold {
		(s1, g)
	} else {
		(s2, _) = s1.seal([])
		(s2, g)
	}
}

run : Sim(Fake), List(Fake.Mail) -> (Sim(Fake), List(Sim.Gate))
run = |s, mails| {
	var $s = s
	var $log = []
	for mail in mails {
		(s1, g) = frame($s, mail)
		$s = s1
		$log = $log.append(g)
	}
	($s, $log)
}

all : U64 -> List(Fake.Mail)
all = |n| List.repeat(All, n)

# Admission comes from the backend's caps.
expect Sim.start({ ..cfg, capacity: 17 }, Fake.new(Fake.cpu)).is_err()
expect Sim.start({ ..cfg, latency: Fixed(3) }, Fake.new(Fake.cpu)).is_err()
expect Sim.start(cfg, Fake.new(Fake.cpu)).is_ok()

# The first batch starts with the config; a record of each call follows.
expect {
	(s1, a) = spawn(new_sim(cfg), ball)
	s2 = s1.drive(a, Place(posed(2.0))).remove(a)
	(_, pen) = s2.seal([])
	match pen {
		[(1, batch)] => Wire.batch_head(batch) == Ok({ step: 1, epoch: 0 }) and ops(batch) == [8, 1, 3, 2]
		_ => False
	}
}

# A drive or remove of a stale handle writes nothing.
expect {
	(s1, a) = spawn(new_sim(cfg), ball)
	s2 = s1.remove(a).remove(a).drive(a, Place(posed(2.0)))
	(_, pen) = s2.seal([])
	pen.map(|(_, batch)| ops(batch)) == [[8, 1, 2]]
}

# The batch of the next step is empty, and `now` counts.
expect {
	(s1, pen1) = spawn(new_sim(cfg), ball).0.seal([])
	(s2, pen2) = s1.seal(pen1)
	s2.now() == 3 and pen2.map(|(n, batch)| (n, ops(batch))) == [(1, [8, 1]), (2, [])]
}

# add refuses a shape the backend has not, and a full world, and then changes nothing.
expect {
	s = new_sim({ ..cfg, capacity: 1 })
	(s1, hull) = s.add({ ..ball, shape: Hull(1) })
	(s2, a) = s1.add(ball)
	(s3, b) = s2.add(ball)
	(_, pen) = s3.seal([])
	hull == Err(Unsupported("shape")) and a == Ok(Phys.Body.make(0, 0)) and b == Err(Full) and pen.map(|(_, x)| ops(x)) == [[8, 1]]
}

# Fixed(1): step m reads m - 1; the pose and events are those of that step.
expect {
	(s1, a) = spawn(new_sim(cfg), ball_at(5.0))
	(s2, b) = spawn(s1, ball_at(9.0))
	before = s2.pose(a)
	(s3, g1) = frame(s2, All)
	s4 = s3.drive(a, Place(posed(6.0)))
	(s5, g2) = frame(s4, All)
	(s6, g3) = s5.turn(Vsync).take(All).gate()
	g1 == Ready(0) and g2 == Ready(1) and g3 == Ready(2) and s6.view_step() == 2
		and before == Ok(posed(5.0)) and s6.pose(a) == Ok(posed(6.0)) and s6.pose(b) == Ok(posed(9.0))
		and impulses(s6) == [2.0]
}

# Fixed(2): step m reads m - 2, also when a newer result is there.
expect {
	s = new_sim({ ..cfg, latency: Fixed(2) })
	(_, log) = run(s, all(4))
	log == [Ready(0), Ready(0), Ready(1), Ready(2)]
}

# With no answer the step holds, does not wait, and runs when it arrives.
expect {
	(s1, _) = frame(spawn(new_sim(cfg), ball).0, Nothing)
	(s2, g1) = frame(s1, Nothing)
	held = s2.held()
	can = s2.can_run()
	(s3, g2) = frame(s2, All)
	g1 == Hold and held and !can and s2.hold_count() == 1 and s2.now() == 2 and g2 == Ready(1) and !s3.held()
}

# A hold that ends in an arrival turn counts as late, not as a new hold.
expect {
	(s1, _) = frame(new_sim(cfg), Nothing)
	(s2, g1) = frame(s1, Nothing)
	(s3, g2) = s2.turn(Arrival(1)).take(All).gate()
	g1 == Hold and g2 == Ready(1) and s3.hold_count() == 1 and s3.late_count() == 1
}

# A lost result: the step runs on the older view, with no events of the lost step.
expect {
	(s1, a) = spawn(spawn(new_sim(cfg), ball).0, ball)
	(s2, log) = run(s1, [All, All, Fail(11)])
	(s3, g) = s2.turn(Vsync).take(All).gate()
	log == [Ready(0), Ready(1), Lost({ step: 2, view: 1 })] and s3.pose(a).is_ok() and g == Ready(3) and impulses(s3) == [3.0]
}

# An answer that never comes gives Lost after stall_frames.
expect {
	(_, log) = run(new_sim(cfg), [Nothing, Nothing, Nothing, Nothing, Nothing])
	log == [Ready(0), Hold, Hold, Hold, Lost({ step: 1, view: 0 })]
}

# A broken result is a lost one: no stall.
expect {
	(s1, _) = new_sim(cfg).seal([])
	bytes = Wire.Bytes.new([1, 2, 3, 4])
	seen = Sim.receive(s1.seen, { stamp: 1, status: 200, at: 0, len: 4 }, bytes, s1.now(), False)
	(_, g) = seen.late.gate(2)
	g == Lost({ step: 1, view: 0, from: 1, to: 1 })
}

# A result of a step that is not sealed is ignored.
expect {
	s = new_sim(cfg)
	bytes = Wire.Writer.new(64).begin(5, 0, 0).end().bytes()
	seen = Sim.receive(s.seen, { stamp: 5, status: 200, at: 0, len: bytes.len().to_u32_wrap() }, Wire.Bytes.new(bytes), 2, False)
	!seen.ring.holds(5)
}

# The same answer twice does nothing more.
expect {
	(s1, _) = spawn(spawn(new_sim(cfg), ball).0, ball)
	(s2, log) = run(s1, [Twice, Twice, Twice])
	log == [Ready(0), Ready(1), Ready(2)] and impulses(s2) == [2.0]
}

# WhenReady: the events of two results that come together are folded once, in step order.
expect {
	c = { ..cfg, latency: WhenReady({ max: 2 }) }
	(s1, _) = spawn(spawn(new_sim(c), ball).0, ball)
	(s2, log) = run(s1, [Nothing, Nothing])
	(s3, g) = s2.turn(Vsync).take(All).gate()
	both = impulses(s3)
	(s4, _) = s3.seal([])
	(s5, _) = s4.turn(Vsync).take(Nothing).gate()
	log == [Ready(0), Ready(0)] and g == Ready(2) and both == [1.0, 2.0] and impulses(s5) == []
}

# An answer is Pending until the view of its step, then Ready, and Gone for an id never given.
expect {
	(s1, a) = spawn(new_sim(cfg), ball)
	(s2, id) = s1.ask(ray)
	unsealed = s2.answer(0)
	(s3, _) = s2.seal([])
	(s4, _) = s3.turn(Vsync).take(All).gate()
	id == Ok(0) and unsealed == Pending and s3.answer(0) == Pending
		and s4.answer(0) == Ready(Hit({ body: a, x: 1.0, y: 0.0, z: 0.0, nx: 0.0, ny: 1.0, nz: 0.0 }))
		and s4.answer(1) == Gone
}

# Fixed(2): the answer of step 1 shows at step 3, though it arrived before.
expect {
	(s1, _) = new_sim({ ..cfg, latency: Fixed(2) }).ask(ray)
	(s2, _) = frame(s1, All)
	(s3, _) = frame(s2, All)
	early = s3.answer(0)
	(s4, _) = s3.turn(Vsync).take(All).gate()
	early == Pending and s4.answer(0) == Ready(Miss)
}

# asks_cap asks a step, and the count starts again in the next step.
expect {
	(s1, a) = new_sim(cfg).ask(ray)
	(s2, b) = s1.ask(ray)
	(s3, c) = s2.ask(ray)
	(s4, _) = s3.seal([])
	(_, d) = s4.ask(ray)
	a == Ok(0) and b == Ok(1) and c == Err(Full) and d == Ok(2)
}

# Past(n): n is a sealed step inside the history.
expect {
	(s, _) = run(new_sim({ ..cfg, history: 2 }), all(3))
	past = |n| s.ask({ ..ray, at: Past(n) }).1.is_ok()
	s.now() == 4 and !past(0) and !past(1) and past(2) and past(3) and !past(4)
}
expect !new_sim({ ..cfg, history: 0 }).ask({ ..ray, at: Past(1) }).1.is_ok()

# A removed body is Gone at once; a body added after the view is not in it.
expect {
	(s1, a) = spawn(new_sim(cfg), ball)
	(s2, _) = run(s1, all(3))
	(s3, b) = spawn(s2, ball_at(3.0))
	s4 = s3.remove(a)
	s3.pose(b) == Err(NotInView) and s4.pose(a) == Err(Gone) and s4.pose(Phys.Body.make(5, 0)) == Err(Gone)
}

# The handle of an old body does not read the new body of its slot, and fold_bodies skips it.
expect {
	(s1, a) = spawn(spawn(new_sim({ ..cfg, keep: 0 }), ball).0, ball_at(2.0))
	(s2, _) = run(s1, all(2))
	first = s2.fold_bodies([], |acc, body, p| acc.append((body.slot(), p.z)))
	s3 = s2.remove(Phys.Body.make(0, 0))
	(s4, b) = spawn(s3, ball)
	first == [(0, 0.0), (1, 2.0)] and b == Phys.Body.make(0, 1) and s4.pose(Phys.Body.make(0, 0)) == Err(Gone) and s4.pose(b) == Err(NotInView)
		and s4.fold_bodies([], |acc, body, _| acc.append(body.slot())) == [1] and a != Phys.Body.make(0, 0)
}

# hash: by the hash_every of the world.
expect {
	(s, _) = run(new_sim(cfg), all(4))
	s.hash(2) == Ok(2000) and s.hash(1) == Err(NotHashed) and s.hash(9) == Err(Gone) and s.hash(0) == Err(Gone)
}

# ray_at: the nearest body of a kept view, by mask; older than `keep` views is Gone.
expect {
	(s1, far) = spawn(new_sim(cfg), ball_at(9.0))
	(s2, near) = spawn(s1, ball_at(5.0))
	(s3, _) = run(s2, all(2))
	s4 = s3.drive(near, Place(posed(20.0)))
	(s5, _) = run(s4, all(3))
	old = s5.ray_at(1, ray)
	new = s5.ray_at(4, ray)
	s5.view_step() == 4 and hit_of(old) == Ok((near, 4.0)) and hit_of(new) == Ok((far, 8.0))
		and s5.ray_at(4, { ..ray, mask: 2 }) == Ok(Miss)
		and s5.ray_at(5, ray) == Err(Gone) and s5.ray_at(0, ray) == Err(Gone)
}

# keep views back are kept, one more is Gone.
expect {
	(s, _) = run(spawn(new_sim(cfg), ball_at(5.0)).0, all(8))
	s.view_step() == 7 and s.ray_at(3, ray).is_ok() and s.ray_at(2, ray) == Err(Gone)
}

# A body removed later is still hit in the views that have it; a new one is not.
expect {
	(s1, a) = spawn(new_sim(cfg), ball_at(5.0))
	(s2, _) = run(s1, all(3))
	(s3, _) = spawn(s2.remove(a), ball_at(3.0))
	(s4, _) = run(s3, all(2))
	(n, m) = (s4.ray_at(3, ray), s4.ray_at(4, ray))
	hit_of(n) == Ok((a, 4.0)) and hit_of(m).map_ok(|(_, t)| t) == Ok(2.0)
}

# Overlap: the nearest within r, the lower slot when two are equal.
expect {
	(s1, a) = spawn(new_sim(cfg), ball_at(3.0))
	(s2, _) = spawn(s1, ball_at(-3.0))
	(s3, _) = run(s2, all(2))
	got = s3.ray_at(1, { ..ray, what: Overlap({ r: 2.5 }) })
	none = s3.ray_at(1, { ..ray, what: Overlap({ r: 1.5 }) })
	still = s3.ray_at(1, { ..ray, what: Ray({ dx: 0.0, dy: 0.0, dz: 0.0, len: 9.0 }) })
	got == Ok(Hit({ body: a, x: 0.0, y: 0.0, z: 2.0, nx: 0.0, ny: 0.0, nz: -1.0 })) and none == Ok(Miss) and still == Ok(Miss)
}

# The velocities of a world that asks for them.
expect {
	(s1, a) = spawn(new_sim({ ..cfg, out: { poses: All, velocities: True } }), ball_at(5.0))
	(s2, _) = run(s1, all(2))
	s2.velocity(a) == Ok({ vx: 0.0, vy: 0.0, vz: 0.0, wx: 0.0, wy: 0.0, wz: 0.0 }) and s2.pose(a) == Ok(posed(5.0)) and new_sim(cfg).velocity(a) == Err(Gone)
}

# A snapshot comes with the result of its step, once.
expect {
	(s1, ticket) = new_sim(cfg).snapshot()
	(s2, _) = frame(s1, Nothing)
	(s3, early) = s2.take_snapshot()
	(s4, got) = s3.take(All).take_snapshot()
	(_, again) = s4.take_snapshot()
	ticket == 1 and early == NoSnapshot and got == Snapshot({ ticket: 1, step: 1, bytes: [1, 2, 3, 4, 1] }) and again == NoSnapshot
}

# correct: the batch carries the new epoch, and the re-run results replace the old ones.
expect {
	(s1, a) = spawn(new_sim(cfg), ball)
	(s2, _) = run(s1, all(3))
	s3 = s2.correct(1, [9, 9]).drive(a, Place(posed(7.0)))
	(s4, pen) = s3.seal([])
	s5 = s4.turn(Vsync).take(All)
	heads = pen.map(|(n, batch)| (Wire.batch_head(batch), n, ops(batch)))
	heads == [(Ok({ step: 4, epoch: 1 }), 4, [5, 3])]
		and s5.seen.ring.pose(2, a.slot()) == Ok(posed(7.0)) and s5.seen.ring.pose(4, a.slot()) == Ok(posed(7.0))
		and s5.seen.ring.row(2).map_ok(|r| r.epoch) == Ok(1)
}

# correct does nothing for a step that is not sealed, or a backend with no restore.
expect {
	(_, pen) = new_sim(cfg).correct(1, [1]).seal([])
	s = Sim.start(cfg, Fake.new({ ..Fake.cpu, restore: False })) ?? crash "refused"
	(s1, _) = s.seal([])
	(_, pen2) = s1.correct(1, [1]).seal([])
	pen.map(|(_, b)| ops(b)) == [[8]] and pen2.map(|(_, b)| ops(b)) == [[]]
}

# A hold keeps the view of the last step that ran.
expect {
	(s1, _) = run(new_sim(cfg), all(2))
	(s2, g1) = frame(s1, All)
	(s3, g2) = frame(s2, Nothing)
	g1 == Ready(2) and g2 == Hold and s3.view_step() == 2
}

# fold_bodies leaves out a removed body whose slot is still free.
expect {
	(s1, a) = spawn(spawn(new_sim(cfg), ball).0, ball)
	(s2, _) = run(s1, all(2))
	s2.remove(a).fold_bodies([], |acc, body, _| acc.append(body.slot())) == [0]
}

# A body that took a slot after the view is not hit in it.
expect {
	(s1, a) = spawn(new_sim({ ..cfg, keep: 0 }), ball_at(5.0))
	(s2, _) = run(s1, all(2))
	(s3, b) = spawn(s2.remove(a), ball_at(3.0))
	b.slot() == 0 and s2.ray_at(1, ray).map_ok(|x| x != Miss) == Ok(True) and s3.ray_at(1, ray) == Ok(Miss)
}

# Kept views have rows of their own, also when `keep` is above the steps in flight.
expect {
	(s, _) = run(spawn(new_sim({ ..cfg, keep: 10 }), ball_at(5.0)).0, all(14))
	s.view_step() == 13 and s.ray_at(3, ray).is_ok() and s.ray_at(2, ray) == Err(Gone)
}

ray : Phys.Ask
ray = { what: Ray({ dx: 0.0, dy: 0.0, dz: 2.0, len: 100.0 }), from: Phys.identity, mask: 1, at: Now }

ops : List(U8) -> List(U32)
ops = |batch| {
	var $at = Wire.first_record
	var $out = []
	var $more = True
	while $more {
		match Wire.next(batch, $at) {
			Next(_, end) => {
				$out = $out.append(Wire.word_at(batch, $at).bitwise_and(0xFFFF))
				$at = end
			}
			_ => {
				$more = False
			}
		}
	}
	$out
}

impulses : Sim(Fake) -> List(F32)
impulses = |s|
	s.fold_events(
		[],
		|acc, e|
			match e {
				Hit(h) => acc.append(h.impulse)
				_ => acc
			},
	)

hit_of : Try(Phys.Answer, [Gone]) -> Try((Phys.Body, F32), [NoHit])
hit_of = |got|
	match got {
		Ok(Hit(h)) => Ok((h.body, h.z))
		_ => Err(NoHit)
	}

# A replay forces the view of a step; `shape` reads what `add` got.
expect {
	(s0, a) = spawn(new_sim({ ..cfg, latency: WhenReady({ max: 2 }) }), ball)
	(s1, _) = s0.seal([])
	(s2, _) = s1.turn(Vsync).take(Nothing).gate()
	(s3, pen) = s2.seal([])
	held = s3.turn(Vsync).take(Nothing).gate_view(2)
	(s4, got) = s3.turn(Vsync).take(All).gate_view(1)
	answered = s3.turn(Vsync).take(All)
	held.1 == Hold and !s3.can_run_view(2) and answered.can_run_view(2) and !answered.can_run_view(3) and answered.can_run() and got == Ready(1) and s4.view_step() == 1
		and s4.shape(a) == Ok(Sphere({ r: 1.0 })) and s4.remove(a).shape(a) == Err(Gone) and s4.kind(a) == Ok(Dynamic) and s4.remove(a).kind(a) == Err(Gone) and pen.len() == 1
}

# The spec of `add` reaches the backend whole, and `velocity` reads what comes back.
expect {
	c = { ..cfg, out: { poses: All, velocities: True } }
	(s1, a) = spawn(new_sim(c), { ..ball, velocity: { ..Phys.still, vy: 3.0 } })
	(s2, _) = run(s1, all(2))
	s2.velocity(a) == Ok({ ..Phys.still, vy: 3.0 })
}

# grounded: of characters, from the view.
expect {
	capsule = { ..ball, kind: Character, shape: Capsule({ r: 0.5, half: 0.5 }) }
	(s1, low) = spawn(new_sim(cfg), capsule)
	(s2, high) = spawn(s1, { ..capsule, at: { ..Phys.identity, y: 2.0 } })
	(s3, other) = spawn(s2, ball)
	(s4, _) = run(s3, all(2))
	s3.grounded(low) == Err(NotInView) and s4.grounded(low) == Ok(True) and s4.grounded(high) == Ok(False) and s4.grounded(other) == Ok(False)
		and s4.remove(low).grounded(low) == Err(Gone) and s4.pose(low) == Ok(Phys.identity)
}

# A hit has its point and its normal.
expect {
	(s1, _) = spawn(spawn(new_sim(cfg), ball_at(4.0)).0, ball)
	(s2, _) = run(s1, all(2))
	s2.fold_events([], |acc, e| acc.append(e)) == [Hit({ a: Phys.Body.make(0, 0), b: Phys.Body.make(1, 0), impulse: 1.0, at: { x: 0.0, y: 0.0, z: 4.0 }, normal: { x: 0.0, y: 1.0, z: 0.0 } })]
}

grid : Phys.Collider
grid = Heights({ side: 2, step: 1.0, data: List.repeat(0, 16) })

on : Phys.Geometry -> Phys.Spec
on = |g| { ..Phys.solid(Loaded(g), Phys.identity), kind: Static }

no_geometry : Phys.Geometry
no_geometry = Phys.Geometry.make(99, 0)

# load gives the handle at once, a body can use it in the same step, and unload takes it away.
expect {
	(s1, got) = new_sim({ ..cfg, geometry_cap: 1 }).load(grid)
	g = got ?? no_geometry
	(s2, body) = s1.add(on(g))
	(s3, full) = s2.load(grid)
	(s4, pen) = s3.seal([])
	s5 = s4.unload(g).unload(g)
	(s6, late) = s5.add(on(g))
	(s7, pen2) = s6.seal(pen)
	got == Ok(Phys.Geometry.make(0, 0)) and body.is_ok() and full == Err(Full) and late.is_err()
		and pen2.map(|(_, b)| ops(b)) == [[8, 9, 1], [10]]
		and s4.backend_of().geometry() == [{ geometry: g, bytes: List.repeat(0, 16) }] and s7.backend_of().geometry() == []
}

# A slot of geometry is free again `history` steps after its unload, with a new generation.
expect {
	(s1, got) = new_sim({ ..cfg, geometry_cap: 1, history: 3 }).load(grid)
	s2 = s1.unload(got ?? no_geometry)
	(s3, _) = run(s2, all(2))
	(s4, _) = run(s3, all(1))
	s3.now() == 3 and s3.load(grid).1 == Err(Full) and s4.load(grid).1 == Ok(Phys.Geometry.make(0, 1))
}

# load refuses bytes of another size, and a kind that the backend has not.
expect {
	c = { ..cfg, geometry_cap: 1 }
	s = Sim.start(c, Fake.new({ ..Fake.cpu, geometry: [Triangles] })) ?? crash "refused"
	new_sim(c).load(Heights({ side: 3, step: 1.0, data: List.repeat(0, 16) })).1.is_err() and new_sim(c).load(Triangles([])).1.is_err()
		and s.load(grid).1 == Err(Unsupported("geometry")) and s.load(Triangles(Wire.put_triangles([], [], []))).1.is_ok()
}

link : Phys.Body, Phys.Body -> Phys.JointSpec
link = |a, b| { a, b: To(b), on_a: Phys.identity, on_b: Phys.identity, kind: Hinge({ lo: 0.0, hi: 1.0, motor: Off }), collide: False, break_at: Impulse(5.0) }

jointed : Phys.Config
jointed = { ..cfg, joints_cap: 2 }

joined : Sim(Fake), Phys.JointSpec -> (Sim(Fake), Phys.Joint)
joined = |s, spec| {
	(s2, got) = s.join(spec)
	(s2, got ?? Phys.Joint.make(99, 99))
}

pair : Phys.Config -> { s : Sim(Fake), a : Phys.Body, b : Phys.Body, joint : Phys.Joint }
pair = |c| {
	(s1, a) = spawn(new_sim(c), ball)
	(s2, b) = spawn(s1, ball)
	(s3, joint) = joined(s2, link(a, b))
	{ s: s3, a, b, joint }
}

# join, steer and unjoin reach the backend. A stale handle writes nothing.
expect {
	{ s, joint, .. } = pair(jointed)
	motor = Speed({ target: 1.0, max: 2.0 })
	(s1, pen) = s.steer(joint, motor).seal([])
	(s2, pen2) = s1.unjoin(joint).unjoin(joint).steer(joint, Off).seal(pen)
	joint == Phys.Joint.make(0, 0) and pen2.map(|(_, b)| ops(b)) == [[8, 1, 1, 7, 7], [7]]
		and s1.backend_of().joints().map(|j| (j.joint, j.motor)) == [(joint, motor)] and s2.backend_of().joints() == []
}

# steer needs a joint with a motor and a backend that has motors.
expect {
	{ s, a, b, joint } = pair(jointed)
	(s1, rope) = joined(s, { ..link(a, b), kind: Rope({ min: 0.0, max: 1.0, spring: Hard }) })
	(_, pen) = s1.steer(rope, Speed({ target: 1.0, max: 1.0 })).seal([])
	plain = Sim.start(jointed, Fake.new({ ..Fake.cpu, joints: [Hinge] })) ?? crash "refused"
	(p1, x) = spawn(plain, ball)
	(p2, j) = joined(p1, { ..link(x, x), b: World })
	(_, pen2) = p2.steer(j, Speed({ target: 1.0, max: 1.0 })).seal([])
	joint != rope and pen.map(|(_, batch)| ops(batch)) == [[8, 1, 1, 7, 7]] and pen2.map(|(_, batch)| ops(batch)) == [[8, 1, 7]]
}

# join refuses a removed body, a kind that the backend has not, and one joint too many.
expect {
	{ s, a, b, .. } = pair(jointed)
	(s1, _) = joined(s, link(a, b))
	full = s1.join(link(a, b)).1
	(s2, c) = spawn(s, ball)
	s3 = s2.remove(c)
	full == Err(Full) and s3.join(link(a, c)).1 == Err(Gone) and s3.join(link(c, a)).1 == Err(Gone) and s3.join({ ..link(a, b), kind: Fixed }).1 == Err(Unsupported("joint"))
		and new_sim(cfg).join(link(a, b)).1 == Err(Gone)
}

# The joints of a removed body go with it, with no record, and their slots are free at once.
expect {
	{ s, a, b, joint } = pair(jointed)
	(s1, pinned) = joined(s, { ..link(b, a), b: World })
	s2 = s1.remove(a).unjoin(joint)
	(s3, again) = joined(s2, { ..link(b, a), b: World })
	(s4, pen) = s3.unjoin(pinned).seal([])
	other_end = s.remove(b).unjoin(joint).seal([]).1
	other_end.map(|(_, batch)| ops(batch)) == [[8, 1, 1, 7, 2]] and again == Phys.Joint.make(0, 1) and pen.map(|(_, batch)| ops(batch)) == [[8, 1, 1, 7, 7, 2, 7, 7]] and s4.backend_of().joints().map(|j| j.joint) == [again]
}

broke : Sim(Fake) -> List(Phys.Joint)
broke = |s|
	s.fold_events(
		[],
		|acc, e|
			match e {
				Broke(j) => acc.append(j)
				_ => acc
			},
	)

kick : Phys.Drive
kick = Kick({ ix: 9.0, iy: 0.0, iz: 0.0 })

# Broke comes once. Its handle is stale from that gate on, and the slot is free.
expect {
	{ s, a, b, joint } = pair({ ..jointed, joints_cap: 1 })
	(s1, _) = s.drive(a, kick).seal([])
	before = s1.join(link(a, b)).1
	(s2, _) = s1.turn(Vsync).take(All).gate()
	(s3, again) = joined(s2, link(a, b))
	(s4, _) = run(s3, all(1))
	(s5, _) = s4.turn(Vsync).take(All).gate()
	before == Err(Full) and broke(s2) == [joint] and again == Phys.Joint.make(0, 1) and broke(s5) == [] and s5.unjoin(joint).join(link(a, b)).1 == Err(Full)
}

# A joint that breaks only in the steps that a correction runs again is free at the next gate.
expect {
	{ s, a, b, .. } = pair({ ..jointed, joints_cap: 1 })
	(s1, _) = run(s, all(4))
	(s2, _) = s1.take(All).correct(2, [9]).drive(a, kick).seal([])
	taken = s2.join(link(a, b)).1
	(s3, _) = s2.turn(Vsync).take(All).gate()
	taken == Err(Full) and s3.join(link(a, b)).1 == Ok(Phys.Joint.make(0, 1))
}
