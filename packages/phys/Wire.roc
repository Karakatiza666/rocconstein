## The wire format: the one contract between the main-side `Sim` and every backend. It is
## little-endian 32-bit words. A batch of records goes in for each step; one result per step
## comes out. Every backend reads the same batch bytes and writes the same result bytes.
##
## Batch: magic "PHI2", step (2 words), epoch, then records. A record starts with the op in
## the low 16 bits and the length in words, this word included, in the high 16 bits. When the
## length does not fit, the high bits are 0 and the next word is the length. A reader skips
## an op that it does not know. A U64 is two words, low word first.
##
## | Op | Record | Words after the length |
## | --- | --- | --- |
## | 1 | Spawn | slot, gen, kind, shape tag, 3 sizes, material, layer, mask, flags, pose (7), then velocity (6) with flag 4, then walk (4) with flag 8 |
## | 2 | Remove | slot, gen |
## | 3 | Drive | slot, gen, drive kind, values |
## | 4 | Ask | id, past step (2; 0: now), query kind, 4 values, from (7), mask |
## | 5 | Correct | step (2), byte count, a snapshot |
## | 6 | Snapshot | ticket |
## | 7 | Joint | 1 join: slot, gen, spec (28). 2 unjoin: slot, gen. 3 steer: slot, gen, motor (5) |
## | 8 | Setup | the world's config, once, first in the batch of step 1 |
## | 9 | Load | slot, gen, collider kind, side, step, byte count, the bytes |
## | 10 | Unload | slot, gen |
##
## Ops 11 to 15 are unused. They are reserved for records that roll a whole world back inside
## the backend, for games that roll back with physics.
##
## A joint spec is: body a (slot, gen), body b (slot, gen), flags (1 collide, 2 `World`, 4
## breaks), break impulse, frame on a (7), frame on b (7), kind, 2 limits, motor (5). The
## motor is a tag (0 `Off`, 1 `Speed`, 2 `Hold`), the target, the maximum, and the spring (2). A
## rope uses the same words: tag 1 is `Soft`, and its spring is in the spring words.
##
## What a backend must do with joints and geometry:
##
## - A record with a stale slot and generation does nothing. A join or load on a used slot
##   replaces what is there.
## - The removal of a body removes its joints. There is no record for them.
## - A joint that breaks is removed, and the same result has its `Broke` event. When the
##   events of the step have no room for it, the joint breaks in a later step.
## - A body with unloaded geometry touches nothing. The slot is not used again for `history`
##   steps, so the backend can keep the geometry that long for a correction.
##
## Result: magic "PHO2", step (2), epoch, state hash (2), pose, event and answer counts, and
## the byte offsets of the poses, events, answers and snapshot (0: none) from the start of the
## result. Then the sections (`Layout`). Poses are in slot order. The `Broke` events come first,
## by joint slot, so that the cap of the events never drops one. The others follow by (slot a,
## slot b, kind). Answers are by ask id. One answer of a backend may hold several results one
## after the other (a correction). Each is then packed tight and has a higher step than the one
## before.
import math.Vec3
import Layout
import Phys

