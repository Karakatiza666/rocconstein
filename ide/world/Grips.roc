import dvui.Dvui
import math.Camera
import math.Math
import math.Vec3
import Eye

## The handles of the selected item: three arrows, a square for the ground and a ring for the turn.
## They have the same size on the screen at each distance. The arrows go along the axes of the
## owner, because then each one changes one number of the text.
##
## A handle that is not free is grey: the text has no number for it.
Grips := {
	at : Vec3.Vec3,
	x : Axis,
	y : Axis,
	z : Axis,
	ring : [NoRing, Ring(Axis)],
	camera : Camera.Camera,
	size : Eye.Size,
}.{

	Axis : { way : Vec3.Vec3, is_free : Bool }

	Grip : [X, Y, Z, Ground, Turn]

	Point : { x : F32, y : F32 }

	Ray : { origin : Vec3.Vec3, dir : Vec3.Vec3 }

	## The handle under the pointer.
	hit : Grips, Point -> Try(Grip, [NoGrip])
	hit = |g, p| {
		near = |line, room| match line {
			Ok(points) => distance(points, p) < room
			Err(Behind) => False
		}
		# The square is behind the arrows, and the ring is outside of them.
		if near(arrow(g, g.x), 8) {
			Ok(X)
		} else if near(arrow(g, g.y), 8) {
			Ok(Y)
		} else if near(arrow(g, g.z), 8) {
			Ok(Z)
		} else if ground(g).map_ok(|corners| is_inside(corners, p)) ?? False {
			Ok(Ground)
		} else {
			match g.ring {
				Ring(axis) if near(ring(g, axis), 6) => Ok(Turn)
				_ => Err(NoGrip)
			}
		}
	}

	is_free : Grips, Grip -> Bool
	is_free = |g, grip|
		match grip {
			X => g.x.is_free
			Y => g.y.is_free
			Z => g.z.is_free
			Ground => g.x.is_free or g.z.is_free
			Turn =>
				match g.ring {
					Ring(axis) => axis.is_free
					NoRing => False
				}
		}

	ray : Grips, Point -> Try(Ray, [NoView])
	ray = |g, p| Camera.viewport(g.camera, g.size).map_ok(|v| Camera.unproject(v, p))

	## How far along each axis of the owner the pointer is, for the handle that it holds. For the
	## ring it is the angle, in `y`.
	reach : Grips, Grip, Point -> Try(Vec3.Vec3, [NoReach])
	reach = |g, grip, p| {
		r = ray(g, p).map_err(|_| NoReach)?
		along = |axis| on_line(r, g.at, axis.way)
		match grip {
			X => Ok({ x: along(g.x)?, y: 0, z: 0 })
			Y => Ok({ x: 0, y: along(g.y)?, z: 0 })
			Z => Ok({ x: 0, y: 0, z: along(g.z)? })
			Ground => {
				to = Vec3.sub(on_plane(r, g.at, g.y.way)?, g.at)
				Ok({ x: Vec3.dot(to, g.x.way), y: 0, z: Vec3.dot(to, g.z.way) })
			}
			Turn =>
				match g.ring {
					Ring(axis) => {
						to = Vec3.sub(on_plane(r, g.at, axis.way)?, g.at)
						(u, v) = across(axis.way)
						Ok({ x: 0, y: Math.atan2({ x: Vec3.dot(to, u), y: Vec3.dot(to, v) }), z: 0 })
					}
					NoRing => Err(NoReach)
				}
		}
	}

	## The lines of the handles. `held`: the one that the pointer holds or is over.
	shapes : Grips, [Held(Grip), None] -> List(Dvui.Shape)
	shapes = |g, held| {
		colour = |grip, own| if (!is_free(g, grip)) grey else if (held == Held(grip)) Rgb(255, 214, 64) else own
		width = |grip| if (held == Held(grip)) 4 else 2.5
		line = |points, grip, own|
			match points {
				Ok(list) => [Polyline({ points: list.map(wide), width: width(grip), color: colour(grip, own) })]
				Err(Behind) => []
			}
		head = |points, grip, own|
			match points {
				Ok([_, tip]) => [Circle({ x: tip.x.to_f64(), y: tip.y.to_f64(), r: 5, fill: colour(grip, own) })]
				_ => []
			}
		square = match ground(g) {
			Ok(corners) => [Polygon({ points: corners.map(wide), fill: if (!is_free(g, Ground)) Rgba(150, 150, 150, 70) else if (held == Held(Ground)) Rgba(255, 214, 64, 170) else Rgba(80, 200, 120, 110) })]
			Err(Behind) => []
		}
		circle = match g.ring {
			Ring(axis) => line(ring(g, axis), Turn, Rgb(90, 190, 255))
			NoRing => []
		}
		arrows = [(g.x, X, Rgb(226, 60, 60)), (g.y, Y, Rgb(70, 170, 60)), (g.z, Z, Rgb(60, 100, 230))]
		square.concat(circle).concat(arrows.join_map(|(axis, grip, own)| line(arrow(g, axis), grip, own).concat(head(arrow(g, axis), grip, own))))
	}
}

