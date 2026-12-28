## Matrices and places in `F64`, with +, -, x, / and `sqrt` only, so a bake gives the same bytes
## on every machine.
Space :: [].{

	Vec : { x : F64, y : F64, z : F64 }

	## The first three rows of a matrix whose last row is 0, 0, 0, 1.
	Mat : {
		a0 : F64,
		a1 : F64,
		a2 : F64,
		a3 : F64,
		b0 : F64,
		b1 : F64,
		b2 : F64,
		b3 : F64,
		c0 : F64,
		c1 : F64,
		c2 : F64,
		c3 : F64,
	}

	## Rotate, scale by `s`, then add x, y and z. The rotation has length 1.
	Place : { x : F64, y : F64, z : F64, qx : F64, qy : F64, qz : F64, qw : F64, s : F64 }

	Turn : { x : F64, y : F64, z : F64, w : F64 }

	identity : Space.Mat
	identity = { a0: 1, a1: 0, a2: 0, a3: 0, b0: 0, b1: 1, b2: 0, b3: 0, c0: 0, c1: 0, c2: 1, c3: 0 }

	here : Space.Place
	here = { x: 0, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1, s: 1 }

	## `n` first, then `m`.
	times : Space.Mat, Space.Mat -> Space.Mat
	times = |m, n| {
		a0: m.a0 * n.a0 + m.a1 * n.b0 + m.a2 * n.c0,
		a1: m.a0 * n.a1 + m.a1 * n.b1 + m.a2 * n.c1,
		a2: m.a0 * n.a2 + m.a1 * n.b2 + m.a2 * n.c2,
		a3: m.a0 * n.a3 + m.a1 * n.b3 + m.a2 * n.c3 + m.a3,
		b0: m.b0 * n.a0 + m.b1 * n.b0 + m.b2 * n.c0,
		b1: m.b0 * n.a1 + m.b1 * n.b1 + m.b2 * n.c1,
		b2: m.b0 * n.a2 + m.b1 * n.b2 + m.b2 * n.c2,
		b3: m.b0 * n.a3 + m.b1 * n.b3 + m.b2 * n.c3 + m.b3,
		c0: m.c0 * n.a0 + m.c1 * n.b0 + m.c2 * n.c0,
		c1: m.c0 * n.a1 + m.c1 * n.b1 + m.c2 * n.c1,
		c2: m.c0 * n.a2 + m.c1 * n.b2 + m.c2 * n.c2,
		c3: m.c0 * n.a3 + m.c1 * n.b3 + m.c2 * n.c3 + m.c3,
	}

	point : Space.Mat, Space.Vec -> Space.Vec
	point = |m, p| {
		x: m.a0 * p.x + m.a1 * p.y + m.a2 * p.z + m.a3,
		y: m.b0 * p.x + m.b1 * p.y + m.b2 * p.z + m.b3,
		z: m.c0 * p.x + m.c1 * p.y + m.c2 * p.z + m.c3,
	}

	## Negative for a matrix that mirrors.
	determinant : Space.Mat -> F64
	determinant = |m| m.a0 * (m.b1 * m.c2 - m.b2 * m.c1) - m.a1 * (m.b0 * m.c2 - m.b2 * m.c0) + m.a2 * (m.b0 * m.c1 - m.b1 * m.c0)

	## The matrix for normals: right also with different scales along the axes and with a mirror.
	## Its results do not have length 1.
	for_normals : Space.Mat -> Space.Mat
	for_normals = |m| {
		k = if (Space.determinant(m) < 0) -1.F64 else 1
		{
			a0: k * (m.b1 * m.c2 - m.b2 * m.c1),
			a1: k * (m.b2 * m.c0 - m.b0 * m.c2),
			a2: k * (m.b0 * m.c1 - m.b1 * m.c0),
			a3: 0,
			b0: k * (m.a2 * m.c1 - m.a1 * m.c2),
			b1: k * (m.a0 * m.c2 - m.a2 * m.c0),
			b2: k * (m.a1 * m.c0 - m.a0 * m.c1),
			b3: 0,
			c0: k * (m.a1 * m.b2 - m.a2 * m.b1),
			c1: k * (m.a2 * m.b0 - m.a0 * m.b2),
			c2: k * (m.a0 * m.b1 - m.a1 * m.b0),
			c3: 0,
		}
	}

	of_parts : Space.Vec, Space.Turn, Space.Vec -> Space.Mat
	of_parts = |t, q, s| {
		a0: s.x * (1 - 2 * (q.y * q.y + q.z * q.z)),
		a1: s.y * 2 * (q.x * q.y - q.w * q.z),
		a2: s.z * 2 * (q.x * q.z + q.w * q.y),
		a3: t.x,
		b0: s.x * 2 * (q.x * q.y + q.w * q.z),
		b1: s.y * (1 - 2 * (q.x * q.x + q.z * q.z)),
		b2: s.z * 2 * (q.y * q.z - q.w * q.x),
		b3: t.y,
		c0: s.x * 2 * (q.x * q.z - q.w * q.y),
		c1: s.y * 2 * (q.y * q.z + q.w * q.x),
		c2: s.z * (1 - 2 * (q.x * q.x + q.y * q.y)),
		c3: t.z,
	}

	## The matrix from its 16 numbers, column by column.
	of_columns : (U64 -> F64) -> Space.Mat
	of_columns = |n| {
		a0: n(0),
		a1: n(4),
		a2: n(8),
		a3: n(12),
		b0: n(1),
		b1: n(5),
		b2: n(9),
		b3: n(13),
		c0: n(2),
		c1: n(6),
		c2: n(10),
		c3: n(14),
	}

	scaling : F64 -> Space.Mat
	scaling = |k| { ..Space.identity, a0: k, b1: k, c2: k }

	of_place : Space.Place -> Space.Mat
	of_place = |p| Space.of_parts({ x: p.x, y: p.y, z: p.z }, { x: p.qx, y: p.qy, z: p.qz, w: p.qw }, { x: p.s, y: p.s, z: p.s })

	## The place of a matrix that rotates and scales equally along all axes, with 1 percent of
	## tolerance. `Flat` is also the answer for numbers that are not finite or too large.
	to_place : Space.Mat -> Try(Space.Place, [Mirrored, Uneven, Flat])
	to_place = |m| {
		along = (m.a0 * m.a0 + m.b0 * m.b0 + m.c0 * m.c0).sqrt()
		up = (m.a1 * m.a1 + m.b1 * m.b1 + m.c1 * m.c1).sqrt()
		out = (m.a2 * m.a2 + m.b2 * m.b2 + m.c2 * m.c2).sqrt()
		s = (along + up + out) / 3
		is_far = !(m.a3.abs() < huge and m.b3.abs() < huge and m.c3.abs() < huge)
		if is_far or !(along > tiny and up > tiny and out > tiny and s < huge) {
			return Err(Flat)
		}
		is_off = |size| (size - s).abs() > s * 0.01
		is_skew = |dot| dot.abs() > s * s * 0.01
		if is_off(along) or is_off(up) or is_off(out) or is_skew(m.a0 * m.a1 + m.b0 * m.b1 + m.c0 * m.c1) or is_skew(m.a0 * m.a2 + m.b0 * m.b2 + m.c0 * m.c2) or is_skew(m.a1 * m.a2 + m.b1 * m.b2 + m.c1 * m.c2) {
			return Err(Uneven)
		}
		if Space.determinant(m) < 0 {
			return Err(Mirrored)
		}
		q = turn_of(m, 1 / along, 1 / up, 1 / out)
		Ok({ x: m.a3, y: m.b3, z: m.c3, qx: q.x, qy: q.y, qz: q.z, qw: q.w, s })
	}

	## `b` first, then `a`.
	compose : Space.Place, Space.Place -> Space.Place
	compose = |a, b| {
		at = Space.apply(a, { x: b.x, y: b.y, z: b.z })
		{
			x: at.x,
			y: at.y,
			z: at.z,
			qx: a.qw * b.qx + a.qx * b.qw + a.qy * b.qz - a.qz * b.qy,
			qy: a.qw * b.qy - a.qx * b.qz + a.qy * b.qw + a.qz * b.qx,
			qz: a.qw * b.qz + a.qx * b.qy - a.qy * b.qx + a.qz * b.qw,
			qw: a.qw * b.qw - a.qx * b.qx - a.qy * b.qy - a.qz * b.qz,
			s: a.s * b.s,
		}
	}

	apply : Space.Place, Space.Vec -> Space.Vec
	apply = |a, p| {
		tx = 2 * (a.qy * p.z - a.qz * p.y)
		ty = 2 * (a.qz * p.x - a.qx * p.z)
		tz = 2 * (a.qx * p.y - a.qy * p.x)
		{
			x: a.x + a.s * (p.x + a.qw * tx + a.qy * tz - a.qz * ty),
			y: a.y + a.s * (p.y + a.qw * ty + a.qz * tx - a.qx * tz),
			z: a.z + a.s * (p.z + a.qw * tz + a.qx * ty - a.qy * tx),
		}
	}

	inverse : Space.Place -> Space.Place
	inverse = |p| {
		undo = { ..Space.here, qx: 0 - p.qx, qy: 0 - p.qy, qz: 0 - p.qz, qw: p.qw, s: 1 / p.s }
		Space.compose(undo, { ..Space.here, x: 0 - p.x, y: 0 - p.y, z: 0 - p.z })
	}

	## Length 1, or no rotation for a length of 0.
	unit : Space.Turn -> Space.Turn
	unit = |q| {
		size = (q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w).sqrt()
		if (size > tiny and size < huge) { x: q.x / size, y: q.y / size, z: q.z / size, w: q.w / size } else { x: 0, y: 0, z: 0, w: 1 }
	}

	## The rotation at the part `t` of the way from `a` to `b`, the short way at an even speed.
	## Halving the way five times leaves an angle below 6 degrees, where the straight line between
	## the numbers is within 0.00004 of the arc.
	between : Space.Turn, Space.Turn, F64 -> Space.Turn
	between = |a, b, t| {
		dot = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w
		near = if (dot < 0) { x: 0 - b.x, y: 0 - b.y, z: 0 - b.z, w: 0 - b.w } else b
		halves(a, near, t, 5)
	}

	distance : Space.Vec, Space.Vec -> F64
	distance = |a, b| length_of({ x: a.x - b.x, y: a.y - b.y, z: a.z - b.z })

	length : Space.Vec -> F64
	length = |v| length_of(v)
}