Wire :: [].{

	## "PHI2".
	batch_magic : U32
	batch_magic = 0x32494850

	## "PHO2".
	result_magic : U32
	result_magic = 0x324F4850

	op_spawn : U32
	op_spawn = 1
	op_remove : U32
	op_remove = 2
	op_drive : U32
	op_drive = 3
	op_ask : U32
	op_ask = 4
	op_correct : U32
	op_correct = 5
	op_snapshot : U32
	op_snapshot = 6
	op_joint : U32
	op_joint = 7
	op_setup : U32
	op_setup = 8
	op_load : U32
	op_load = 9
	op_unload : U32
	op_unload = 10

	## A list of bytes as a source of words. A frame's arrival list has the same `u32_at`.
	Bytes :: { bytes : List(U8) }.{
		new : List(U8) -> Wire.Bytes
		new = |bytes| { bytes: bytes }

		u32_at : Wire.Bytes, U64 -> U32
		u32_at = |b, at| Wire.word_at(b.bytes, at)
	}

	## One arrived answer of a backend: `stamp` is the step that was posted or read, `status`
	## 200 is done and every other value a loss, and the `len` bytes start at byte `at` of the
	## source that comes with it.
	Arrival : { stamp : U64, status : U32, at : U64, len : U32 }

	word_at : List(U8), U64 -> U32
	word_at = |b, i| {
		g = |k| (b.get(i + k) ?? 0).to_u32()
		g(0).bitwise_or(g(1).shl_wrap(8)).bitwise_or(g(2).shl_wrap(16)).bitwise_or(g(3).shl_wrap(24))
	}

	u64_at : List(U8), U64 -> U64
	u64_at = |b, i| Wire.word_at(b, i).to_u64().bitwise_or(Wire.word_at(b, i + 4).to_u64().shl_wrap(32))

	f32_at : List(U8), U64 -> F32
	f32_at = |b, i| F32.from_bits(Wire.word_at(b, i))

	## Append one word. In place when `bytes` is unique and has room.
	put : List(U8), U32 -> List(U8)
	put = |bytes, w|
		bytes
			.append(w.to_u8_wrap())
			.append(w.shr_zf_wrap(8).to_u8_wrap())
			.append(w.shr_zf_wrap(16).to_u8_wrap())
			.append(w.shr_zf_wrap(24).to_u8_wrap())

	## Write one word over 4 bytes that are there.
	patch : List(U8), U64, U32 -> List(U8)
	patch = |bytes, at, w| {
		b1 = bytes.set(at, w.to_u8_wrap()) ?? []
		b2 = b1.set(at + 1, w.shr_zf_wrap(8).to_u8_wrap()) ?? []
		b3 = b2.set(at + 2, w.shr_zf_wrap(16).to_u8_wrap()) ?? []
		b3.set(at + 3, w.shr_zf_wrap(24).to_u8_wrap()) ?? []
	}

	put_u64 : List(U8), U64 -> List(U8)
	put_u64 = |b, n| Wire.put(Wire.put(b, n.to_u32_wrap()), n.shr_zf_wrap(32).to_u32_wrap())

	put_f32 : List(U8), F32 -> List(U8)
	put_f32 = |b, x| Wire.put(b, x.to_bits())

	put_vec : List(U8), Vec3.Vec3 -> List(U8)
	put_vec = |b, v| Wire.put_f32(Wire.put_f32(Wire.put_f32(b, v.x), v.y), v.z)

	put_velocity : List(U8), Phys.Velocity -> List(U8)
	put_velocity = |b, v|
		Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(b, v.vx), v.vy), v.vz), v.wx), v.wy), v.wz)

	velocity_at : List(U8), U64 -> Phys.Velocity
	velocity_at = |b, i| {
		f = |k| Wire.f32_at(b, i + 4 * k)
		{ vx: f(0), vy: f(1), vz: f(2), wx: f(3), wy: f(4), wz: f(5) }
	}

	put_walk : List(U8), Phys.Walk -> List(U8)
	put_walk = |b, w| Wire.put(Wire.put_f32(Wire.put_f32(Wire.put_f32(b, w.step_up), w.snap), w.slope), w.grace)

	walk_at : List(U8), U64 -> Phys.Walk
	walk_at = |b, i| { step_up: Wire.f32_at(b, i), snap: Wire.f32_at(b, i + 4), slope: Wire.f32_at(b, i + 8), grace: Wire.word_at(b, i + 12) }

	put_pose : List(U8), Phys.Pose -> List(U8)
	put_pose = |b, p|
		Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(b, p.x), p.y), p.z), p.qx), p.qy), p.qz), p.qw)

	read_pose : List(U8), U64 -> Phys.Pose
	read_pose = |b, i| {
		f = |k| Wire.f32_at(b, i + 4 * k)
		{ x: f(0), y: f(1), z: f(2), qx: f(3), qy: f(4), qz: f(5), qw: f(6) }
	}

	## Bytes, padded to a whole word.
	put_bytes : List(U8), List(U8) -> List(U8)
	put_bytes = |b, data| {
		var $b = b.concat(data)
		var $pad = (4 - data.len() % 4) % 4
		while $pad > 0 {
			$b = $b.append(0)
			$pad = $pad - 1
		}
		$b
	}

	words_of : U64 -> U64
	words_of = |bytes| (bytes + 3) // 4

	# Batches.

	## The 4 header words of a batch.
	put_batch_head : List(U8), U64, U32 -> List(U8)
	put_batch_head = |b, step, epoch| Wire.put(Wire.put_u64(Wire.put(b, Wire.batch_magic), step), epoch)

	## The header of a record with `args` words after it. It picks the long form by itself.
	put_record : List(U8), U32, U64 -> List(U8)
	put_record = |b, op, args|
		if args + 1 <= 0xFFFF {
			Wire.put(b, op.bitwise_or((args + 1).to_u32_wrap().shl_wrap(16)))
		} else {
			Wire.put(Wire.put(b, op), (args + 2).to_u32_wrap())
		}

	put_setup : List(U8), Phys.Config -> List(U8)
	put_setup = |b, c| {
		poses = match c.out.poses {
			All => 0
			Reporting => 1
			NoPoses => 2
		}
		(events, append_cap) = match c.events {
			PerSlot => (0, 0)
			Append(a) => (if (a.sorted) 1 else 2, a.cap)
		}
		b1 = Wire.put_record(b, Wire.op_setup, 17)
		b2 = Wire.put_u64(Wire.put(Wire.put(b1, c.capacity), if (c.dims == D2) 2 else 3), c.step_ns)
		b3 = Wire.put_f32(Wire.put_f32(Wire.put_f32(b2, c.gravity.x), c.gravity.y), c.gravity.z)
		b4 = Wire.put(Wire.put(Wire.put(Wire.put(b3, c.history), c.hash_every), poses), if (c.out.velocities) 1 else 0)
		b5 = Wire.put(Wire.put(Wire.put(Wire.put(b4, events), append_cap), c.events_cap), c.asks_cap)
		Wire.put(Wire.put(b5, c.joints_cap), c.geometry_cap)
	}

	put_spawn : List(U8), U32, U32, Phys.Spec -> List(U8)
	put_spawn = |b, slot, gen, s| {
		kind = match s.kind {
			Static => 0
			Kinematic => 1
			Dynamic => 2
			Character => 3
		}
		(moves, velocity) = match s.?velocity {
			Ok(v) => (True, v)
			Err(_) => (False, Phys.still)
		}
		(walks, walk) = match s.?walk {
			Ok(w) => (True, w)
			Err(_) => (False, Phys.walk)
		}
		args = 18 + (if (moves) 6 else 0) + (if (walks) 4 else 0)
		b1 = Wire.put(Wire.put(Wire.put(Wire.put_record(b, Wire.op_spawn, args), slot), gen), kind)
		b2 = Wire.put_shape(b1, s.shape)
		flags = U32.bitwise_or(if (s.report) 1 else 0, if (s.bullet) 2 else 0).bitwise_or(if (moves) 4 else 0).bitwise_or(if (walks) 8 else 0)
		b3 = Wire.put_pose(Wire.put(Wire.put(Wire.put(Wire.put(b2, s.material), s.layer), s.mask), flags), s.at)
		b4 = if (moves) Wire.put_velocity(b3, velocity) else b3
		if (walks) Wire.put_walk(b4, walk) else b4
	}

	## The shape tag (1 to 6) and 3 size words.
	put_shape : List(U8), Phys.Shape -> List(U8)
	put_shape = |b, shape| {
		(tag, x, y, z) = match shape {
			Sphere(s) => (1, s.r.to_bits(), 0, 0)
			Box(s) => (2, s.hx.to_bits(), s.hy.to_bits(), s.hz.to_bits())
			Capsule(s) => (3, s.r.to_bits(), s.half.to_bits(), 0)
			Hull(id) => (4, id, 0, 0)
			Mesh(id) => (5, id, 0, 0)
			Loaded(g) => (6, g.slot(), g.gen(), 0)
		}
		Wire.put(Wire.put(Wire.put(Wire.put(b, tag), x), y), z)
	}

	## The shape of the 4 words at byte `at`.
	shape_at : List(U8), U64 -> Try(Phys.Shape, [BadShape])
	shape_at = |b, at| {
		f = |k| Wire.f32_at(b, at + 4 * k)
		tag = Wire.word_at(b, at)
		if tag == 1 {
			Ok(Sphere({ r: f(1) }))
		} else if tag == 2 {
			Ok(Box({ hx: f(1), hy: f(2), hz: f(3) }))
		} else if tag == 3 {
			Ok(Capsule({ r: f(1), half: f(2) }))
		} else if tag == 4 {
			Ok(Hull(Wire.word_at(b, at + 4)))
		} else if tag == 5 {
			Ok(Mesh(Wire.word_at(b, at + 4)))
		} else if tag == 6 {
			Ok(Loaded(Phys.Geometry.make(Wire.word_at(b, at + 4), Wire.word_at(b, at + 8))))
		} else {
			Err(BadShape)
		}
	}

	put_remove : List(U8), U32, U32 -> List(U8)
	put_remove = |b, slot, gen| Wire.put(Wire.put(Wire.put_record(b, Wire.op_remove, 2), slot), gen)

	put_drive : List(U8), U32, U32, Phys.Drive -> List(U8)
	put_drive = |b, slot, gen, drive| {
		start = |args, kind| Wire.put(Wire.put(Wire.put(Wire.put_record(b, Wire.op_drive, args), slot), gen), kind)
		three = |kind, x, y, z| Wire.put_f32(Wire.put_f32(Wire.put_f32(start(6, kind), x), y), z)
		match drive {
			Push(f) => three(1, f.fx, f.fy, f.fz)
			Kick(i) => three(2, i.ix, i.iy, i.iz)
			Aim(v) => Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(start(7, 3), v.vx), v.vy), v.vz), v.max_force)
			Move(m) => Wire.put(Wire.put_f32(Wire.put_f32(Wire.put_f32(start(7, 4), m.dx), m.dy), m.dz), if (m.jump) 1 else 0)
			Place(p) => Wire.put_pose(start(10, 5), p)
		}
	}

	put_ask : List(U8), U32, Phys.Ask -> List(U8)
	put_ask = |b, id, a| {
		past = match a.at {
			Now => 0
			Past(n) => n
		}
		(kind, x, y, z, w) = match a.what {
			Ray(r) => (1, r.dx, r.dy, r.dz, r.len)
			Overlap(o) => (2, o.r, 0.0, 0.0, 0.0)
		}
		b1 = Wire.put(Wire.put_u64(Wire.put(Wire.put_record(b, Wire.op_ask, 16), id), past), kind)
		b2 = Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(b1, x), y), z), w)
		Wire.put(Wire.put_pose(b2, a.from), a.mask)
	}

	put_correct : List(U8), U64, List(U8) -> List(U8)
	put_correct = |b, step, snapshot| {
		b1 = Wire.put_record(b, Wire.op_correct, 3 + Wire.words_of(snapshot.len()))
		Wire.put_bytes(Wire.put(Wire.put_u64(b1, step), snapshot.len().to_u32_wrap()), snapshot)
	}

	put_snapshot : List(U8), U32 -> List(U8)
	put_snapshot = |b, ticket| Wire.put(Wire.put_record(b, Wire.op_snapshot, 1), ticket)

	put_joint : List(U8), Phys.Joint, U32, U64 -> List(U8)
	put_joint = |b, joint, what, args| Wire.put(Wire.put(Wire.put(Wire.put_record(b, Wire.op_joint, 3 + args), what), joint.slot()), joint.gen())

	put_join : List(U8), Phys.Joint, Phys.JointSpec -> List(U8)
	put_join = |b, joint, spec| Wire.put_joint_spec(Wire.put_joint(b, joint, 1, Wire.joint_words), spec)

	put_unjoin : List(U8), Phys.Joint -> List(U8)
	put_unjoin = |b, joint| Wire.put_joint(b, joint, 2, 0)

	put_steer : List(U8), Phys.Joint, Phys.Motor -> List(U8)
	put_steer = |b, joint, motor| Wire.put_motor(Wire.put_joint(b, joint, 3, 5), motor)

	## The words of a joint spec.
	joint_words : U64
	joint_words = 28

	put_joint_spec : List(U8), Phys.JointSpec -> List(U8)
	put_joint_spec = |b, s| {
		(fixed, b_slot, b_gen) = match s.b {
			World => (2, 0, 0)
			To(body) => (0, body.slot(), body.gen())
		}
		(breaks, limit) = match s.break_at {
			Never => (0, 0.0)
			Impulse(n) => (4, n)
		}
		flags = U32.bitwise_or(if (s.collide) 1 else 0, fixed).bitwise_or(breaks)
		b1 = Wire.put(Wire.put(Wire.put(Wire.put(b, s.a.slot()), s.a.gen()), b_slot), b_gen)
		b2 = Wire.put_pose(Wire.put_pose(Wire.put_f32(Wire.put(b1, flags), limit), s.on_a), s.on_b)
		start = |kind, x, y| Wire.put_f32(Wire.put_f32(Wire.put(b2, kind), x), y)
		match s.kind {
			Ball(k) => Wire.put_motor(start(1, k.swing, k.twist), Off)
			Hinge(k) => Wire.put_motor(start(2, k.lo, k.hi), k.motor)
			Slide(k) => Wire.put_motor(start(3, k.lo, k.hi), k.motor)
			Fixed => Wire.put_motor(start(4, 0.0, 0.0), Off)
			Rope(k) =>
				match k.spring {
					Hard => Wire.put_motor(start(5, k.min, k.max), Off)
					Soft(spring) => Wire.put_motor_words(start(5, k.min, k.max), 1, 0.0, 0.0, spring)
				}
		}
	}

	put_motor : List(U8), Phys.Motor -> List(U8)
	put_motor = |b, motor| {
		none = { hertz: 0.0, damping: 0.0 }
		match motor {
			Off => Wire.put_motor_words(b, 0, 0.0, 0.0, none)
			Speed(m) => Wire.put_motor_words(b, 1, m.target, m.max, none)
			Hold(m) => Wire.put_motor_words(b, 2, m.target, m.max, m.spring)
		}
	}

	put_motor_words : List(U8), U32, F32, F32, Phys.Spring -> List(U8)
	put_motor_words = |b, tag, target, max, spring|
		Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put(b, tag), target), max), spring.hertz), spring.damping)

	## The motor of the 5 words at byte `at`.
	motor_at : List(U8), U64 -> Try(Phys.Motor, [BadJoint])
	motor_at = |b, at| {
		target = Wire.f32_at(b, at + 4)
		max = Wire.f32_at(b, at + 8)
		match Wire.word_at(b, at) {
			0 => Ok(Off)
			1 => Ok(Speed({ target, max }))
			2 => Ok(Hold({ target, max, spring: Wire.spring_at(b, at + 12) }))
			_ => Err(BadJoint)
		}
	}

	spring_at : List(U8), U64 -> Phys.Spring
	spring_at = |b, at| { hertz: Wire.f32_at(b, at), damping: Wire.f32_at(b, at + 4) }

	## The joint spec of the `joint_words` words at byte `at`.
	joint_spec_at : List(U8), U64 -> Try(Phys.JointSpec, [BadJoint])
	joint_spec_at = |b, at| {
		w = |k| Wire.word_at(b, at + 4 * k)
		(x, y) = (Wire.f32_at(b, at + 84), Wire.f32_at(b, at + 88))
		motor = Wire.motor_at(b, at + 92)?
		kind = match w(20) {
			1 => Ball({ swing: x, twist: y })
			2 => Hinge({ lo: x, hi: y, motor })
			3 => Slide({ lo: x, hi: y, motor })
			4 => Fixed
			5 => Rope({ min: x, max: y, spring: if (w(23) == 0) Hard else Soft(Wire.spring_at(b, at + 104)) })
			_ => {
				return Err(BadJoint)
			}
		}
		flags = w(4)
		Ok({
			a: Phys.Body.make(w(0), w(1)),
			b: if (flags.bitwise_and(2) != 0) World else To(Phys.Body.make(w(2), w(3))),
			on_a: Wire.read_pose(b, at + 24),
			on_b: Wire.read_pose(b, at + 52),
			kind,
			collide: flags.bitwise_and(1) != 0,
			break_at: if (flags.bitwise_and(4) != 0) Impulse(Wire.f32_at(b, at + 20)) else Never,
		})
	}

	## The bytes of a `Triangles` collider: the point count, the index count, the points (3 F32
	## each), and three indices into them for each triangle. A backend leaves out a triangle
	## with an index out of range.
	put_triangles : List(U8), List(Vec3.Vec3), List(U32) -> List(U8)
	put_triangles = |b, points, indices| {
		b1 = Wire.put(Wire.put(b, points.len().to_u32_wrap()), indices.len().to_u32_wrap())
		indices.fold(points.fold(b1, Wire.put_vec), Wire.put)
	}

	## True when the `len` bytes at `at` are a collider of this kind with the size that it says.
	collider_fits : List(U8), U64, U64, Wire.Collider -> Bool
	collider_fits = |b, at, len, what|
		match what {
			Triangles => {
				points = Wire.word_at(b, at).to_u64()
				indices = Wire.word_at(b, at + 4).to_u64()
				len >= 8 and indices % 3 == 0 and len == 8 + 12 * points + 4 * indices
			}
			Heights(h) => {
				side = h.side.to_u64()
				side >= 2 and h.step > 0.0 and len % 4 == 0 and len // 4 // side == side and len // 4 % side == 0
			}
		}

	put_load : List(U8), Phys.Geometry, Phys.Collider -> List(U8)
	put_load = |b, g, collider| {
		(kind, side, step, data) = match collider {
			Triangles(bytes) => (1, 0, 0.0, bytes)
			Heights(h) => (2, h.side, h.step, h.data)
		}
		b1 = Wire.put(Wire.put(Wire.put_record(b, Wire.op_load, 6 + Wire.words_of(data.len())), g.slot()), g.gen())
		b2 = Wire.put(Wire.put_f32(Wire.put(Wire.put(b1, kind), side), step), data.len().to_u32_wrap())
		Wire.put_bytes(b2, data)
	}

	put_unload : List(U8), Phys.Geometry -> List(U8)
	put_unload = |b, g| Wire.put(Wire.put(Wire.put_record(b, Wire.op_unload, 2), g.slot()), g.gen())

	batch_head : List(U8) -> Try({ step : U64, epoch : U32 }, [BadBatch])
	batch_head = |b|
		if b.len() < 16 or Wire.word_at(b, 0) != Wire.batch_magic {
			Err(BadBatch)
		} else {
			Ok({ step: Wire.u64_at(b, 4), epoch: Wire.word_at(b, 12) })
		}

	## The first record starts here.
	first_record : U64
	first_record = 16

	## A record as a backend reads it. `Correct` and `Load`: the snapshot or the collider is the
	## `len` bytes at `at` of the batch.
	Record : [
		Setup(Wire.Setup),
		Spawn({ slot : U32, gen : U32, spec : Phys.Spec }),
		Remove({ slot : U32, gen : U32 }),
		Drive({ slot : U32, gen : U32, drive : Phys.Drive }),
		Ask({ id : U32, ask : Phys.Ask }),
		Correct({ step : U64, at : U64, len : U64 }),
		Snapshot(U32),
		Join({ joint : Phys.Joint, spec : Phys.JointSpec }),
		Unjoin(Phys.Joint),
		Steer({ joint : Phys.Joint, motor : Phys.Motor }),
		Load({ geometry : Phys.Geometry, what : Wire.Collider, at : U64, len : U64 }),
		Unload(Phys.Geometry),
		Unknown(U32),
	]

	## A `Phys.Collider` without its bytes.
	Collider : [Triangles, Heights({ side : U32, step : F32 })]

	## The part of the config that a backend needs.
	Setup : {
		capacity : U32,
		dims : [D2, D3],
		step_ns : U64,
		gravity : { x : F32, y : F32, z : F32 },
		history : U32,
		hash_every : U32,
		out : Phys.Out,
		events : Phys.Events,
		events_cap : U32,
		asks_cap : U32,
		joints_cap : U32,
		geometry_cap : U32,
	}

	## The record at byte `at` and the byte after it. `End`: no more records. `Bad`: the
	## batch is broken here.
	next : List(U8), U64 -> [End, Bad, Next(Wire.Record, U64)]
	next = |b, at|
		if at >= b.len() {
			End
		} else {
			first = Wire.word_at(b, at)
			op = first.bitwise_and(0xFFFF)
			short = first.shr_zf_wrap(16)
			(words, args_at) = if (short == 0) (Wire.word_at(b, at + 4).to_u64(), at + 8) else (short.to_u64(), at + 4)
			end = at + words * 4
			if words == 0 or end < args_at or end > b.len() {
				Bad
			} else {
				match Wire.record(b, op, args_at, (end - args_at) // 4) {
					Ok(r) => Next(r, end)
					Err(_) => Bad
				}
			}
		}

	record : List(U8), U32, U64, U64 -> Try(Wire.Record, [BadRecord, BadShape, BadJoint])
	record = |b, op, at, args| {
		w = |k| Wire.word_at(b, at + 4 * k)
		f = |k| Wire.f32_at(b, at + 4 * k)
		need = |n, r| if (args < n) Err(BadRecord) else Ok(r)
		if op == Wire.op_spawn {
			kind = match w(2) {
				0 => Static
				1 => Kinematic
				2 => Dynamic
				_ => Character
			}
			shape = Wire.shape_at(b, at + 12)?
			flags = w(10)
			moves = flags.bitwise_and(4) != 0
			walks = flags.bitwise_and(8) != 0
			walk_word = if (moves) 24 else 18
			plain : Phys.Spec
			plain = { kind, shape, material: w(7), layer: w(8), mask: w(9), report: flags.bitwise_and(1) != 0, bullet: flags.bitwise_and(2) != 0, at: Wire.read_pose(b, at + 44) }
			moving = if (moves) { ..plain, velocity: Wire.velocity_at(b, at + 72) } else plain
			spec = if (walks) { ..moving, walk: Wire.walk_at(b, at + 4 * walk_word) } else moving
			need(if (walks) walk_word + 4 else walk_word, Spawn({ slot: w(0), gen: w(1), spec }))
		} else if op == Wire.op_remove {
			need(2, Remove({ slot: w(0), gen: w(1) }))
		} else if op == Wire.op_drive {
			kind = w(2)
			drive =
				if kind == 1 {
					Push({ fx: f(3), fy: f(4), fz: f(5) })
				} else if kind == 2 {
					Kick({ ix: f(3), iy: f(4), iz: f(5) })
				} else if kind == 3 {
					Aim({ vx: f(3), vy: f(4), vz: f(5), max_force: f(6) })
				} else if kind == 4 {
					Move({ dx: f(3), dy: f(4), dz: f(5), jump: w(6) != 0 })
				} else {
					Place(Wire.read_pose(b, at + 12))
				}
			least =
				if (kind == 1 or kind == 2) 6
				else if (kind == 3 or kind == 4) 7
				else 10
			if (kind < 1 or kind > 5) Err(BadRecord) else need(least, Drive({ slot: w(0), gen: w(1), drive }))
		} else if op == Wire.op_ask {
			past = Wire.u64_at(b, at + 4)
			what = if (w(3) == 1) Ray({ dx: f(4), dy: f(5), dz: f(6), len: f(7) }) else Overlap({ r: f(4) })
			ask = { what, from: Wire.read_pose(b, at + 32), mask: w(15), at: if (past == 0) Now else Past(past) }
			need(16, Ask({ id: w(0), ask }))
		} else if op == Wire.op_correct {
			len = w(2).to_u64()
			if (args < 3 or len > (args - 3) * 4) Err(BadRecord) else Ok(Correct({ step: Wire.u64_at(b, at), at: at + 12, len }))
		} else if op == Wire.op_snapshot {
			need(1, Snapshot(w(0)))
		} else if op == Wire.op_setup {
			poses = match w(9) {
				0 => All
				1 => Reporting
				_ => NoPoses
			}
			events = if (w(11) == 0) PerSlot else Append({ sorted: w(11) == 1, cap: w(12) })
			setup = {
				capacity: w(0),
				dims: if (w(1) == 2) D2 else D3,
				step_ns: Wire.u64_at(b, at + 8),
				gravity: { x: f(4), y: f(5), z: f(6) },
				history: w(7),
				hash_every: w(8),
				out: { poses, velocities: w(10) != 0 },
				events,
				events_cap: w(13),
				asks_cap: w(14),
				joints_cap: w(15),
				geometry_cap: w(16),
			}
			need(17, Setup(setup))
		} else if op == Wire.op_joint {
			joint = Phys.Joint.make(w(1), w(2))
			match w(0) {
				1 => if (args < 3 + Wire.joint_words) Err(BadRecord) else Ok(Join({ joint, spec: Wire.joint_spec_at(b, at + 12)? }))
				2 => need(3, Unjoin(joint))
				3 => if (args < 8) Err(BadRecord) else Ok(Steer({ joint, motor: Wire.motor_at(b, at + 12)? }))
				_ => Err(BadRecord)
			}
		} else if op == Wire.op_load {
			len = w(5).to_u64()
			what = if (w(2) == 1) Triangles else Heights({ side: w(3), step: f(4) })
			whole = args >= 6 and len <= (args - 6) * 4 and (w(2) == 1 or w(2) == 2) and Wire.collider_fits(b, at + 24, len, what)
			if (whole) Ok(Load({ geometry: Phys.Geometry.make(w(0), w(1)), what, at: at + 24, len })) else Err(BadRecord)
		} else if op == Wire.op_unload {
			need(2, Unload(Phys.Geometry.make(w(0), w(1))))
		} else {
			Ok(Unknown(op))
		}
	}

	# Results.

	## The header of a result. The `*_at` are byte offsets from the start of the result.
	Head : { step : U64, epoch : U32, hash : U64, poses : U32, events : U32, answers : U32, pose_at : U32, event_at : U32, answer_at : U32, snapshot_at : U32 }

	## The header of the result at byte `at` of `src`, which has `len` bytes from there. It
	## refuses a section that does not lie inside them.
	head : src, U64, U64, Bool -> Try(Wire.Head, [BadResult]) where [src.u32_at : src, U64 -> U32]
	head = |src, at, len, velocities| {
		w = |k| src.u32_at(at + 4 * k)
		if len < Layout.head_words * 4 or w(0) != Wire.result_magic {
			Err(BadResult)
		} else {
			h = {
				step: w(1).to_u64().bitwise_or(w(2).to_u64().shl_wrap(32)),
				epoch: w(3),
				hash: w(4).to_u64().bitwise_or(w(5).to_u64().shl_wrap(32)),
				poses: w(6),
				events: w(7),
				answers: w(8),
				pose_at: w(9),
				event_at: w(10),
				answer_at: w(11),
				snapshot_at: w(12),
			}
			inside = |start, count, words| count == 0 or start.to_u64() + count.to_u64() * words * 4 <= len
			snapshot_fits =
				h.snapshot_at == 0 or (h.snapshot_at.to_u64() + 8 <= len and h.snapshot_at.to_u64() + 8 + src.u32_at(at + h.snapshot_at.to_u64() + 4).to_u64() <= len)
			if inside(h.pose_at, h.poses, Layout.pose_words(velocities)) and inside(h.event_at, h.events, Layout.event_words) and inside(h.answer_at, h.answers, Layout.answer_words) and snapshot_fits {
				Ok(h)
			} else {
				Err(BadResult)
			}
		}
	}

	## The byte after the last section of a tight result: where a next one starts.
	result_end : src, U64, Wire.Head, Bool -> U64 where [src.u32_at : src, U64 -> U32]
	result_end = |src, at, h, velocities| {
		end = |start, count, words| if (count == 0) 0 else start.to_u64() + count.to_u64() * words * 4
		snapshot =
			if h.snapshot_at == 0 {
				0
			} else {
				h.snapshot_at.to_u64() + 8 + Wire.words_of(src.u32_at(at + h.snapshot_at.to_u64() + 4).to_u64()) * 4
			}
		(Layout.head_words * 4)
			.max(end(h.pose_at, h.poses, Layout.pose_words(velocities)))
			.max(end(h.event_at, h.events, Layout.event_words))
			.max(end(h.answer_at, h.answers, Layout.answer_words))
			.max(snapshot)
	}

	## The writer of results for a backend that runs on the CPU. It keeps one list at its
	## capacity. For each result: `begin`, then the poses (slot order), events and answers
	## (ask id order), the snapshot, and `end`. `pad_to` gives the fixed offsets of a GPU.
	Writer :: {
		bytes : List(U8),
		start : U64,
		poses : U32,
		events : U32,
		answers : U32,
		pose_at : U32,
		event_at : U32,
		answer_at : U32,
		snapshot_at : U32,
	}.{

		new : U64 -> Wire.Writer
		new = |capacity| { bytes: List.with_capacity(capacity), start: 0, poses: 0, events: 0, answers: 0, pose_at: 0, event_at: 0, answer_at: 0, snapshot_at: 0 }

		bytes : Wire.Writer -> List(U8)
		bytes = |w| w.bytes

		clear : Wire.Writer -> Wire.Writer
		clear = |w| {
			{ bytes: b0, start: _, poses: _, events: _, answers: _, pose_at: _, event_at: _, answer_at: _, snapshot_at: _ } = w
			{ bytes: b0.clear(), start: 0, poses: 0, events: 0, answers: 0, pose_at: 0, event_at: 0, answer_at: 0, snapshot_at: 0 }
		}

		begin : Wire.Writer, U64, U32, U64 -> Wire.Writer
		begin = |w, step, epoch, hash| {
			{ bytes: b0, start: _, poses: _, events: _, answers: _, pose_at: _, event_at: _, answer_at: _, snapshot_at: _ } = w
			start = b0.len()
			var $b = Wire.put(Wire.put_u64(Wire.put(Wire.put_u64(Wire.put(b0, Wire.result_magic), step), epoch), hash), 0)
			var $i = 0.U64
			while $i < 6 {
				$b = Wire.put($b, 0)
				$i = $i + 1
			}
			{ bytes: $b, start, poses: 0, events: 0, answers: 0, pose_at: 0, event_at: 0, answer_at: 0, snapshot_at: 0 }
		}

		## Fill with 0 up to byte `offset` of this result.
		pad_to : Wire.Writer, U64 -> Wire.Writer
		pad_to = |w, offset| {
			{ bytes: b0, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at } = w
			var $b = b0
			while $b.len() < start + offset {
				$b = $b.append(0)
			}
			{ bytes: $b, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at }
		}

		## A body with no velocity in the result. `grounded`: a character that stands.
		pose : Wire.Writer, { slot : U32, grounded : Bool }, Phys.Pose -> Wire.Writer
		pose = |w, { slot, grounded }, p| {
			{ bytes: b0, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at } = w
			at = if (poses == 0) (b0.len() - start).to_u32_wrap() else pose_at
			b1 = Wire.put_pose(Wire.put(b0, if (grounded) slot.bitwise_or(Layout.grounded_bit) else slot), p)
			{ bytes: b1, start, poses: poses + 1, events, answers, pose_at: at, event_at, answer_at, snapshot_at }
		}

		## A body with its velocity, for a world with `out.velocities`.
		moving : Wire.Writer, { slot : U32, grounded : Bool }, Phys.Pose, Phys.Velocity -> Wire.Writer
		moving = |w, who, p, v| {
			{ bytes: b0, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at } = w.pose(who, p)
			b1 = Wire.put_velocity(b0, v)
			{ bytes: b1, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at }
		}

		event : Wire.Writer, Phys.Event -> Wire.Writer
		event = |w, e| {
			{ bytes: b0, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at } = w
			none = Phys.Body.make(0, 0)
			(kind, x, y, impulse, point, normal) = match e {
				Begin(p) => (1, p.a, p.b, 0.0, Vec3.zero, Vec3.zero)
				End(p) => (2, p.a, p.b, 0.0, Vec3.zero, Vec3.zero)
				Hit(p) => (3, p.a, p.b, p.impulse, p.at, p.normal)
				Broke(j) => (4, Phys.Body.make(j.slot(), j.gen()), none, 0.0, Vec3.zero, Vec3.zero)
			}
			at = if (events == 0) (b0.len() - start).to_u32_wrap() else event_at
			b1 = Wire.put(Wire.put(Wire.put(Wire.put(Wire.put(b0, kind), x.slot()), x.gen()), y.slot()), y.gen())
			{ bytes: Wire.put_vec(Wire.put_vec(Wire.put_f32(b1, impulse), point), normal), start, poses, events: events + 1, answers, pose_at, event_at: at, answer_at, snapshot_at }
		}

		answer : Wire.Writer, U32, Phys.Answer -> Wire.Writer
		answer = |w, id, ans| {
			{ bytes: b0, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at } = w
			at = if (answers == 0) (b0.len() - start).to_u32_wrap() else answer_at
			b1 = Wire.put(b0, id)
			b2 = match ans {
				Miss => {
					var $b = b1
					var $i = 0.U64
					while $i < 9 {
						$b = Wire.put($b, 0)
						$i = $i + 1
					}
					$b
				}
				Hit(h) => {
					c = Wire.put(Wire.put(Wire.put(b1, 1), h.body.slot()), h.body.gen())
					Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(Wire.put_f32(c, h.x), h.y), h.z), h.nx), h.ny), h.nz)
				}
			}
			{ bytes: b2, start, poses, events, answers: answers + 1, pose_at, event_at, answer_at: at, snapshot_at }
		}

		snapshot : Wire.Writer, U32, List(U8) -> Wire.Writer
		snapshot = |w, ticket, data| {
			{ bytes: b0, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at: _ } = w
			at = (b0.len() - start).to_u32_wrap()
			b1 = Wire.put_bytes(Wire.put(Wire.put(b0, ticket), data.len().to_u32_wrap()), data)
			{ bytes: b1, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at: at }
		}

		## Write the counts and offsets into the header.
		end : Wire.Writer -> Wire.Writer
		end = |w| {
			{ bytes: b0, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at } = w
			p = |b, k, v| Wire.patch(b, start + 4 * k, v)
			b1 = p(p(p(b0, 6, poses), 7, events), 8, answers)
			b2 = p(p(p(p(b1, 9, pose_at), 10, event_at), 11, answer_at), 12, snapshot_at)
			{ bytes: b2, start, poses, events, answers, pose_at, event_at, answer_at, snapshot_at }
		}
	}
}

