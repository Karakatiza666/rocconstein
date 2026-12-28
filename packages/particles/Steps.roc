## One step of a population, as functions of one particle: the source of the kernels (`StepsGpu`)
## and of their CPU form. The inputs are buffers with a method `at`.
Steps :: [].{

	## `life`: seconds left, 0 or less for a dead one. `look`: the style in the low 8 bits, then
	## the whole life in milliseconds.
	Particle := { x : F32, y : F32, z : F32, life : F32, vx : F32, vy : F32, vz : F32, look : U32 }

	## A ball that particles bounce off, with its velocity.
	Mirror := { x : F32, y : F32, z : F32, r : F32, vx : F32, vy : F32, vz : F32 }

	## The part of a style that moves a particle.
	Class := { gravity : F32, drag : F32, bounce : F32 }

	## `walls`: whether `low` and `high` hold the particles. The grid of contacts starts at
	## `low` and has `cols` by `rows` square cells. `kick`: the speed that a push of 1 gives.
	Params := {
		dt : F32,
		gx : F32,
		gy : F32,
		gz : F32,
		radius : F32,
		walls : Bool,
		low_x : F32,
		low_y : F32,
		low_z : F32,
		high_x : F32,
		high_y : F32,
		high_z : F32,
		mirrors : U32,
		kick : F32,
		cell : F32,
		cols : U32,
		rows : U32,
	}

	## Gravity and drag, the move, then the mirrors and the walls.
	step : U32, { params : q, params_classes : c, particles : p, mirrors : m } -> Steps.Particle
		where [q.at : q, U32 -> Steps.Params, c.at : c, U32 -> Steps.Class, p.at : p, U32 -> Steps.Particle, m.at : m, U32 -> Steps.Mirror]
	step = |i, b| {
		k = b.params.at(0)
		p = b.particles.at(i)
		if p.life <= 0 {
			p
		} else {
			class = b.params_classes.at(p.look.bitwise_and(15))
			slow = 1 - class.drag * k.dt
			damp = if (slow > 0) slow else 0
			pull = class.gravity * k.dt
			vx = (p.vx + k.gx * pull) * damp
			vy = (p.vy + k.gy * pull) * damp
			vz = (p.vz + k.gz * pull) * damp
			var $b = { x: p.x + vx * k.dt, y: p.y + vy * k.dt, z: p.z + vz * k.dt, vx, vy, vz }
			for j in 0.U32..<k.mirrors {
				$b = meet($b, b.mirrors.at(j), k.radius, class.bounce)
			}
			if k.walls {
				x = wall($b.x, $b.vx, k.low_x + k.radius, k.high_x - k.radius, class.bounce)
				y = wall($b.y, $b.vy, k.low_y + k.radius, k.high_y - k.radius, class.bounce)
				z = wall($b.z, $b.vz, k.low_z + k.radius, k.high_z - k.radius, class.bounce)
				$b = { x: x.at, y: y.at, z: z.at, vx: x.speed, vy: y.speed, vz: z.speed }
			}
			{ x: $b.x, y: $b.y, z: $b.z, life: p.life - k.dt, vx: $b.vx, vy: $b.vy, vz: $b.vz, look: p.look }
		}
	}

	## The grid cell of a particle, 0xFFFF_FFFF for a dead one.
	keys : U32, { params : q, particles : p } -> U32
		where [q.at : q, U32 -> Steps.Params, p.at : p, U32 -> Steps.Particle]
	keys = |i, b| {
		k = b.params.at(0)
		p = b.particles.at(i)
		if p.life <= 0 {
			0xFFFF_FFFF
		} else {
			index_of(p.y - k.low_y, k.cell, k.rows) * k.cols + index_of(p.x - k.low_x, k.cell, k.cols)
		}
	}

	## Pushes a particle off the ones that overlap it in the plane of x and y, from the 3 by 3
	## cells around it and at most 32 of each. Each of a pair takes half of the overlap.
	push : U32, { params : q, particles : p, sorted : l, starts : s } -> Steps.Particle
		where [q.at : q, U32 -> Steps.Params, p.at : p, U32 -> Steps.Particle, l.at : l, U32 -> U32, s.at : s, U32 -> U32]
	push = |i, b| {
		k = b.params.at(0)
		p = b.particles.at(i)
		if p.life <= 0 {
			p
		} else {
			cx = index_of(p.x - k.low_x, k.cell, k.cols)
			cy = index_of(p.y - k.low_y, k.cell, k.rows)
			near = 2 * k.radius
			var $sum = { x: 0.F32, y: 0.F32 }
			for y in cy.max(1).minus_wrap(1)..<(cy + 2).min(k.rows) {
				for x in cx.max(1).minus_wrap(1)..<(cx + 2).min(k.cols) {
					cell = y * k.cols + x
					first = b.starts.at(cell)
					for n in first..<b.starts.at(cell + 1).min(first + 32) {
						j = b.sorted.at(n)
						if j != i {
							o = b.particles.at(j)
							$sum = part($sum, p.x - o.x, p.y - o.y, near, i < j)
						}
					}
				}
			}
			{ x: p.x + $sum.x, y: p.y + $sum.y, z: p.z, life: p.life, vx: p.vx + $sum.x * k.kick, vy: p.vy + $sum.y * k.kick, vz: p.vz, look: p.look }
		}
	}
}

