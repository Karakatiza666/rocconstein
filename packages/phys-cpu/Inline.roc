## The backend that runs the CPU world on the main thread, in `send`. For tests, for hosts
## with no Worker service, and for rollback lockstep. The results of `send` arrive at the next
## `take`; call `take` again after `seal`, so a `Fixed(1)` world never holds.
import phys.Phys
import phys.Sim
import phys.Snapshot
import phys.Wire
import CpuWorld
import Mesh

Inline :: { world : CpuWorld, out : Wire.Writer, arrivals : List(Wire.Arrival) }.{

	## A backend with these meshes for `Mesh(id)` shapes.
	new : List(Mesh.Source) -> Inline
	new = |meshes| { world: CpuWorld.new(meshes), out: Wire.Writer.new(65536), arrivals: List.with_capacity(8) }

	caps : Inline -> Phys.Caps
	caps = |_| CpuWorld.caps

	## Run the batch of `step` at once. The pen is not used.
	send : Inline, p, U64, List(U8) -> (Inline, p)
	send = |b, pen, step, batch| {
		{ world, out, arrivals } = b
		start = out.bytes().len()
		(world2, out2) = world.run(batch, out)
		len = out2.bytes().len() - start
		({ world: world2, out: out2, arrivals: arrivals.append({ stamp: step, status: 200, at: start, len: len.to_u32_wrap() }) }, pen)
	}

	## The results of every `send` since the last `take`, in step order. The frame input `m`
	## is not used.
	take : Inline, m, a, (a, Wire.Arrival, Wire.Bytes -> a) -> (Inline, a)
	take = |b, _mail, acc, f| {
		{ world, out, arrivals } = b
		if arrivals.is_empty() {
			return ({ world, out, arrivals }, acc)
		}
		src = Wire.Bytes.new(out.bytes())
		acc2 = arrivals.fold(acc, |a, arrival| f(a, arrival, src))
		({ world, out: out.clear(), arrivals: arrivals.clear() }, acc2)
	}

	## The world, for a snapshot or a check.
	cpu : Inline -> CpuWorld
	cpu = |b| b.world
}

# Tests.

conf : Phys.Config
conf = { ..Phys.config(8), hash_every: 1, history: 8, keep: 4 }

ball : Phys.Spec
ball = { kind: Dynamic, shape: Sphere({ r: 0.5 }), material: 0, layer: 1, mask: 1, report: True, bullet: False, at: { ..Phys.identity, y: 2.0 } }

slab : Phys.Spec
slab = { ..ball, kind: Static, shape: Box({ hx: 10.0, hy: 1.0, hz: 10.0 }), report: False, at: { ..Phys.identity, y: -1.0 } }

started : Phys.Config -> Sim(Inline)
started = |c| Sim.start(c, Inline.new([])) ?? crash "refused"

## One frame turn as game runs it: turn, take, gate, seal, and take again.
frame : Sim(Inline) -> (Sim(Inline), Sim.Gate)
frame = |s| {
	(s1, g) = s.turn(Vsync).take({}).gate()
	(s2, _) = s1.seal({})
	(s2.take({}), g)
}

frames : Sim(Inline), U64 -> (Sim(Inline), List(Sim.Gate))
frames = |s, n| {
	var $s = s
	var $log = []
	var $i = 0.U64
	while $i < n {
		(s1, g) = frame($s)
		$s = s1
		$log = $log.append(g)
		$i = $i + 1
	}
	($s, $log)
}

# Admission: the caps of the CPU world.
expect Sim.start({ ..conf, capacity: 4097 }, Inline.new([])).is_err() and Sim.start({ ..conf, history: 65 }, Inline.new([])).is_err()
expect Sim.start({ ..conf, sync: Lockstep }, Inline.new([])).is_ok() and Sim.start({ ..conf, latency: Fixed(2) }, Inline.new([])).is_ok()
expect {
	(s, got) = started(conf).add({ ..ball, shape: Hull(1) })
	got == Err(Unsupported("shape")) and s.now() == 1
}