# Tests.

# The records of a batch after its header.
read : List(U8) -> List(Wire.Record)
read = |b| {
	var $at = Wire.first_record
	var $out = []
	var $more = True
	while $more {
		match Wire.next(b, $at) {
			Next(r, end) => {
				$out = $out.append(r)
				$at = end
			}
			End => {
				$more = False
			}
			Bad => {
				$out = $out.append(Unknown(0))
				$more = False
			}
		}
	}
	$out
}

pose1 : Phys.Pose
pose1 = { x: 1.0, y: 2.0, z: 3.0, qx: 0.5, qy: -0.5, qz: 0.25, qw: 0.75 }

start_batch : List(U8)
start_batch = Wire.put_batch_head([], 0x100000002, 7)

expect Wire.batch_head(start_batch) == Ok({ step: 0x100000002, epoch: 7 })
expect Wire.batch_head([1, 2, 3]).is_err()
expect Wire.batch_head(Wire.patch(start_batch, 0, Wire.result_magic)).is_err()

expect {
	c = { ..Phys.config(9), dims: D2, history: 3, hash_every: 5, out: { poses: Reporting, velocities: True }, events: Append({ sorted: True, cap: 77 }), events_cap: 11, asks_cap: 4, joints_cap: 5, geometry_cap: 6 }
	b = Wire.put_setup(start_batch, c)
	read(b) == [Setup({ capacity: 9, dims: D2, step_ns: c.step_ns, gravity: c.gravity, history: 3, hash_every: 5, out: c.out, events: c.events, events_cap: 11, asks_cap: 4, joints_cap: 5, geometry_cap: 6 })]
}

