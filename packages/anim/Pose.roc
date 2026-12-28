## The pose of each skeleton as a function of one joint: the source of the kernel (`PoseGpu`)
## and of its CPU form. The inputs are buffers with a method `at`.
Pose :: [].{

	## What one animated model shows in a frame. A sample of a clip lies between two poses: the
	## numbers `*_a` and `*_b` of their first keys, and the part `*_t` of the way from a to b.
	## `*_extent` is the scale of the translations of the clip.
	##
	## The base has the clip `from` mixed in by `from_weight`. On the joints that have a bit of
	## `mask` in their `groups`, the clip `over` covers both by `over_weight`. A sample of
	## weight 0 is not read.
	Actor := {
		base_a : U32,
		base_b : U32,
		base_t : F32,
		base_extent : F32,
		from_a : U32,
		from_b : U32,
		from_t : F32,
		from_extent : F32,
		from_weight : F32,
		over_a : U32,
		over_b : U32,
		over_t : F32,
		over_extent : F32,
		over_weight : F32,
		mask : U32,

		## The first item of the actor, a multiple of `block`.
		first : U32,

		## The first row of its skeleton in the joint buffer, and the number of rows.
		first_joint : U32,
		joints : U32,

		## 1 / extent of the model.
		shrink : F32,
	}

	## One joint of a skeleton. `parent` counts from the first joint of the skeleton and is less
	## than the number of the joint itself. For a root it is 0xFFFF_FFFF. The other fields turn
	## the space of the model in its rest pose into the space of the joint: rotate, scale by `s`,
	## then add x, y and z.
	Joint := {
		groups : U32,
		parent : U32,
		qw : F32,
		qx : F32,
		qy : F32,
		qz : F32,
		s : F32,
		x : F32,
		y : F32,
		z : F32,

		## Fill the row up to 64 bytes. Write 0.
		zero0 : U32,
		zero1 : U32,
		zero2 : U32,
		zero3 : U32,
		zero4 : U32,
		zero5 : U32,
	}

	## One joint of one pose of a clip, relative to its parent. Two snorm16 in each word, the
	## first one in the low half: rotation x and y, rotation z and w, translation x and y. The
	## last word has the translation z and the scale as a U16 in steps of 1 / 8192.
	Key := { qxy : U32, qzw : U32, txy : U32, tzs : U32 }

	## The three rows of a matrix that takes a vertex from the rest pose to the pose of the
	## frame. Positions before and after are parts of the extent of the model.
	Matrix := {
		m00 : F32,
		m01 : F32,
		m02 : F32,
		m03 : F32,
		m10 : F32,
		m11 : F32,
		m12 : F32,
		m13 : F32,
		m20 : F32,
		m21 : F32,
		m22 : F32,
		m23 : F32,
	}

	## A place relative to another: rotate, scale by `s`, then add x, y and z.
	Place : { x : F32, y : F32, z : F32, qx : F32, qy : F32, qz : F32, qw : F32, s : F32 }

	## The row of a joint, for the bake. `rest` is the place of the joint in the space of the
	## model in its rest pose, with a rotation of length 1 and a scale that is not 0.
	joint_of : Pose.Place, { parent : U32, groups : U32 } -> Pose.Joint
	joint_of = |rest, { parent, groups }| {
		undo = { x: 0, y: 0, z: 0, qx: 0 - rest.qx, qy: 0 - rest.qy, qz: 0 - rest.qz, qw: rest.qw, s: 1 / rest.s }
		inverse = compose(undo, { x: 0 - rest.x, y: 0 - rest.y, z: 0 - rest.z, qx: 0, qy: 0, qz: 0, qw: 1, s: 1 })
		{ groups, parent, qw: inverse.qw, qx: inverse.qx, qy: inverse.qy, qz: inverse.qz, s: inverse.s, x: inverse.x, y: inverse.y, z: inverse.z, zero0: 0, zero1: 0, zero2: 0, zero3: 0, zero4: 0, zero5: 0 }
	}

	## The key of a joint, for the bake. `at` is relative to the parent of the joint, and to the
	## model for a root. `extent` is that of the clip, at least the largest |x|, |y| or |z| of
	## its keys. The scale is less than 8.
	key_of : Pose.Place, F32 -> Pose.Key
	key_of = |at, extent| {
		k = if (extent > 0) 1 / extent else 0
		{
			qxy: words_of(at.qx, at.qy),
			qzw: words_of(at.qz, at.qw),
			txy: words_of(at.x * k, at.y * k),
			tzs: words_of(at.z * k, 0) + (at.s * 8192 + 0.5).max(0).min(65535).to_u32_wrap().shl_wrap(16),
		}
	}

	## `owners` has the number of an actor for each `block` items.
	block : U32
	block = 8

	## The matrix of item `i`. An item behind the last joint of its actor is the identity.
	pose : U32, { actors : a, joints : j, keys : k, owners : o } -> Pose.Matrix
		where [a.at : a, U32 -> Pose.Actor, j.at : j, U32 -> Pose.Joint, k.at : k, U32 -> Pose.Key, o.at : o, U32 -> U32]
	pose = |i, b| {
		actor = b.actors.at(b.owners.at(i.shr_zf_wrap(3)))
		joint = i.minus_wrap(actor.first)
		if joint >= actor.joints {
			{ m00: 1, m01: 0, m02: 0, m03: 0, m10: 0, m11: 1, m12: 0, m13: 0, m20: 0, m21: 0, m22: 1, m23: 0 }
		} else {
			own = b.joints.at(actor.first_joint.plus_wrap(joint))
			var $sum = { x: own.x, y: own.y, z: own.z, qx: own.qx, qy: own.qy, qz: own.qz, qw: own.qw, s: own.s }
			var $row = own
			var $at = joint
			var $goes_on = Bool.True
			while $goes_on {
				base = between(place(b.keys.at(actor.base_a.plus_wrap($at)), actor.base_extent), place(b.keys.at(actor.base_b.plus_wrap($at)), actor.base_extent), actor.base_t)
				faded = if actor.from_weight > 0 {
					from = between(place(b.keys.at(actor.from_a.plus_wrap($at)), actor.from_extent), place(b.keys.at(actor.from_b.plus_wrap($at)), actor.from_extent), actor.from_t)
					between(base, from, actor.from_weight)
				} else {
					base
				}
				local = if actor.over_weight > 0 and $row.groups.bitwise_and(actor.mask) != 0 {
					over = between(place(b.keys.at(actor.over_a.plus_wrap($at)), actor.over_extent), place(b.keys.at(actor.over_b.plus_wrap($at)), actor.over_extent), actor.over_t)
					between(faded, over, actor.over_weight)
				} else {
					faded
				}
				$sum = compose(unit(local), $sum)
				parent = $row.parent
				# The order of the joints ends the walk, also in a damaged pack.
				if parent < $at {
					$row = b.joints.at(actor.first_joint.plus_wrap(parent))
					$at = parent
				} else {
					$goes_on = Bool.False
				}
			}
			# The translator refuses a call with the whole record that a loop leaves.
			matrix({ x: $sum.x, y: $sum.y, z: $sum.z, qx: $sum.qx, qy: $sum.qy, qz: $sum.qz, qw: $sum.qw, s: $sum.s }, actor.shrink)
		}
	}
}

