import math.Pose
import math.Quat
import math.Vec3
import phys.Phys

## How deep a body is inside a part of a rig. A body that can move away is pushed out in the same
## step, so a body that stays deep is held by something else.
Jam :: [].{

	## An estimate that is never above the true depth: the deepest of some balls inside the body.
	## 0 or less when they do not touch. Shapes with no sizes here, such as `Mesh`, give 0.
	depth : Phys.Shape, Phys.Pose, Phys.Shape, Phys.Pose -> F32
	depth = |part, part_at, body, body_at| {
		at = Pose.relative(Pose.of_flat(part_at), Pose.of_flat(body_at))
		ball = |p, r| r - distance(part, Vec3.add(at.pos, Quat.rotate(p, at.rot)))
		match body {
			Sphere({ r }) => ball(Vec3.zero, r)
			Capsule({ r, half }) => {
				along = |k| ball({ x: 0, y: k * half, z: 0 }, r)
				along(0).max(along(-1)).max(along(1)).max(along(-0.5)).max(along(0.5))
			}
			Box({ hx, hy, hz }) => {
				# The balls at the corners and in the middle. Written out, because a list would
				# allocate in each step.
				r = hx.min(hy).min(hz)
				(x, y, z) = (hx - r, hy - r, hz - r)
				edge = |cx, cy| ball({ x: cx, y: cy, z }, r).max(ball({ x: cx, y: cy, z: -z }, r))
				ball(Vec3.zero, r).max(edge(x, y)).max(edge(x, -y)).max(edge(-x, y)).max(edge(-x, -y))
			}
			_ => 0
		}
	}

	## How deep a point of the world is inside a body. Below 0 outside.
	inside : Phys.Shape, Phys.Pose, Vec3.Vec3 -> F32
	inside = |body, body_at, point| -distance(body, local(body_at, point))

	## The way out of a part for a body at `body_at`, a unit vector of the world. Zero for a part
	## with no sizes here.
	away : Phys.Shape, Phys.Pose, Phys.Pose -> Vec3.Vec3
	away = |part, part_at, body_at| {
		p = local(part_at, { x: body_at.x, y: body_at.y, z: body_at.z })
		out = match part {
			Sphere(_) => p
			Capsule({ half, .. }) => { ..p, y: p.y - p.y.min(half).max(-half) }
			Box({ hx, hy, hz }) => {
				beyond = |v, h| v - v.min(h).max(-h)
				outside = { x: beyond(p.x, hx), y: beyond(p.y, hy), z: beyond(p.z, hz) }
				if outside != Vec3.zero {
					outside
				} else {
					# The middle of the body is in the part: out through the nearest face.
					(x, y, z) = (p.x.abs() - hx, p.y.abs() - hy, p.z.abs() - hz)
					side = |v| if (v < 0) -1 else 1
					if (x >= y and x >= z) { x: side(p.x), y: 0, z: 0 } else if (y >= z) { x: 0, y: side(p.y), z: 0 } else { x: 0, y: 0, z: side(p.z) }
				}
			}
			_ => Vec3.zero
		}
		Vec3.normalize(Quat.rotate(out, Pose.of_flat(part_at).rot))
	}
}

local : Phys.Pose, Vec3.Vec3 -> Vec3.Vec3
local = |at, point| Pose.relative(Pose.of_flat(at), { pos: point, rot: Quat.identity }).pos

# From a point to the surface of a shape at the origin, below 0 inside.
distance : Phys.Shape, Vec3.Vec3 -> F32
distance = |shape, p| match shape {
	Sphere({ r }) => Vec3.length(p) - r
	Capsule({ r, half }) => Vec3.length({ ..p, y: p.y - p.y.min(half).max(-half) }) - r
	Box({ hx, hy, hz }) => {
		(x, y, z) = (p.x.abs() - hx, p.y.abs() - hy, p.z.abs() - hz)
		outside = Vec3.length({ x: x.max(0), y: y.max(0), z: z.max(0) })
		outside + x.max(y).max(z).min(0)
	}
	_ => 1000000
}