grey = Rgb(150, 150, 150)

wide : Grips.Point -> (F64, F64)
wide = |p| (tenths(p.x), tenths(p.y))

# Few digits: the shapes go to the host as text.
tenths : F32 -> F64
tenths = |v| (v * 10).to_i32_wrap().to_f64() / 10

# The length of an arrow in the world: 80 pixels.
length : Grips -> F32
length = |g| 80 * Eye.pixel_size(Vec3.length(Vec3.sub(g.at, g.camera.eye)), g.size)

project : Grips, Vec3.Vec3 -> Try(Grips.Point, [Behind])
project = |g, p|
	match Camera.project(g.camera, p, g.size) {
		Screen(s) => Ok({ x: s.x, y: s.y })
		Behind => Err(Behind)
	}

projected : Grips, List(Vec3.Vec3) -> Try(List(Grips.Point), [Behind])
projected = |g, points| points.fold(Ok([]), |so_far, p| Ok(so_far?.append(project(g, p)?)))

arrow : Grips, Grips.Axis -> Try(List(Grips.Point), [Behind])
arrow = |g, axis| projected(g, [g.at, Vec3.add(g.at, Vec3.scale(axis.way, length(g)))])

ground : Grips -> Try(List(Grips.Point), [Behind])
ground = |g| {
	(near, far) = (0.25 * length(g), 0.55 * length(g))
	corner = |a, b| Vec3.add(g.at, Vec3.add(Vec3.scale(g.x.way, a), Vec3.scale(g.z.way, b)))
	projected(g, [corner(near, near), corner(far, near), corner(far, far), corner(near, far)])
}

ring : Grips, Grips.Axis -> Try(List(Grips.Point), [Behind])
ring = |g, axis| {
	r = 1.2 * length(g)
	(u, v) = across(axis.way)
	steps = List.repeat({}, 33).map_with_index(|_, i| i.to_f32() * 0.19634954)
	projected(g, steps.map(|a| Vec3.add(g.at, Vec3.add(Vec3.scale(u, r * Math.cos(a)), Vec3.scale(v, r * Math.sin(a))))))
}

# Two directions across `way`, so that a growing angle turns from the first to the second.
across : Vec3.Vec3 -> (Vec3.Vec3, Vec3.Vec3)
across = |way| {
	helper = if (way.y.abs() > 0.9) { x: 1, y: 0, z: 0 } else { x: 0, y: 1, z: 0 }
	u = Vec3.normalize(Vec3.cross(helper, way))
	(u, Vec3.cross(way, u))
}

# The place on the line through `at` that is next to the ray.
on_line : Grips.Ray, Vec3.Vec3, Vec3.Vec3 -> Try(F32, [NoReach])
on_line = |r, at, way| {
	b = Vec3.dot(way, r.dir)
	d = 1 - b * b
	# The pointer looks along the line.
	if d < 0.001 {
		Err(NoReach)
	} else {
		to = Vec3.sub(r.origin, at)
		Ok((Vec3.dot(to, way) - b * Vec3.dot(to, r.dir)) / d)
	}
}

on_plane : Grips.Ray, Vec3.Vec3, Vec3.Vec3 -> Try(Vec3.Vec3, [NoReach])
on_plane = |r, at, up| {
	fall = Vec3.dot(r.dir, up)
	t = Vec3.dot(Vec3.sub(at, r.origin), up) / fall
	# Near the horizon a pixel is a very long way.
	if (fall.abs() < 0.02 or t < 0) Err(NoReach) else Ok(Vec3.add(r.origin, Vec3.scale(r.dir, t)))
}