expect {
	c = { ..Phys.config(9), out: { poses: NoPoses, velocities: False }, events: Append({ sorted: False, cap: 2 }) }
	match read(Wire.put_setup(start_batch, c)) {
		[Setup(s)] => s.out == c.out and s.events == c.events and s.dims == D3
		_ => False
	}
}

specs : List(Phys.Spec)
specs = [
	{ kind: Static, shape: Sphere({ r: 2.0 }), material: 1, layer: 2, mask: 3, report: False, bullet: False, at: pose1 },
	{ kind: Kinematic, shape: Box({ hx: 1.0, hy: 2.0, hz: 3.0 }), material: 4, layer: 5, mask: 6, report: True, bullet: False, at: pose1 },
	{ kind: Dynamic, shape: Capsule({ r: 0.5, half: 1.5 }), material: 0, layer: 1, mask: 1, report: False, bullet: True, at: pose1 },
	{ kind: Character, shape: Hull(8), material: 0, layer: 1, mask: 1, report: True, bullet: True, at: Phys.identity },
	{ kind: Static, shape: Mesh(9), material: 0, layer: 1, mask: 1, report: False, bullet: False, at: Phys.identity },
	{ ..Phys.solid(Loaded(Phys.Geometry.make(3, 7)), pose1), kind: Static },
	{ ..Phys.solid(Sphere({ r: 2.0 }), pose1), velocity: speed },
	{ ..Phys.solid(Capsule({ r: 0.5, half: 1.5 }), pose1), kind: Character, report: True, walk: { step_up: 0.5, snap: 0.25, slope: 1.0, grace: 9 } },
	{ ..Phys.solid(Capsule({ r: 0.5, half: 1.5 }), pose1), kind: Character, velocity: speed, walk: { step_up: 0.5, snap: 0.25, slope: 1.0, grace: 9 } },
]