# Fixed(1) inline never holds: step m reads the result of m - 1, the pose of the world.
expect {
	(s1, a) = started(conf).add(ball)
	(s2, _) = s1.add(slab)
	body = a ?? Phys.Body.make(9, 9)
	(s3, log) = frames(s2, 30)
	view = s3.turn(Vsync).take({}).gate()
	pose = view.0.pose(body) ?? Phys.identity
	log == List.repeat(0, 30).map_with_index(|_, i| Ready(i)) and view.1 == Ready(30) and s3.hold_count() == 0 and s3.now() == 31
		and pose.y < 2.0 and pose.y > 0.4
}

# An ask is answered in the view of the next step; the hash is that of the result.
expect {
	(s1, _) = started(conf).add(slab)
	(s2, _) = frames(s1, 2)
	(s3, id) = s2.turn(Vsync).take({}).gate().0.ask({ what: Ray({ dx: 0.0, dy: -1.0, dz: 0.0, len: 10.0 }), from: { ..Phys.identity, y: 5.0 }, mask: 1, at: Now })
	(s4, _) = s3.seal({})
	(s5, _) = s4.take({}).turn(Vsync).gate()
	match (id, s5.answer(id ?? 99)) {
		(Ok(_), Ready(Hit(h))) => h.y == 0.0 and h.ny == 1.0 and s5.hash(3).is_ok()
		_ => False
	}
}

# A new world on the backend of another world has none of its bodies, as after a load: a wall of
# the old one is not there.
expect {
	wall = { ..slab, shape: Box({ hx: 3.0, hy: 0.2, hz: 3.0 }), at: { ..Phys.identity, y: 1.0 } }
	(one, _) = started(conf).add(ball)
	# In a slot that the new world does not fill.
	(old, _) = one.add(wall)
	(ran, _) = frames(old, 3)
	(fresh, got) = (Sim.start(conf, ran.backend_of()) ?? crash "refused").add({ ..ball, at: { ..Phys.identity, y: 3.0 } })
	(fell, _) = frames(fresh, 60)
	height(fell.turn(Vsync).take({}).gate().0, got ?? Phys.Body.make(9, 9)) < 0.0
}

hashes : Sim(Inline) -> List(U64)
hashes = |s| [5, 6, 7].map(|n| s.hash(n) ?? 0)

height : Sim(Inline), Phys.Body -> F32
height = |s, body| (s.pose(body) ?? Phys.identity).y

## A turn whose step corrects from step 4, then the next turn.
again : Sim(Inline), List(U8) -> Sim(Inline)
again = |s, bytes| {
	(x, _) = s.turn(Vsync).take({}).gate()
	(y, _) = x.correct(4, bytes).seal({})
	(z, _) = y.take({}).turn(Vsync).take({}).gate()
	z
}

# A snapshot comes back. A correction from it runs the steps again: from the same snapshot
# with the same hashes, from a changed one with new results that replace the old ones.
expect {
	(s1, a) = started(conf).add(ball)
	(s2, _) = s1.add(slab)
	body = a ?? Phys.Body.make(9, 9)
	(s3, _) = frames(s2, 3)
	(s4, ticket) = s3.turn(Vsync).take({}).gate().0.snapshot()
	(s5, _) = s4.seal({})
	(s6, got) = s5.take({}).take_snapshot()
	(s7, _) = frames(s6, 3)
	old = hashes(s7)
	match got {
		Snapshot(snap) => {
			same = again(s7, snap.bytes)
			world = Snapshot.decode(snap.bytes) ?? { step: 0, bodies: [], joints: [], geometry: [], private: NoPrivate }
			lifted = Snapshot.encode({ ..world, bodies: world.bodies.map(|b| if (b.slot == 0) { ..b, pose: { ..b.pose, y: b.pose.y + 1.0 } } else b) })
			moved = again(s7, lifted)
			y = |s| height(s, body)
			ticket == 1 and snap.step == 4 and hashes(same) == old and old.all(|h| h != 0) and hashes(moved) != old and y(moved) > y(same) + 0.5
		}
		NoSnapshot => False
	}
}