# From a point to a line of points, in pixels.
distance : List(Grips.Point), Grips.Point -> F32
distance = |points, p|
	List.map2(points, points.drop_first(1), |a, b| (a, b)).fold(
		1000000,
		|best, (a, b)| {
			(dx, dy) = (b.x - a.x, b.y - a.y)
			square = dx * dx + dy * dy
			t = if (square == 0) 0 else (((p.x - a.x) * dx + (p.y - a.y) * dy) / square).max(0).min(1)
			(ex, ey) = (a.x + t * dx - p.x, a.y + t * dy - p.y)
			best.min(Math.sqrt(ex * ex + ey * ey))
		},
	)

is_inside : List(Grips.Point), Grips.Point -> Bool
is_inside = |corners, p| {
	sides = List.map2(corners, corners.drop_first(1).concat(corners.take_first(1)), |a, b| (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x))
	sides.all(|s| s > 0) or sides.all(|s| s < 0)
}

free : F32, F32, F32 -> Grips.Axis
free = |x, y, z| { way: { x, y, z }, is_free: True }

grips : Grips
grips = { at: { x: 1, y: 2, z: 3 }, x: free(1, 0, 0), y: free(0, 1, 0), z: free(0, 0, 1), ring: Ring(free(0, 1, 0)), camera: Camera.look_at({ x: -4, y: 9, z: -10 }, { x: 0, y: 0, z: 0 }), size: { width: 800, height: 600 } }

at_world : Vec3.Vec3 -> Grips.Point
at_world = |p| project(grips, Vec3.add(grips.at, p)) ?? { x: -1, y: -1 }

end_of : F32, F32, F32 -> Grips.Point
end_of = |x, y, z| at_world(Vec3.scale({ x, y, z }, length(grips)))

# Each handle is under its own points, and nothing is under a place beside them.
expect [end_of(0.9, 0, 0), end_of(0, 0.9, 0), end_of(0, 0, 0.9), end_of(0.4, 0, 0.4), end_of(1.2, 0, 0)].map(|p| grips.hit(p)) == [Ok(X), Ok(Y), Ok(Z), Ok(Ground), Ok(Turn)]
expect grips.hit(end_of(-0.6, 0, -0.6)) == Err(NoGrip) and { ..grips, ring: NoRing }.hit(end_of(1.2, 0, 0)) == Err(NoGrip)

is_near : Try(Vec3.Vec3, [NoReach]), Vec3.Vec3 -> Bool
is_near = |got, want| got.map_ok(|v| Vec3.length(Vec3.sub(v, want)) < 0.01) ?? False

# The reach is the place in the world under the pointer.
expect is_near(grips.reach(X, at_world({ x: 2, y: 0, z: 0 })), { x: 2, y: 0, z: 0 })
expect is_near(grips.reach(Y, at_world({ x: 0, y: -1.5, z: 0 })), { x: 0, y: -1.5, z: 0 })
expect is_near(grips.reach(Z, at_world({ x: 0, y: 0, z: 3 })), { x: 0, y: 0, z: 3 })
expect is_near(grips.reach(Ground, at_world({ x: 2, y: 0, z: -1 })), { x: 2, y: 0, z: -1 })
# A quarter turn about y from +z to +x is a quarter more.
expect {
	angle = |x, z| grips.reach(Turn, at_world({ x, y: 0, z })).map_ok(|v| v.y) ?? 100
	(angle(1, 0) - angle(0, 1) - 1.5707964).abs() < 0.01 or (angle(1, 0) - angle(0, 1) + 4.712389).abs() < 0.01
}
# An arrow that points at the eye cannot be dragged.
expect { ..grips, x: free(0.6681531, -0.519675, 0.53205), at: { x: 0, y: 0, z: 0 } }.reach(X, { x: 400, y: 300 }) != Ok(Vec3.zero)
expect {
	shut = { ..grips, x: { way: { x: 1, y: 0, z: 0 }, is_free: False }, ring: NoRing }
	!shut.is_free(X) and shut.is_free(Y) and shut.is_free(Ground) and !{ ..shut, z: shut.x }.is_free(Ground) and !shut.is_free(Turn)
}
expect grips.shapes(None).len() == 8 and grips.shapes(None) != grips.shapes(Held(X)) and { ..grips, camera: Camera.look_at({ x: 1, y: 2, z: 5 }, { x: 1, y: 2, z: 9 }) }.shapes(None) == []