# Two numbers from -1 to 1 as snorm16, the first one in the low half.
words_of : F32, F32 -> U32
words_of = |a, b| {
	bits = |v| (v.max(-1).min(1) * 32767 + 32768.5).to_i64_wrap().to_u32_wrap().minus_wrap(32768).bitwise_and(0xFFFF)
	bits(a).bitwise_or(bits(b).shl_wrap(16))
}

place : Pose.Key, F32 -> Pose.Place
place = |k, extent| {
	x: low(k.txy) * extent,
	y: high(k.txy) * extent,
	z: low(k.tzs) * extent,
	qx: low(k.qxy),
	qy: high(k.qxy),
	qz: low(k.qzw),
	qw: high(k.qzw),
	s: k.tzs.shr_zf_wrap(16).to_f32() / 8192,
}

# With a rotation of length 1.
unit : Pose.Place -> Pose.Place
unit = |m| {
	long = (m.qx * m.qx + m.qy * m.qy + m.qz * m.qz + m.qw * m.qw).sqrt()
	k = if (long > 0) 1 / long else 0
	{ x: m.x, y: m.y, z: m.z, qx: m.qx * k, qy: m.qy * k, qz: m.qz * k, qw: m.qw * k, s: m.s }
}

# The two snorm16 of a word.
low : U32 -> F32
low = |word| high(word.shl_wrap(16))