# A squared length up to this counts as 0. It is a normal F32, so a GPU that flushes denormal
# numbers to 0 takes the same branch and does not divide by 0.
tiny : F32
tiny = 1.0e-30

Moving : { x : F32, y : F32, z : F32, vx : F32, vy : F32, vz : F32 }

# One mirror against one particle. A particle in the middle of a mirror leaves it toward -y.
meet : Moving, Steps.Mirror, F32, F32 -> Moving
meet = |p, m, radius, bounce| {
	dx = p.x - m.x
	dy = p.y - m.y
	dz = p.z - m.z
	reach = m.r + radius
	d2 = dx * dx + dy * dy + dz * dz
	if d2 < reach * reach {
		d = d2.sqrt()
		apart = d2 > tiny
		nx = if (apart) dx / d else 0
		ny = if (apart) dy / d else -1
		nz = if (apart) dz / d else 0
		into = (p.vx - m.vx) * nx + (p.vy - m.vy) * ny + (p.vz - m.vz) * nz
		change = if (into < 0) (1 + bounce) * into else 0
		{ x: m.x + nx * reach, y: m.y + ny * reach, z: m.z + nz * reach, vx: p.vx - change * nx, vy: p.vy - change * ny, vz: p.vz - change * nz }
	} else {
		p
	}
}

# A position and speed kept between two walls.
wall : F32, F32, F32, F32, F32 -> { at : F32, speed : F32 }
wall = |x, v, low, high, bounce|
	if x < low {
		{ at: low, speed: v.abs() * bounce }
	} else if x > high {
		{ at: high, speed: -(v.abs() * bounce) }
	} else {
		{ at: x, speed: v }
	}

# The column or row of a distance from the corner, in 0 to count - 1.
index_of : F32, F32, U32 -> U32
index_of = |v, cell, count| {
	q = v / cell
	last = count.minus_wrap(1)
	if q <= 0 {
		0
	} else if q >= last.to_f32() {
		last
	} else {
		q.to_u32_wrap()
	}
}

# The sum of the pushes with that of one more neighbour, which is at -(dx, dy). Of two on one
# point, the `lower` one goes left.
part : { x : F32, y : F32 }, F32, F32, F32, Bool -> { x : F32, y : F32 }
part = |sum, dx, dy, near, lower| {
	d2 = dx * dx + dy * dy
	if d2 < near * near {
		d = d2.sqrt()
		apart = d2 > tiny
		nx = if (apart) dx / d else if (lower) -1 else 1
		ny = if (apart) dy / d else 0
		half = (near - d) * 0.5
		{ x: sum.x + nx * half, y: sum.y + ny * half }
	} else {
		sum
	}
}