# ------------------------------------------------------------ tests

spot : F32, F32, F32 -> Phys.Pose
spot = |x, y, z| { ..Phys.identity, x, y, z }

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.0001

door : Phys.Shape
door = Box({ hx: 1, hy: 1, hz: 0.1 })

# Each shape against the front of a door, 0.1 deep, and 0.1 away from it.
expect [(Sphere({ r: 0.5 }), 0.5), (Capsule({ r: 0.4, half: 0.6 }), 0.4), (Box({ hx: 0.3, hy: 0.6, hz: 0.5 }), 0.5)].all(
	|(shape, reach)| near(Jam.depth(door, spot(5, 0, 0), shape, spot(5, 0, reach)), 0.1) and near(Jam.depth(door, spot(5, 0, 0), shape, spot(5, 0, reach + 0.2)), -0.1),
)

# The turn of the part and that of the body count: a door on its side, and a lying capsule.
expect {
	quarter = { ..Phys.identity, qy: 0.70710677, qw: 0.70710677 }
	lying = { ..spot(0, 0, 1), qx: 0.70710677, qw: 0.70710677 }
	near(Jam.depth(door, quarter, Sphere({ r: 0.5 }), spot(0.5, 0, 0)), 0.1) and near(Jam.depth(door, Phys.identity, Capsule({ r: 0.4, half: 0.6 }), lying), 0.1)
}

# The edge of a long box, a ball of the part and a capsule of the part.
expect near(Jam.depth(Sphere({ r: 1 }), Phys.identity, Box({ hx: 3, hy: 0.2, hz: 0.2 }), spot(3.8, 0, 0)), 0.2)
	and near(Jam.depth(Capsule({ r: 0.5, half: 2 }), Phys.identity, Sphere({ r: 0.5 }), spot(0.9, 1.5, 0)), 0.1)
	and Jam.depth(door, Phys.identity, Hull(0), Phys.identity) == 0
	and near(Jam.depth(door, Phys.identity, Sphere({ r: 0.5 }), Phys.identity), 0.6)

# The point 0.1 behind the front of a turned crate, and one before it.
expect {
	turned = { ..spot(3, 0, 0), qy: 0.70710677, qw: 0.70710677 }
	crate = Box({ hx: 0.5, hy: 1, hz: 2 })
	near(Jam.inside(crate, turned, { x: 4.9, y: 0, z: 0 }), 0.1) and near(Jam.inside(crate, turned, { x: 5.1, y: 0, z: 0 }), -0.1)
}

same : Vec3.Vec3, Vec3.Vec3 -> Bool
same = |a, b| Vec3.length(Vec3.sub(a, b)) < 0.0001

# Out of a door to the side of the body, at its edge aslant, and from inside by the nearest face.
# A door that is turned gives a way that is turned.
expect {
	way = |at, x, y, z| Jam.away(door, at, spot(x, y, z))
	turned = { ..Phys.identity, qy: 0.70710677, qw: 0.70710677 }
	same(way(Phys.identity, 0.5, 0.5, 2), { x: 0, y: 0, z: 1 }) and same(way(Phys.identity, 0.5, 0.5, -0.01), { x: 0, y: 0, z: -1 })
		and same(way(Phys.identity, 2, 2, 0), { x: 0.70710677, y: 0.70710677, z: 0 }) and same(way(turned, 2, 0, 0), { x: 1, y: 0, z: 0 })
		and same(way(Phys.identity, -0.99, 0, 0), { x: -1, y: 0, z: 0 }) and same(way(Phys.identity, 0, 0.99, 0), { x: 0, y: 1, z: 0 })
}

expect same(Jam.away(Sphere({ r: 1 }), spot(1, 0, 0), spot(1, 3, 0)), { x: 0, y: 1, z: 0 })
	and same(Jam.away(Capsule({ r: 1, half: 2 }), Phys.identity, spot(0.5, 1.5, 0)), { x: 1, y: 0, z: 0 })
	and same(Jam.away(Hull(0), Phys.identity, spot(1, 0, 0)), Vec3.zero)
