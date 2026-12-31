## Exact tests on points with integer coordinates, up to 65,536 in each direction.
Exact :: [].{
	Point : { x : I64, z : I64 }

	## Twice the area of a b p: above 0 when p lies to the left of the line from a to b.
	cross : Exact.Point, Exact.Point, Exact.Point -> I64
	cross = |a, b, p| (b.x - a.x) * (p.z - a.z) - (b.z - a.z) * (p.x - a.x)

	less : Exact.Point, Exact.Point -> Bool
	less = |a, b| a.x < b.x or (a.x == b.x and a.z < b.z)

	square : Exact.Point, Exact.Point -> I64
	square = |a, b| (a.x - b.x) * (a.x - b.x) + (a.z - b.z) * (a.z - b.z)

	## Whether the side b c of the triangle a b c has to turn into a d, where d lies across
	## b c. It has to when d is inside the circle of a b c. When d is on the circle, the side
	## stays or comes that has the least of the four points. So a set of points and fixed
	## sides has one triangulation only.
	turns : Exact.Point, Exact.Point, Exact.Point, Exact.Point -> Bool
	turns = |a, b, c, d| {
		ax = a.x - d.x
		az = a.z - d.z
		bx = b.x - d.x
		bz = b.z - d.z
		cx = c.x - d.x
		cz = c.z - d.z
		far = ax.abs().max(az.abs()).max(bx.abs()).max(bz.abs()).max(cx.abs()).max(cz.abs())
		p = bx * cz - cx * bz
		q = ax * cz - cx * az
		r = ax * bz - bx * az
		side = if far < 23000 {
			sign((ax * ax + az * az) * p - (bx * bx + bz * bz) * q + (cx * cx + cz * cz) * r)
		} else {
			big = (ax * ax + az * az).to_i128() * p.to_i128() - (bx * bx + bz * bz).to_i128() * q.to_i128() + (cx * cx + cz * cz).to_i128() * r.to_i128()
			if (big > 0) 1 else if (big < 0) -1 else 0
		}
		if side == 0 {
			outer = if (Exact.less(a, d)) a else d
			inner = if (Exact.less(b, c)) b else c
			Exact.less(outer, inner)
		} else {
			side > 0
		}
	}

	## Whether the line from a to b meets the unit square around p. The west and south sides of
	## the square belong to it, the east and north sides do not.
	meets : Exact.Point, Exact.Point, Exact.Point -> Bool
	meets = |a, b, p| {
		# In halves from the south west corner. The square is 2 by 2, and a and b have odd
		# coordinates, so they never lie on its border.
		ax = 2 * (a.x - p.x) + 1
		az = 2 * (a.z - p.z) + 1
		bx = 2 * (b.x - p.x) + 1
		bz = 2 * (b.z - p.z) + 1
		if ax.max(bx) < 0 or az.max(bz) < 0 or ax.min(bx) > 2 or az.min(bz) > 2 {
			False
		} else {
			# On which side of the line each corner lies.
			dx = bx - ax
			dz = bz - az
			sw = dz * ax - dx * az
			se = sw - 2 * dz
			nw = sw + 2 * dx
			ne = se + 2 * dx
			left = sw > 0 or se > 0 or nw > 0 or ne > 0
			right = sw < 0 or se < 0 or nw < 0 or ne < 0
			# A line that only touches the square touches a corner.
			(left and right) or sw == 0
		}
	}

	## The point of the grid next to the crossing of a b and c d.
	crossing : Exact.Point, Exact.Point, Exact.Point, Exact.Point -> Try(Exact.Point, [Apart])
	crossing = |a, b, c, d| {
		if a.x.max(b.x) < c.x.min(d.x) or c.x.max(d.x) < a.x.min(b.x) or a.z.max(b.z) < c.z.min(d.z) or c.z.max(d.z) < a.z.min(b.z) {
			return Err(Apart)
		}
		c1 = Exact.cross(a, b, c)
		c2 = Exact.cross(a, b, d)
		c3 = Exact.cross(c, d, a)
		c4 = Exact.cross(c, d, b)
		if (c1 == 0 and c2 == 0) or (c1 > 0 and c2 > 0) or (c1 < 0 and c2 < 0) or (c3 > 0 and c4 > 0) or (c3 < 0 and c4 < 0) {
			Err(Apart)
		} else {
			w = c1 - c2
			Ok({ x: c.x + rounded((d.x - c.x) * c1, w), z: c.z + rounded((d.z - c.z) * c1, w) })
		}
	}
}

sign : I64 -> I64
sign = |n| if (n > 0) 1 else if (n < 0) -1 else 0

# The integer next to n / d. A half goes up, as the squares of `meets` have it.
rounded : I64, I64 -> I64
rounded = |n, d| if (d < 0) floored(0 - 2 * n - d, 0 - 2 * d) else floored(2 * n + d, 2 * d)

floored : I64, I64 -> I64
floored = |n, d| {
	q = n // d
	if (q * d > n) q - 1 else q
}

expect Exact.crossing({ x: 0, z: 0 }, { x: 10, z: 10 }, { x: 0, z: 10 }, { x: 10, z: 0 }) == Ok({ x: 5, z: 5 })
expect Exact.crossing({ x: 0, z: 0 }, { x: 3, z: 1 }, { x: 1, z: -5 }, { x: 1, z: 5 }) == Ok({ x: 1, z: 0 })
expect Exact.meets({ x: 0, z: 0 }, { x: 4, z: 1 }, { x: 2, z: 1 })
expect !Exact.meets({ x: 0, z: 0 }, { x: 4, z: 1 }, { x: 1, z: 1 })
expect Exact.meets({ x: 0, z: 0 }, { x: 2, z: 2 }, { x: 1, z: 1 }) and !Exact.meets({ x: 0, z: 0 }, { x: 2, z: 2 }, { x: 1, z: 0 })
