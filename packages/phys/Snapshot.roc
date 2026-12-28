## The neutral snapshot of a world, for joins, saves, resyncs and `correct`. Any backend can
## restore the public part. The private block (warm-start caches, contact persistence) is
## only for a backend of the same name and version; the next steps are then bit-equal.
##
## Words: magic "PHS2", step (2), body count; per body: slot, gen, kind, shape tag, 3 sizes,
## material, layer, mask, flags, pose (7), velocity (6), asleep, walk (4); then the joint count;
## per joint: slot, gen, spec (`Wire`); then the geometry count; per geometry: slot, gen; then
## 0, or 1 and the private block: name length, name, version, byte count, bytes.
##
## The snapshot names the geometry of `Sim.load` and does not hold its bytes. A backend can
## restore it only when it has that geometry.
import Phys
import Wire

Snapshot :: [].{

	## "PHS2".
	magic : U32
	magic = 0x32534850

	body_words : U64
	body_words = 29

	joint_words : U64
	joint_words = 2 + Wire.joint_words

	Body : { slot : U32, gen : U32, kind : Phys.Kind, shape : Phys.Shape, material : U32, layer : U32, mask : U32, report : Bool, bullet : Bool, pose : Phys.Pose, velocity : Phys.Velocity, asleep : Bool, walk : Phys.Walk }

	## `spec`: with the motor as it is now.
	Joint : { joint : Phys.Joint, spec : Phys.JointSpec }

	Private : [NoPrivate, Private({ backend : Str, version : U32, bytes : List(U8) })]

	## `bodies`, `joints` and `geometry`: in slot order.
	World : { step : U64, bodies : List(Snapshot.Body), joints : List(Snapshot.Joint), geometry : List(Phys.Geometry), private : Snapshot.Private }

	encode : Snapshot.World -> List(U8)
	encode = |world| {
		var $b = Wire.put(Wire.put_u64(Wire.put([], Snapshot.magic), world.step), world.bodies.len().to_u32_wrap())
		for body in world.bodies {
			$b = Snapshot.put_body($b, body)
		}
		$b = Wire.put($b, world.joints.len().to_u32_wrap())
		for j in world.joints {
			$b = Wire.put_joint_spec(Wire.put(Wire.put($b, j.joint.slot()), j.joint.gen()), j.spec)
		}
		$b = Wire.put($b, world.geometry.len().to_u32_wrap())
		for g in world.geometry {
			$b = Wire.put(Wire.put($b, g.slot()), g.gen())
		}
		match world.private {
			NoPrivate => Wire.put($b, 0)
			Private(p) => {
				name = p.backend.to_utf8()
				b1 = Wire.put_bytes(Wire.put(Wire.put($b, 1), name.len().to_u32_wrap()), name)
				Wire.put_bytes(Wire.put(Wire.put(b1, p.version), p.bytes.len().to_u32_wrap()), p.bytes)
			}
		}
	}

	put_body : List(U8), Snapshot.Body -> List(U8)
	put_body = |b, s| {
		kind = match s.kind {
			Static => 0
			Kinematic => 1
			Dynamic => 2
			Character => 3
		}
		flags = U32.bitwise_or(if (s.report) 1 else 0, if (s.bullet) 2 else 0)
		b1 = Wire.put_shape(Wire.put(Wire.put(Wire.put(b, s.slot), s.gen), kind), s.shape)
		b2 = Wire.put_pose(Wire.put(Wire.put(Wire.put(Wire.put(b1, s.material), s.layer), s.mask), flags), s.pose)
		Wire.put_walk(Wire.put(Wire.put_velocity(b2, s.velocity), if (s.asleep) 1 else 0), s.walk)
	}

	decode : List(U8) -> Try(Snapshot.World, [BadSnapshot])
	decode = |b| {
		if b.len() < 28 or Wire.word_at(b, 0) != Snapshot.magic {
			return Err(BadSnapshot)
		}
		count = Wire.word_at(b, 12).to_u64()
		if 16 + count * Snapshot.body_words * 4 + 12 > b.len() {
			return Err(BadSnapshot)
		}
		var $bodies = List.with_capacity(count)
		var $i = 0.U64
		while $i < count {
			body = Snapshot.body_at(b, 16 + $i * Snapshot.body_words * 4)?
			$bodies = $bodies.append(body)
			$i = $i + 1
		}
		at = 16 + count * Snapshot.body_words * 4
		joint_count = Wire.word_at(b, at).to_u64()
		geometry_at = at + 4 + joint_count * Snapshot.joint_words * 4
		if geometry_at + 8 > b.len() {
			return Err(BadSnapshot)
		}
		var $joints = List.with_capacity(joint_count)
		$i = 0
		while $i < joint_count {
			joint_at = at + 4 + $i * Snapshot.joint_words * 4
			spec = Wire.joint_spec_at(b, joint_at + 8).map_err(|_| BadSnapshot)?
			$joints = $joints.append({ joint: Phys.Joint.make(Wire.word_at(b, joint_at), Wire.word_at(b, joint_at + 4)), spec })
			$i = $i + 1
		}
		geometry_count = Wire.word_at(b, geometry_at).to_u64()
		block_at = geometry_at + 4 + geometry_count * 8
		if block_at + 4 > b.len() {
			return Err(BadSnapshot)
		}
		var $geometry = List.with_capacity(geometry_count)
		$i = 0
		while $i < geometry_count {
			$geometry = $geometry.append(Phys.Geometry.make(Wire.word_at(b, geometry_at + 4 + $i * 8), Wire.word_at(b, geometry_at + 8 + $i * 8)))
			$i = $i + 1
		}
		private = Snapshot.private_at(b, block_at)?
		Ok({ step: Wire.u64_at(b, 4), bodies: $bodies, joints: $joints, geometry: $geometry, private })
	}

	body_at : List(U8), U64 -> Try(Snapshot.Body, [BadSnapshot])
	body_at = |b, at| {
		w = |k| Wire.word_at(b, at + 4 * k)
		kind = match w(2) {
			0 => Static
			1 => Kinematic
			2 => Dynamic
			3 => Character
			_ => {
				return Err(BadSnapshot)
			}
		}
		shape = Wire.shape_at(b, at + 12).map_err(|_| BadSnapshot)?
		Ok({
			slot: w(0),
			gen: w(1),
			kind,
			shape,
			material: w(7),
			layer: w(8),
			mask: w(9),
			report: w(10).bitwise_and(1) != 0,
			bullet: w(10).bitwise_and(2) != 0,
			pose: Wire.read_pose(b, at + 44),
			velocity: Wire.velocity_at(b, at + 72),
			asleep: w(24) != 0,
			walk: Wire.walk_at(b, at + 100),
		})
	}

	private_at : List(U8), U64 -> Try(Snapshot.Private, [BadSnapshot])
	private_at = |b, at| {
		if Wire.word_at(b, at) == 0 {
			return Ok(NoPrivate)
		}
		name_len = Wire.word_at(b, at + 4).to_u64()
		version_at = at + 8 + Wire.words_of(name_len) * 4
		if version_at + 8 > b.len() {
			return Err(BadSnapshot)
		}
		len = Wire.word_at(b, version_at + 4).to_u64()
		if version_at + 8 + len > b.len() {
			return Err(BadSnapshot)
		}
		match Str.from_utf8(b.sublist({ start: at + 8, len: name_len })) {
			Ok(backend) => Ok(Private({ backend, version: Wire.word_at(b, version_at), bytes: b.sublist({ start: version_at + 8, len }) }))
			Err(_) => Err(BadSnapshot)
		}
	}

	## The private bytes, for a backend of the same name and version.
	private_for : Snapshot.World, Str, U32 -> Try(List(U8), [Other])
	private_for = |world, backend, version|
		match world.private {
			Private(p) => if (p.backend == backend and p.version == version) Ok(p.bytes) else Err(Other)
			NoPrivate => Err(Other)
		}
}