# With a branch for the sign, SwiftShader (the software device of Chromium) does not finish the
# compilation of the kernel.
high : U32 -> F32
high = |word| ((word.shr_zf_wrap(16).bitwise_xor(0x8000).to_f32() - 32768) / 32767).max(-1)

# The rotation goes the short way and does not have length 1.
between : Pose.Place, Pose.Place, F32 -> Pose.Place
between = |a, b, t| {
	u = 1 - t
	dot = a.qx * b.qx + a.qy * b.qy + a.qz * b.qz + a.qw * b.qw
	v = if (dot < 0) 0 - t else t
	{
		x: a.x * u + b.x * t,
		y: a.y * u + b.y * t,
		z: a.z * u + b.z * t,
		qx: a.qx * u + b.qx * v,
		qy: a.qy * u + b.qy * v,
		qz: a.qz * u + b.qz * v,
		qw: a.qw * u + b.qw * v,
		s: a.s * u + b.s * t,
	}
}

# `b` first, then `a`.
compose : Pose.Place, Pose.Place -> Pose.Place
compose = |a, b| {
	# The turn of v by q is v + 2w (u x v) + 2 u x (u x v).
	tx = 2 * (a.qy * b.z - a.qz * b.y)
	ty = 2 * (a.qz * b.x - a.qx * b.z)
	tz = 2 * (a.qx * b.y - a.qy * b.x)
	{
		x: a.x + a.s * (b.x + a.qw * tx + a.qy * tz - a.qz * ty),
		y: a.y + a.s * (b.y + a.qw * ty + a.qz * tx - a.qx * tz),
		z: a.z + a.s * (b.z + a.qw * tz + a.qx * ty - a.qy * tx),
		qx: a.qw * b.qx + a.qx * b.qw + a.qy * b.qz - a.qz * b.qy,
		qy: a.qw * b.qy - a.qx * b.qz + a.qy * b.qw + a.qz * b.qx,
		qz: a.qw * b.qz + a.qx * b.qy - a.qy * b.qx + a.qz * b.qw,
		qw: a.qw * b.qw - a.qx * b.qx - a.qy * b.qy - a.qz * b.qz,
		s: a.s * b.s,
	}
}

matrix : Pose.Place, F32 -> Pose.Matrix
matrix = |m, shrink| {
	d = 2 * m.s
	{
		m00: m.s - d * (m.qy * m.qy + m.qz * m.qz),
		m01: d * (m.qx * m.qy - m.qw * m.qz),
		m02: d * (m.qx * m.qz + m.qw * m.qy),
		m03: m.x * shrink,
		m10: d * (m.qx * m.qy + m.qw * m.qz),
		m11: m.s - d * (m.qx * m.qx + m.qz * m.qz),
		m12: d * (m.qy * m.qz - m.qw * m.qx),
		m13: m.y * shrink,
		m20: d * (m.qx * m.qz - m.qw * m.qy),
		m21: d * (m.qy * m.qz + m.qw * m.qx),
		m22: m.s - d * (m.qx * m.qx + m.qy * m.qy),
		m23: m.z * shrink,
	}
}

# ------------------------------------------------------------ tests

# A buffer for the tests. A read past the end is an error of the test.
Items(t) := { list : List(t) }.{
	at : Items(t), U32 -> t
	at = |v, i| match v.list.get(i.to_u64()) {
		Ok(item) => item
		Err(_) => {
			crash "a read past the end of a buffer"
		}
	}
}

still : Pose.Place
still = { x: 0, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1, s: 1 }

# A quarter turn about z, from +x to +y.
quarter : Pose.Place
quarter = { ..still, qz: 0.70710677, qw: 0.70710677 }