# Two sends before one take: each result is found at its own offset.
expect {
	(s1, _) = started({ ..conf, latency: Fixed(2) }).add(slab)
	(s2, _) = s1.turn(Vsync).take({}).gate().0.seal({})
	(s3, _) = s2.turn(Vsync).gate().0.seal({})
	(s4, g) = s3.turn(Vsync).take({}).gate()
	(s5, g2) = s4.seal({}).0.turn(Vsync).take({}).gate()
	g == Ready(1) and g2 == Ready(2) and s5.hash(2).is_ok()
}

# freeze and resume: the state of a world from one `Sim` to a new one.

## A config with room for joints, and with the hash of each step.
kept_config : Phys.Config
kept_config = { ..conf, capacity: 12, joints_cap: 4, hash_every: 1, out: { poses: All, velocities: True } }

## The world of a new game: the floor.
floored : Phys.Config -> Sim(Inline)
floored = |c| started(c).add(slab).0

## The script of the game, by step: a ball on a rope, a lift with a character on it that goes to
## and fro, and a pile of boxes. A kick now and then.
script : Sim(Inline) -> Sim(Inline)
script = |s| {
	step = s.now()
	if step == 1 {
		lift = { ..ball, kind: Kinematic, shape: Box({ hx: 1.0, hy: 0.25, hz: 1.0 }), at: { ..Phys.identity, x: 4.0, y: 1.0 } }
		(s1, _) = s.add(lift)
		(s2, _) = s1.add({ ..ball, kind: Character, shape: Capsule({ r: 0.4, half: 0.5 }), at: { ..Phys.identity, x: 4.0, y: 2.16 } })
		(s3, hung) = s2.add({ ..ball, at: { ..Phys.identity, x: -3.0, y: 3.0 } })
		(s4, _) = s3.join({ a: hung ?? Phys.Body.make(9, 9), b: World, on_a: Phys.identity, on_b: { ..Phys.identity, x: -4.0, y: 4.0 }, kind: Rope({ min: 0.0, max: 1.0, spring: Hard }), collide: False, break_at: Never })
		var $s = s4
		for y in [0.0.F32, 1.0, 2.0] {
			$s = $s.add({ ..ball, shape: Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), at: { ..Phys.identity, x: 8.0, y: y + 0.5 } }).0
		}
		$s
	} else {
		x = 4.0 + (step % 40).to_f32() / 40.0
		moved = s.drive(Phys.Body.make(1, 0), Place({ ..Phys.identity, x, y: 1.0 }))
		if (step % 7 == 0) moved.drive(Phys.Body.make(3, 0), Kick({ ix: 0.3, iy: 0.0, iz: 0.0 })) else moved
	}
}

## One step of the script and what it shows: hash, events and poses.
played : Sim(Inline) -> (Sim(Inline), List(U64))
played = |s| {
	(s1, _) = s.turn(Vsync).take({}).gate()
	head = [s1.view_step(), s1.hash(s1.view_step()) ?? 0]
	events = s1.fold_events(head, |l, e| match e {
		Begin(p) => l.append(1).append(p.a.slot().to_u64()).append(p.b.slot().to_u64())
		End(p) => l.append(2).append(p.a.slot().to_u64()).append(p.b.slot().to_u64())
		_ => l.append(3)
	})
	seen = s1.fold_bodies(events, |l, body, p| l.append(body.slot().to_u64()).append(p.x.to_bits().to_u64()).append(p.y.to_bits().to_u64()).append(if (s1.grounded(body) ?? False) 1 else 0))
	(s2, _) = script(s1).seal({})
	(s2.take({}), seen)
}

playing : Sim(Inline), U64 -> (Sim(Inline), List(List(U64)))
playing = |s, n| {
	var $s = s
	var $log = []
	var $i = 0.U64
	while $i < n {
		(next, seen) = played($s)
		$s = next
		$log = $log.append(seen)
		$i = $i + 1
	}
	($s, $log)
}

## The world after step `n`, held for a save.
held_at : Phys.Config, U64 -> Sim(Inline)
held_at = |c, n| {
	(before, _) = playing(floored(c), n - 1)
	played(before.checkpoint()).0
}