speed : Phys.Velocity
speed = { vx: 1.0, vy: 2.0, vz: 3.0, wx: 4.0, wy: 5.0, wz: 6.0 }

expect {
	b = specs.fold(start_batch, |acc, s| Wire.put_spawn(acc, 3, 4, s))
	read(b) == specs.map(|spec| Spawn({ slot: 3, gen: 4, spec }))
}

drives : List(Phys.Drive)
drives = [
	Push({ fx: 1.0, fy: 2.0, fz: 3.0 }),
	Kick({ ix: 4.0, iy: 5.0, iz: 6.0 }),
	Aim({ vx: 1.0, vy: 2.0, vz: 3.0, max_force: 4.0 }),
	Move({ dx: 1.0, dy: 2.0, dz: 3.0, jump: True }),
	Place(pose1),
]

expect {
	b = drives.fold(start_batch, |acc, d| Wire.put_drive(acc, 5, 6, d))
	read(b) == drives.map(|drive| Drive({ slot: 5, gen: 6, drive }))
}

asks : List(Phys.Ask)
asks = [
	{ what: Ray({ dx: 0.0, dy: 0.0, dz: 1.0, len: 50.0 }), from: pose1, mask: 0xFF, at: Now },
	{ what: Overlap({ r: 2.0 }), from: pose1, mask: 3, at: Past(0x100000009) },
]