# Tests.

crate : Snapshot.Body
crate = {
	slot: 4,
	gen: 2,
	kind: Dynamic,
	shape: Box({ hx: 1.0, hy: 2.0, hz: 3.0 }),
	material: 7,
	layer: 8,
	mask: 9,
	report: True,
	bullet: False,
	pose: { x: 1.0, y: 2.0, z: 3.0, qx: 0.0, qy: 1.0, qz: 0.0, qw: 0.0 },
	velocity: { vx: 1.0, vy: 2.0, vz: 3.0, wx: 4.0, wy: 5.0, wz: 6.0 },
	asleep: True,
	walk: Phys.walk,
}

door : Phys.JointSpec
door = { a: Phys.Body.make(4, 2), b: To(Phys.Body.make(5, 2)), on_a: crate.pose, on_b: Phys.identity, kind: Hinge({ lo: 0.0, hi: 1.0, motor: Speed({ target: 1.0, max: 2.0 }) }), collide: False, break_at: Impulse(5.0) }

empty : Snapshot.World
empty = { step: 1, bodies: [], joints: [], geometry: [], private: NoPrivate }

scene : Snapshot.World
scene = {
	step: 0x100000005,
	bodies: [
		crate,
		{ ..crate, slot: 5, kind: Static, report: False, bullet: True, asleep: False },
		{ ..crate, slot: 6, kind: Kinematic },
		{ ..crate, slot: 7, kind: Character, shape: Capsule({ r: 0.5, half: 1.0 }), walk: { step_up: 1.0, snap: 2.0, slope: 0.5, grace: 3 } },
		{ ..crate, slot: 9, kind: Static, shape: Loaded(Phys.Geometry.make(1, 2)) },
	],
	joints: [{ joint: Phys.Joint.make(0, 3), spec: door }, { joint: Phys.Joint.make(2, 0), spec: { ..door, b: World, kind: Fixed } }],
	geometry: [Phys.Geometry.make(1, 2), Phys.Geometry.make(4, 0)],
	private: Private({ backend: "phys-cpu", version: 3, bytes: [1, 2, 3, 4, 5] }),
}