tiny : F64
tiny = 0.000000000001

huge : F64
huge = 1000000000000

length_of : Space.Vec -> F64
length_of = |v| (v.x * v.x + v.y * v.y + v.z * v.z).sqrt()

halves : Space.Turn, Space.Turn, F64, U64 -> Space.Turn
halves = |a, b, t, left|
	if left == 0 {
		mix(a, b, t)
	} else {
		middle = mix(a, b, 0.5)
		if (t < 0.5) halves(a, middle, 2 * t, left - 1) else halves(middle, b, 2 * t - 1, left - 1)
	}

mix : Space.Turn, Space.Turn, F64 -> Space.Turn
mix = |a, b, t| {
	u = 1 - t
	Space.unit({ x: a.x * u + b.x * t, y: a.y * u + b.y * t, z: a.z * u + b.z * t, w: a.w * u + b.w * t })
}

# The rotation of a matrix, with the factors that give its columns length 1. The largest of the
# four numbers comes from the diagonal, so no root of a small number divides.
turn_of : Space.Mat, F64, F64, F64 -> Space.Turn
turn_of = |m, i, j, k| {
	(xx, yy, zz) = (m.a0 * i, m.b1 * j, m.c2 * k)
	(xy, yx) = (m.a1 * j, m.b0 * i)
	(xz, zx) = (m.a2 * k, m.c0 * i)
	(yz, zy) = (m.b2 * k, m.c1 * j)
	root = |n| 2 * n.max(0).sqrt()
	q = if xx + yy + zz > 0 {
		r = root(1 + xx + yy + zz)
		{ w: r / 4, x: (zy - yz) / r, y: (xz - zx) / r, z: (yx - xy) / r }
	} else if xx >= yy and xx >= zz {
		r = root(1 + xx - yy - zz)
		{ w: (zy - yz) / r, x: r / 4, y: (xy + yx) / r, z: (xz + zx) / r }
	} else if yy >= zz {
		r = root(1 + yy - xx - zz)
		{ w: (xz - zx) / r, x: (xy + yx) / r, y: r / 4, z: (yz + zy) / r }
	} else {
		r = root(1 + zz - xx - yy)
		{ w: (yx - xy) / r, x: (xz + zx) / r, y: (yz + zy) / r, z: r / 4 }
	}
	Space.unit(q)
}