expect {
	b = asks.fold(start_batch, |acc, a| Wire.put_ask(acc, 12, a))
	read(b) == asks.map(|ask| Ask({ id: 12, ask }))
}

expect {
	b = Wire.put_snapshot(Wire.put_remove(Wire.put_correct(start_batch, 8, [1, 2, 3, 4, 5]), 2, 3), 6)
	read(b) == [Correct({ step: 8, at: 32, len: 5 }), Remove({ slot: 2, gen: 3 }), Snapshot(6)] and b.sublist({ start: 32, len: 5 }) == [1, 2, 3, 4, 5]
}

# A record above 65535 words takes the long form.
expect {
	data = List.repeat(7, 300000)
	b = Wire.put_remove(Wire.put_correct(start_batch, 8, data), 1, 1)
	Wire.word_at(b, 16) == Wire.op_correct and Wire.word_at(b, 20) == 75005 and read(b) == [Correct({ step: 8, at: 36, len: 300000 }), Remove({ slot: 1, gen: 1 })]
}

# The short form holds up to 65535 words.
expect Wire.put_record([], 9, 65534) == Wire.put([], 0xFFFF0009)
expect Wire.put_record([], 9, 65535) == Wire.put(Wire.put([], 9), 65537)

# An op that a reader does not know is skipped by its length.
expect {
	b = Wire.put_remove(Wire.put(Wire.put_record(start_batch, 99, 1), 5), 1, 2)
	read(b) == [Unknown(99), Remove({ slot: 1, gen: 2 })]
}