expect Snapshot.decode(Snapshot.encode(scene)) == Ok(scene)
expect Snapshot.decode(Snapshot.encode({ ..scene, private: NoPrivate })) == Ok({ ..scene, private: NoPrivate })
expect Snapshot.decode(Snapshot.encode(empty)) == Ok(empty)
expect Snapshot.encode({ ..empty, bodies: [crate] }).len() == 16 + 116 + 12

# A short, cut or foreign snapshot is refused.
expect Snapshot.decode([]).is_err()
expect Snapshot.decode(Wire.patch(Snapshot.encode(scene), 0, 1)).is_err()
expect Snapshot.decode(Wire.patch(Snapshot.encode(scene), 12, 1000)).is_err()
expect {
	b = Snapshot.encode(scene)
	Snapshot.decode(b.sublist({ start: 0, len: b.len() - 8 })).is_err()
}
expect Snapshot.decode(Wire.patch(Snapshot.encode(scene), 16 + 8, 4)).is_err()

# The private block is for the same backend name and version only.
expect Snapshot.private_for(scene, "phys-cpu", 3) == Ok([1, 2, 3, 4, 5])
expect Snapshot.private_for(scene, "phys-cpu", 4) == Err(Other)
expect Snapshot.private_for(scene, "phys-gpu", 3) == Err(Other)

# A count far past the bytes is refused before anything is allocated for it.
expect Snapshot.decode(Wire.patch(Snapshot.encode(scene), 12, 0xFFFFFFFF)).is_err()

# Cut anywhere, a snapshot is refused, and so are joint and geometry counts past the bytes.
expect {
	b = Snapshot.encode({ ..scene, private: NoPrivate })
	joints_at = 16 + 5 * 116
	geometry_at = joints_at + 4 + 2 * 120
	var $words = 0.U64
	var $refused = True
	while $words * 4 < b.len() {
		$refused = $refused and Snapshot.decode(b.sublist({ start: 0, len: $words * 4 })).is_err()
		$words = $words + 1
	}
	$refused and Wire.word_at(b, joints_at) == 2 and Wire.word_at(b, geometry_at) == 2
		and Snapshot.decode(Wire.patch(b, joints_at, 0xFFFFFFFF)).is_err() and Snapshot.decode(Wire.patch(b, geometry_at, 0xFFFFFFFF)).is_err()
		and Snapshot.decode(Wire.patch(b, joints_at + 4 + 8 + 80, 9)).is_err()
}