# Tests.

close : F64, F64 -> Bool
close = |a, b| (a - b).abs() < 0.0000001

close_vec : Space.Vec, Space.Vec -> Bool
close_vec = |a, b| close(a.x, b.x) and close(a.y, b.y) and close(a.z, b.z)

test_turns : List(Space.Turn)
test_turns = [{ x: 0, y: 0, z: 0, w: 1 }, { x: 1, y: 0.1, z: 0.2, w: -0.1 }, { x: 0.1, y: 1, z: 0.3, w: 0.05 }, { x: 0.2, y: -0.1, z: 1, w: 0 }, { x: 0.5, y: 0.5, z: -0.5, w: 0.5 }].map(Space.unit)

test_point : Space.Vec
test_point = { x: 1, y: -2, z: 3 }

# A place and its matrix move a point in the same way, and the matrix gives the place back.
expect test_turns.all(
	|q| {
		p = { x: 4, y: 5, z: -6, qx: q.x, qy: q.y, qz: q.z, qw: q.w, s: 2.5 }
		m = Space.of_place(p)
		back = Space.to_place(m) ?? Space.here
		close_vec(Space.point(m, test_point), Space.apply(p, test_point))
			and close_vec(Space.apply(back, test_point), Space.apply(p, test_point))
			and close_vec(Space.apply(Space.inverse(p), Space.apply(p, test_point)), test_point)
	},
)