# A record that runs past the end, or one with too few words, is refused.
expect Wire.next(Wire.put_record(start_batch, 2, 2), 16) == Bad
expect Wire.next(Wire.put(Wire.put_record(start_batch, 2, 1), 5), 16) == Bad

body_a : Phys.Body
body_a = Phys.Body.make(1, 2)

body_b : Phys.Body
body_b = Phys.Body.make(3, 4)

sample : Wire.Writer -> Wire.Writer
sample = |w|
	w.begin(9, 2, 0xAB00000001)
		.pose({ slot: 1, grounded: False }, pose1)
		.event(Hit({ a: body_a, b: body_b, impulse: 1.5, at: { x: 1.0, y: 2.0, z: 3.0 }, normal: { x: 0.0, y: 1.0, z: 0.0 } }))
		.answer(5, Hit({ body: body_b, x: 1.0, y: 2.0, z: 3.0, nx: 0.0, ny: 1.0, nz: 0.0 }))
		.snapshot(3, [1, 2, 3])
		.end()

sample_head : Wire.Head
sample_head = { step: 9, epoch: 2, hash: 0xAB00000001, poses: 1, events: 1, answers: 1, pose_at: 52, event_at: 84, answer_at: 132, snapshot_at: 172 }

expect {
	b = sample(Wire.Writer.new(256)).bytes()
	Wire.head(Wire.Bytes.new(b), 0, b.len(), False) == Ok(sample_head) and b.len() == 184
}

# A second result starts where the first ends.
expect {
	b = sample(sample(Wire.Writer.new(512))).bytes()
	src = Wire.Bytes.new(b)
	Wire.result_end(src, 0, sample_head, False) == 184 and Wire.head(src, 184, 184, False) == Ok(sample_head)
}

# A section that runs past the arrived bytes is refused, one byte short included.
expect {
	b = sample(Wire.Writer.new(256)).bytes()
	src = Wire.Bytes.new(b)
	Wire.head(src, 0, 182, False).is_err() and Wire.head(src, 0, 40, False).is_err() and Wire.head(src, 0, b.len(), True).is_ok()
}

expect {
	b = Wire.Writer.new(256).begin(1, 0, 0).pose({ slot: 0, grounded: False }, pose1).end().bytes()
	Wire.head(Wire.Bytes.new(b), 0, b.len(), False).is_ok() and Wire.head(Wire.Bytes.new(b), 0, b.len(), True).is_err()
}

expect {
	v = { vx: 1.0, vy: 2.0, vz: 3.0, wx: 4.0, wy: 5.0, wz: 6.0 }
	b = Wire.Writer.new(256).begin(1, 0, 0).moving({ slot: 7, grounded: True }, pose1, v).moving({ slot: 8, grounded: False }, pose1, v).end().bytes()
	b.len() == 52 + 2 * 56 and Wire.word_at(b, 24) == 2 and Wire.word_at(b, 36) == 52 and Wire.word_at(b, 52) == 0x1000007 and Wire.word_at(b, 108) == 8 and Wire.f32_at(b, 52 + 32) == 1.0 and Wire.f32_at(b, 52 + 52) == 6.0
}

# Fixed offsets, as a GPU backend writes them, decode with the same header.
expect {
	l = Layout.fixed({ poses: 4, events: 4, answers: 4, velocities: False })
	w = Wire.Writer.new(4096).begin(1, 0, 0).pad_to(l.pose_at).pose({ slot: 0, grounded: False }, pose1).pad_to(l.event_at).event(Begin({ a: body_a, b: body_b })).pad_to(l.answer_at).answer(0, Miss).pad_to(l.bytes).end()
	b = w.bytes()
	match Wire.head(Wire.Bytes.new(b), 0, b.len(), False) {
		Ok(h) => h.pose_at == 256 and h.event_at == 512 and h.answer_at == 768 and b.len() == 1024
		Err(_) => False
	}
}

# `clear` keeps nothing of the old result.
expect sample(sample(Wire.Writer.new(512)).clear()).bytes() == sample(Wire.Writer.new(512)).bytes()

# An empty result is the 13 header words; one byte less or another magic is refused.
expect {
	b = Wire.Writer.new(64).begin(1, 0, 0).end().bytes()
	src = Wire.Bytes.new(b)
	other = Wire.Bytes.new(Wire.patch(b, 0, Wire.batch_magic))
	b.len() == 52 and Wire.head(src, 0, 52, False).is_ok() and Wire.head(src, 0, 51, False).is_err() and Wire.head(other, 0, 52, False).is_err()
}