# A world that resumed from a frozen one shows the same bits as that one, from a lift with a
# rider, a rope, contacts and a pile that sleeps. So does the frozen world after `release`, and
# a world that resumed from a save of a resumed one.
expect {
	[Fixed(1), Fixed(2)].all(|latency| {
		c = { ..kept_config, latency }
		held = held_at(c, 90)
		bytes = held.freeze() ?? []
		(_, want) = playing(held.release(), 60)
		(_, unsaved) = playing(playing(floored(c), 90).0, 60)
		match floored(c).resume(bytes) {
			Ok(resumed) => {
				(_, got) = playing(resumed, 60)
				second = played(playing(resumed, 9).0.checkpoint()).0
				(_, resaved) = match floored(c).resume(second.freeze() ?? []) {
					Ok(r) => playing(r, 50)
					Err(_) => (second, [])
				}
				resumed.resumed() and resumed.now() == 91 and got == want and want == unsaved and resaved == want.drop_first(10)
					and !playing(resumed, 1).0.resumed()
			}
			Err(_) => False
		}
	})
}

# The script reads something: the views differ over time, contacts began, the rider is on the
# ground and the boxes rest.
expect {
	(_, log) = playing(floored(kept_config), 150)
	grounded = log.get(120) ?? []
	log.get(100) != log.get(120) and log.any(|w| w.len() > 30) and grounded.len() > 20
}

# A held world runs no step until `release`; `freeze` needs the checkpoint, its step sealed and
# no call since.
expect {
	held = held_at(kept_config, 5)
	(stuck, gate) = held.turn(Vsync).take({}).gate()
	(free, after) = stuck.release().turn(Vsync).take({}).gate()
	(touched, _) = held.add(ball)
	gate == Hold and !held.can_run() and !held.awaiting() and held.now() == 6 and after == Ready(5) and free.can_run()
		and held.freeze().is_ok() and touched.freeze() == Err(NotReady) and floored(kept_config).freeze() == Err(NotReady)
		and floored(kept_config).checkpoint().freeze() == Err(NotReady) and floored(kept_config).checkpoint().awaiting()
}

# A world of another config or another world with a step takes no state.
expect {
	bytes = held_at(kept_config, 5).freeze() ?? []
	other = floored({ ..kept_config, gravity: { x: 0.0, y: -1.0, z: 0.0 } }).resume(bytes)
	late = playing(floored(kept_config), 1).0.resume(bytes)
	cut = floored(kept_config).resume(bytes.sublist({ start: 0, len: bytes.len() - 4 }))
	bytes.len() > 500 and other.map_ok(|_| {}) == Err(Other) and late.map_ok(|_| {}) == Err(Other) and cut.map_ok(|_| {}) == Err(BadState)
}

## Resume from the bytes and run two steps, when they are taken. True: nothing to fail but a
## crash.
survives : List(U8) -> Bool
survives = |bytes|
	match floored(kept_config).resume(bytes) {
		Ok(s) => playing(s, 2).1.len() == 2
		Err(_) => True
	}

# A damaged state is refused or runs: each word in turn as a large count, a large number and a
# float that is not a number.
expect {
	bytes = held_at(kept_config, 70).freeze() ?? []
	var $at = 0.U64
	var $ok = bytes.len() > 0
	while $at < bytes.len() {
		for word in [0xFFFF_FFFF.U32, 0x0001_0000, 0x7FC0_0000] {
			$ok = $ok and survives(Wire.patch(bytes, $at, word))
		}
		$at = $at + 4
	}
	$ok
}

# The ids of the asks go on: an id that the saved world gave is not given again.
expect {
	down = { what: Ray({ dx: 0.0, dy: -1.0, dz: 0.0, len: 10.0 }), from: { ..Phys.identity, y: 5.0 }, mask: 1, at: Now }
	(asked, first) = floored(kept_config).ask(down)
	held = played(played(asked).0.checkpoint()).0
	bytes = held.freeze() ?? []
	match floored(kept_config).resume(bytes) {
		Ok(resumed) => first == Ok(0) and resumed.ask(down).1 == Ok(1) and held.release().ask(down).1 == Ok(1)
		Err(_) => False
	}
}