# An arm along x of a model with extent 2: joint 0 at the origin, joint 1 at x = 1 and joint 2 at
# x = 2. Joint 2 has the bit 2.
arm : List(Pose.Joint)
arm = [
	Pose.joint_of(still, { parent: 0xFFFF_FFFF, groups: 1 }),
	Pose.joint_of({ ..still, x: 1 }, { parent: 0, groups: 1 }),
	Pose.joint_of({ ..still, x: 2 }, { parent: 1, groups: 3 }),
]

# Poses of the arm, whose joints have these turns: number 0 straight, 1 with a bent elbow (joint
# 1), 2 with a bent hand (joint 2), 3 with a hand of size 2, 4 with both bent.
poses : List(Pose.Key)
poses = {
	bent = { ..quarter, x: 1 }
	straight = { ..still, x: 1 }
	[still, straight, straight, still, bent, straight, still, straight, bent, still, straight, { ..straight, s: 2 }, still, bent, bent].map(|p| Pose.key_of(p, 4))
}

# The actor stands in pose `p`.
in_pose : U32 -> Pose.Actor
in_pose = |p| { base_a: 3 * p, base_b: 3 * p, base_t: 0, base_extent: 4, from_a: 0, from_b: 0, from_t: 0, from_extent: 4, from_weight: 0, over_a: 0, over_b: 0, over_t: 0, over_extent: 4, over_weight: 0, mask: 0, first: 0, first_joint: 0, joints: 3, shrink: 0.5 }

# Where the vertex at `x` of the arm goes that follows joint `joint`.
goes : Pose.Actor, U32, F32 -> (F32, F32)
goes = |actor, joint, x| {
	m = Pose.pose(joint, { actors: Items.({ list: [actor] }), joints: Items.({ list: arm }), keys: Items.({ list: poses }), owners: Items.({ list: [0.U32] }) })
	# Before and after, a position is a part of the extent 2.
	(2 * (m.m00 * x / 2 + m.m03), 2 * (m.m10 * x / 2 + m.m13))
}

is_at : (F32, F32), (F32, F32) -> Bool
is_at = |(a, b), (x, y)| (a - x).abs() < 0.001 and (b - y).abs() < 0.001

# In the rest pose all vertices stay.
expect is_at(goes(in_pose(0), 0, 0.5), (0.5, 0)) and is_at(goes(in_pose(0), 2, 3), (3, 0))

# A bent elbow takes the hand along.
expect is_at(goes(in_pose(1), 0, 0.5), (0.5, 0)) and is_at(goes(in_pose(1), 1, 2), (1, 1)) and is_at(goes(in_pose(1), 2, 3), (1, 2))

expect is_at(goes(in_pose(2), 2, 3), (2, 1))

# The scale of a joint is around the joint.
expect is_at(goes(in_pose(3), 2, 2.5), (3, 0)) and is_at(goes(in_pose(3), 1, 1.5), (1.5, 0))

# Half of the way between two poses is an eighth of a turn, by time and by a fade.
expect {
	half = (1.70710677.F32, 0.70710677.F32)
	is_at(goes({ ..in_pose(0), base_b: 3, base_t: 0.5 }, 1, 2), half)
		and is_at(goes({ ..in_pose(0), from_a: 3, from_b: 3, from_weight: 0.5 }, 1, 2), half)
		and is_at(goes({ ..in_pose(0), from_a: 0, from_b: 3, from_t: 1, from_weight: 1 }, 1, 2), (1, 1))
}

# An overlay with both joints bent moves only the hand, which is in its mask.
expect {
	a = { ..in_pose(0), over_a: 12, over_b: 12, over_weight: 1, mask: 2 }
	is_at(goes(a, 1, 1.5), (1.5, 0)) and is_at(goes(a, 2, 3), (2, 1)) and is_at(goes({ ..a, mask: 4 }, 2, 3), (3, 0))
}

# The way between two rotations is the short one: q and -q are the same rotation.
expect {
	minus = |p| { ..p, qx: 0 - p.qx, qy: 0 - p.qy, qz: 0 - p.qz, qw: 0 - p.qw }
	m = unit(between(quarter, minus(quarter), 0.5))
	(m.qz - quarter.qz).abs() < 0.001 and (m.qw - quarter.qw).abs() < 0.001
}

