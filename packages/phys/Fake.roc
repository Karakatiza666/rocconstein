## For the tests of `Sim` only, not exposed: a backend whose world moves a body only by
## `Place`. A character is on the ground at y 0 and below. A `Kick` on a body breaks each joint
## of that body whose limit is below the x of the kick, at the first step of the batch. It gives one result for each batch and
## holds it until `take` asks for mail.
import Hash
import Phys
import Wire

Fake :: {
	caps : Phys.Caps,
	bodies : List(Fake.Body),
	joints : List(Fake.Joint),
	geometry : List(Fake.Geometry),
	queued : List((U64, List(U8))),
	hash_every : U32,
	velocities : Bool,
}.{

	Body : { slot : U32, gen : U32, pose : Phys.Pose, velocity : Phys.Velocity, walks : Bool }

	Joint : { joint : Phys.Joint, spec : Phys.JointSpec, motor : Phys.Motor }

	Geometry : { geometry : Phys.Geometry, bytes : List(U8) }

	## `All`: every result arrives. `Nothing`: none. `Fail(status)`: each is lost with it.
	## `Twice`: each arrives, then arrives again.
	Mail : [All, Nothing, Fail(U32), Twice]

	new : Phys.Caps -> Fake
	new = |what| { caps: what, bodies: [], joints: [], geometry: [], queued: [], hash_every: 0, velocities: False }

	## What a CPU world in a Worker promises.
	cpu : Phys.Caps
	cpu = {
		name: "fake",
		version: 1,
		determinism: Exact,
		dims3: True,
		shapes: [Sphere, Box, Capsule, Mesh],
		joints: [Ball, Hinge, Rope, Motor],
		geometry: [Triangles, Heights],
		character: True,
		bullet: True,
		history: 64,
		min_latency: 1,
		capacity: 16,
		restore: True,
		readback_bytes: 0,
	}

	caps : Fake -> Phys.Caps
	caps = |b| b.caps

	joints : Fake -> List(Fake.Joint)
	joints = |b| b.joints

	geometry : Fake -> List(Fake.Geometry)
	geometry = |b| b.geometry

	send : Fake, List((U64, List(U8))), U64, List(U8) -> (Fake, List((U64, List(U8))))
	send = |b, pen, step, batch| (b.run(step, batch), pen.append((step, batch)))

	run : Fake, U64, List(U8) -> Fake
	run = |b, step, batch| {
		var $bodies = b.bodies
		var $joints = b.joints
		var $geometry = b.geometry
		var $broken = []
		var $asks = []
		var $snapshot = 0
		var $correct = step
		var $hash_every = b.hash_every
		var $velocities = b.velocities
		var $at = Wire.first_record
		var $more = True
		while $more {
			match Wire.next(batch, $at) {
				Next(record, end) => {
					$at = end
					match record {
						Setup(s) => {
							$hash_every = s.hash_every
							$velocities = s.out.velocities
						}
						Spawn(s) => {
							body = { slot: s.slot, gen: s.gen, pose: s.spec.at, velocity: Phys.velocity_of(s.spec), walks: s.spec.kind == Character }
							below = $bodies.keep_if(|x| x.slot < s.slot)
							above = $bodies.keep_if(|x| x.slot > s.slot)
							$bodies = below.append(body).concat(above)
						}
						Remove(r) => {
							$bodies = $bodies.keep_if(|x| x.slot != r.slot)
							$joints = $joints.keep_if(|j| !touches(j, r.slot))
						}
						Drive(d) =>
							match d.drive {
								Place(pose) => {
									$bodies = $bodies.map(|x| if (x.slot == d.slot) { ..x, pose } else x)
								}
								Kick(k) => {
									breaks = |j| touches(j, d.slot) and (match j.spec.break_at {
										Impulse(limit) => k.ix > limit
										Never => False
									})
									$broken = $broken.concat($joints.keep_if(breaks))
									$joints = $joints.keep_if(|j| !breaks(j))
								}
								_ => {}
							}
						Join(j) => {
							$joints = $joints.keep_if(|x| x.joint.slot() != j.joint.slot()).append({ joint: j.joint, spec: j.spec, motor: Off })
						}
						Unjoin(joint) => {
							$joints = $joints.keep_if(|x| x.joint != joint)
						}
						Steer(s) => {
							$joints = $joints.map(|x| if (x.joint == s.joint) { ..x, motor: s.motor } else x)
						}
						Load(l) => {
							$geometry = $geometry.append({ geometry: l.geometry, bytes: batch.sublist({ start: l.at, len: l.len }) })
						}
						Unload(g) => {
							$geometry = $geometry.keep_if(|x| x.geometry != g)
						}
						Ask(a) => {
							$asks = $asks.append(a.id)
						}
						Snapshot(ticket) => {
							$snapshot = ticket
						}
						Correct(c) => {
							$correct = c.step + 1
						}
						Unknown(_) => {}
					}
				}
				End => {
					$more = False
				}
				Bad => {
					$more = False
				}
			}
		}
		epoch =
			match Wire.batch_head(batch) {
				Ok(h) => h.epoch
				Err(_) => 0
			}
		# A correction sends the steps after the corrected one again, in one answer.
		var $w = Wire.Writer.new(1024)
		var $n = $correct.min(step)
		while $n <= step {
			hash = if (Hash.due($n, $hash_every)) $n * 1000 + $bodies.len() else 0
			$w = $w.begin($n, epoch, hash)
			for x in $bodies {
				who = { slot: x.slot, grounded: x.walks and x.pose.y <= 0.0 }
				$w = if ($velocities) $w.moving(who, x.pose, x.velocity) else $w.pose(who, x.pose)
			}
			for j in $broken {
				$w = $w.event(Broke(j.joint))
			}
			$broken = []
			match $bodies {
				[first, second, ..] => {
					$w = $w.event(Hit({ a: Phys.Body.make(first.slot, first.gen), b: Phys.Body.make(second.slot, second.gen), impulse: $n.to_f32(), at: { x: first.pose.x, y: first.pose.y, z: first.pose.z }, normal: { x: 0.0, y: 1.0, z: 0.0 } }))
				}
				_ => {}
			}
			for id in $asks {
				$w =
					match $bodies {
						[first, ..] => $w.answer(id, Hit({ body: Phys.Body.make(first.slot, first.gen), x: $n.to_f32(), y: 0.0, z: 0.0, nx: 0.0, ny: 1.0, nz: 0.0 }))
						[] => $w.answer(id, Miss)
					}
			}
			if $snapshot != 0 {
				$w = $w.snapshot($snapshot, [1, 2, 3, 4, $n.to_u8_wrap()])
			}
			$w = $w.end()
			$n = $n + 1
		}
		{ caps: b.caps, bodies: $bodies, joints: $joints, geometry: $geometry, queued: b.queued.append((step, $w.bytes())), hash_every: $hash_every, velocities: $velocities }
	}

	take : Fake, Fake.Mail, a, (a, Wire.Arrival, Wire.Bytes -> a) -> (Fake, a)
	take = |b, mail, acc, f| {
		if mail == Nothing {
			return (b, acc)
		}
		var $acc = acc
		for (step, bytes) in b.queued {
			status = match mail {
				Fail(s) => s
				_ => 200
			}
			arrival = { stamp: step, status, at: 0, len: bytes.len().to_u32_wrap() }
			$acc = f($acc, arrival, Wire.Bytes.new(bytes))
			if mail == Twice {
				$acc = f($acc, arrival, Wire.Bytes.new(bytes))
			}
		}
		({ ..b, queued: [] }, $acc)
	}
}

touches : Fake.Joint, U32 -> Bool
touches = |j, slot|
	j.spec.a.slot() == slot or (match j.spec.b {
		To(body) => body.slot() == slot
		World => False
	})