# With no snapshot the last section ends the result, whichever it is.
expect {
	answered = Wire.Writer.new(256).begin(1, 0, 0).pose({ slot: 0, grounded: False }, pose1).answer(0, Miss).end().bytes()
	evented = Wire.Writer.new(256).begin(1, 0, 0).event(Begin({ a: body_a, b: body_b })).end().bytes()
	posed_only = Wire.Writer.new(256).begin(1, 0, 0).pose({ slot: 0, grounded: False }, pose1).end().bytes()
	[answered, evented, posed_only].keep_if(
		|b| {
			src = Wire.Bytes.new(b)
			match Wire.head(src, 0, b.len(), False) {
				Ok(h) => Wire.result_end(src, 0, h, False) != b.len()
				Err(_) => True
			}
		},
	) == []
}

# A drive of an unknown kind is refused, and one with too few words.
expect {
	odd = [0, 6].map(|kind| List.repeat(0.U32, 7).fold(Wire.put(Wire.put(Wire.put(Wire.put_record(start_batch, Wire.op_drive, 10), 1), 2), kind), |b, w| Wire.put(b, w)))
	short = Wire.put(Wire.put(Wire.put(Wire.put_record(start_batch, Wire.op_drive, 3), 1), 2), 1)
	odd.map(|b| Wire.next(b, 16)) == [Bad, Bad] and Wire.next(short, 16) == Bad
}

joint1 : Phys.Joint
joint1 = Phys.Joint.make(4, 9)

hinge : Phys.JointSpec
hinge = { a: body_a, b: To(body_b), on_a: pose1, on_b: Phys.identity, kind: Hinge({ lo: -1.0, hi: 2.0, motor: Off }), collide: False, break_at: Never }

motors : List(Phys.Motor)
motors = [Off, Speed({ target: 3.0, max: 4.0 }), Hold({ target: 5.0, max: 6.0, spring: { hertz: 7.0, damping: 8.0 } })]

joints : List(Phys.JointSpec)
joints = motors.map(|motor| { ..hinge, kind: Hinge({ lo: -1.0, hi: 2.0, motor }) })
	.concat(motors.map(|motor| { ..hinge, kind: Slide({ lo: -1.0, hi: 2.0, motor }) }))
	.concat([
		{ ..hinge, kind: Ball({ swing: 0.5, twist: 0.25 }), collide: True },
		{ ..hinge, kind: Fixed, b: World, on_b: pose1 },
		{ ..hinge, kind: Rope({ min: 1.0, max: 2.0, spring: Hard }), break_at: Impulse(30.0) },
		{ ..hinge, kind: Rope({ min: 1.0, max: 2.0, spring: Soft({ hertz: 3.0, damping: 4.0 }) }), collide: True, b: World, break_at: Impulse(0.0) },
	])

expect {
	b = joints.fold(start_batch, |acc, spec| Wire.put_join(acc, joint1, spec))
	read(b) == joints.map(|spec| Join({ joint: joint1, spec }))
}

expect {
	b = motors.fold(start_batch, |acc, motor| Wire.put_steer(acc, joint1, motor))
	read(Wire.put_unjoin(b, joint1)) == motors.map(|motor| Steer({ joint: joint1, motor })).append(Unjoin(joint1))
}

ground : Phys.Geometry
ground = Phys.Geometry.make(2, 5)

triangle : List(U8)
triangle = Wire.put_triangles([], [Vec3.zero, { x: 0.0, y: 0.0, z: 1.0 }, { x: 1.0, y: 0.0, z: 0.0 }], [0, 1, 2])

heights : List(U8)
heights = [1.0, 2.0, 3.0, 4.0].fold([], |b, y| Wire.put_f32(b, y))

expect {
	b = Wire.put_unload(Wire.put_load(Wire.put_load(start_batch, ground, Triangles(triangle)), ground, Heights({ side: 2, step: 0.5, data: heights })), ground)
	match read(b) {
		[Load(t), Load(h), Unload(g)] =>
			t.geometry == ground and t.what == Triangles and b.sublist({ start: t.at, len: t.len }) == triangle
				and h.geometry == ground and h.what == Heights({ side: 2, step: 0.5 }) and b.sublist({ start: h.at, len: h.len }) == heights and g == ground
		_ => False
	}
}

# A collider whose bytes do not have the size that it says is refused.
expect {
	fits = |bytes, what| Wire.collider_fits(bytes, 0, bytes.len(), what)
	grid = |side, step| Heights({ side, step })
	fits(triangle, Triangles) and fits(heights, grid(2, 1.0))
		and !fits(triangle.append(0), Triangles) and !fits(triangle.drop_last(4), Triangles) and !fits([], Triangles) and !fits(Wire.put_triangles([], [], [0, 0]), Triangles)
		and !fits(heights, grid(3, 1.0)) and !fits(heights, grid(1, 1.0)) and !fits(heights, grid(0, 1.0)) and !fits(heights, grid(2, 0.0)) and !fits(heights.append(0), grid(2, 1.0)) and !fits([], grid(2, 1.0))
}
expect Wire.next(Wire.put_load(start_batch, ground, Triangles(heights)), 16) == Bad

# One record of each form, alone in a batch.
each_record : List(List(U8))
each_record =
	specs.map(|s| Wire.put_spawn(start_batch, 3, 4, s))
		.concat(drives.map(|d| Wire.put_drive(start_batch, 5, 6, d)))
		.concat(asks.map(|a| Wire.put_ask(start_batch, 12, a)))
		.concat(joints.map(|s| Wire.put_join(start_batch, joint1, s)))
		.concat(motors.map(|m| Wire.put_steer(start_batch, joint1, m)))
		.concat([
			Wire.put_setup(start_batch, Phys.config(9)),
			Wire.put_remove(start_batch, 1, 2),
			Wire.put_correct(start_batch, 8, [1, 2, 3, 4, 5]),
			Wire.put_snapshot(start_batch, 1),
			Wire.put_unjoin(start_batch, joint1),
			Wire.put_load(start_batch, ground, Triangles(triangle)),
			Wire.put_load(start_batch, ground, Heights({ side: 2, step: 0.5, data: heights })),
			Wire.put_unload(start_batch, ground),
		])

# A record that lost its last word is refused, whether its length still counts the word or not.
expect {
	each_record.all(
		|b| {
			cut = b.drop_last(4)
			shorter = Wire.patch(cut, 16, Wire.word_at(cut, 16).minus_wrap(0x10000))
			Wire.next(b, 16) != Bad and Wire.next(cut, 16) == Bad and Wire.next(shorter, 16) == Bad
		},
	)
}

# A joint operation, joint kind, motor or collider kind with no meaning is refused.
expect {
	join = Wire.put_join(start_batch, joint1, hinge)
	odd = [Wire.patch(join, 20, 0), Wire.patch(join, 20, 4), Wire.patch(join, 112, 0), Wire.patch(join, 112, 6), Wire.patch(join, 124, 3), Wire.patch(Wire.put_load(start_batch, ground, Heights({ side: 2, step: 0.5, data: heights })), 28, 3)]
	odd.map(|b| Wire.next(b, 16)) == List.repeat(Bad, 6)
}

# The ops for a rollback of the backend have no meaning yet.
expect [11, 12, 13, 14, 15].map(|op| Wire.next(Wire.put_record(start_batch, op, 0), 16)) == [11, 12, 13, 14, 15].map(|op| Next(Unknown(op), 20))