# The items behind the last joint are the identity. An actor finds its own joints from `first`.
expect {
	at = |i, owners, second| Pose.pose(i, { actors: Items.({ list: [in_pose(0), second] }), joints: Items.({ list: arm }), keys: Items.({ list: poses }), owners: Items.({ list: owners }) })
	second = { ..in_pose(1), first: 8 }
	rest = at(3, [0, 1], second)
	(rest.m00, rest.m11, rest.m22, rest.m03, rest.m01) == (1, 1, 1, 0, 0) and at(9, [0, 1], second).m00.abs() < 0.001 and at(1, [0, 1], second).m00 > 0.999
}

# A joint whose parent does not come before it is a root, so no pack stops the kernel.
expect {
	loose = arm.set(1, Pose.joint_of({ ..still, x: 1 }, { parent: 1, groups: 1 })) ?? []
	m = Pose.pose(2, { actors: Items.({ list: [in_pose(0)] }), joints: Items.({ list: loose }), keys: Items.({ list: poses }), owners: Items.({ list: [0.U32] }) })
	m.m00 == 1 and m.m03.abs() < 0.001
}

# The inverse of a place with a turn, a scale and a position.
expect {
	at = { ..quarter, x: 1, y: 2, z: 3, s: 2 }
	j = Pose.joint_of(at, { parent: 0, groups: 0 })
	m = compose(at, { x: j.x, y: j.y, z: j.z, qx: j.qx, qy: j.qy, qz: j.qz, qw: j.qw, s: j.s })
	[m.x, m.y, m.z, m.qx, m.qy, m.qz, m.qw - 1, m.s - 1].fold(True, |ok, v| ok and v.abs() < 0.0001)
}

# A key keeps its numbers, also at both ends of their range.
expect {
	p = place(Pose.key_of({ x: -4, y: 4, z: 1, qx: -1, qy: 0, qz: 0.5, qw: 1, s: 7.5 }, 4), 4)
	(p.x, p.y, p.qx, p.qy, p.qw, p.s) == (-4, 4, -1, 0, 1, 7.5) and (p.z - 1).abs() < 0.0002 and (p.qz - 0.5).abs() < 0.0001
}

# Quarter turns about x, y and z take y to z, z to x and x to y.
expect {
	c = 0.70710677.F32
	column = |m, i| match i {
		0 => (m.m00, m.m10, m.m20)
		1 => (m.m01, m.m11, m.m21)
		_ => (m.m02, m.m12, m.m22)
	}
	turned = |p, i, (x, y, z)| {
		(a, b, d) = column(matrix(p, 1), i)
		(a - x).abs() < 0.0001 and (b - y).abs() < 0.0001 and (d - z).abs() < 0.0001
	}
	turned({ ..still, qx: c, qw: c }, 1, (0, 0, 1)) and turned({ ..still, qy: c, qw: c }, 2, (1, 0, 0)) and turned({ ..still, qz: c, qw: c }, 0, (0, 1, 0))
}

# Two places one after the other are the product of their matrices, for turns about all axes.
expect {
	a = { x: 1, y: -2, z: 3, qx: 0.1, qy: 0.7, qz: -0.5, qw: 0.5, s: 2 }
	b = { x: -4, y: 0.5, z: 2, qx: 0.7, qy: -0.1, qz: 0.5, qw: 0.5, s: 0.5 }
	rows = |m| [[m.m00, m.m01, m.m02, m.m03], [m.m10, m.m11, m.m12, m.m13], [m.m20, m.m21, m.m22, m.m23]]
	at = |m, i, j| m.get(i).ok_or([]).get(j).ok_or(9)
	(ma, mb, both) = (rows(matrix(a, 1)), rows(matrix(b, 1)), rows(matrix(compose(a, b), 1)))
	[0.U64, 1, 2].all(
		|i| [0.U64, 1, 2, 3].all(
			|j| {
				want = at(ma, i, 0) * at(mb, 0, j) + at(ma, i, 1) * at(mb, 1, j) + at(ma, i, 2) * at(mb, 2, j) + (if (j == 3) at(ma, i, 3) else 0)
				(want - at(both, i, j)).abs() < 0.0001
			},
		),
	)
}