# Two places one after the other are the product of the matrices.
expect {
	at = |i| {
		q = test_turns.get(i) ?? { x: 0, y: 0, z: 0, w: 1 }
		{ x: 1, y: 2, z: i.to_f64(), qx: q.x, qy: q.y, qz: q.z, qw: q.w, s: 0.5 }
	}
	(a, b) = (at(1), at(3))
	close_vec(Space.apply(Space.compose(a, b), test_point), Space.point(Space.times(Space.of_place(a), Space.of_place(b)), test_point))
}

expect {
	scaled = |x, y, z| Space.to_place(Space.of_parts({ x: 0, y: 0, z: 0 }, { x: 0, y: 0, z: 0, w: 1 }, { x, y, z })).map_ok(|p| p.s)
	scaled(2, 2, 2) == Ok(2) and scaled(1, 1, 1.1) == Err(Uneven) and scaled(1, 1, -1) == Err(Mirrored) and scaled(1, 0, 1) == Err(Flat) and scaled(1, F64.nan, 1) == Err(Flat)
}

# A normal stays at a right angle to its surface under a mirror and different scales.
expect {
	m = Space.of_parts({ x: 9, y: 9, z: 9 }, test_turns.get(1) ?? { x: 0, y: 0, z: 0, w: 1 }, { x: 1, y: -3, z: 2 })
	flat = { ..m, a3: 0, b3: 0, c3: 0 }
	n = Space.point(Space.for_normals(m), { x: 1, y: 1, z: 0 })
	side = Space.point(flat, { x: 1, y: -1, z: 0.5 })
	out = Space.point(flat, { x: 1, y: 1, z: 0 })
	close(n.x * side.x + n.y * side.y + n.z * side.z, 0) and n.x * out.x + n.y * out.y + n.z * out.z > 0
}

# A quarter turn at even speed: a third of the way is 30 degrees, also from the far side.
expect {
	start = { x: 0, y: 0, z: 0, w: 1 }
	end = Space.unit({ x: 0, y: 0, z: 1, w: 1 })
	near = |q, z, w| (q.z - z).abs() < 0.0001 and (q.w - w).abs() < 0.0001
	near(Space.between(start, end, 1 / 3), 0.258819, 0.965926)
		and near(Space.between(start, { x: 0, y: 0, z: 0 - end.z, w: 0 - end.w }, 1 / 3), 0.258819, 0.965926)
		and near(Space.between(start, end, 1), 0.707107, 0.707107)
}
