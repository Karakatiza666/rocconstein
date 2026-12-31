import math.Camera
import math.Math
import math.Vec3
import rb.Store

## A camera that looks down on land, as in a strategy game. It has a point on the ground that it
## looks at, a direction and a distance from it. It belongs to the picture of one player, so it is
## no part of a simulation.
##
##     # In each frame
##     input = Overhead.follow({ ..Overhead.still(size, dt), pointer, scroll: keys }, event)
##     over = v.over.step(input, |x, z| height_of(land, x, z))
##     # In the draw
##     s.eye(Deep(over.camera()))
##
## `height_at` gives the height of the land at (x, z).
Overhead :: { rules : Overhead.Config, x : F32, y : F32, z : F32, far : F32, yaw : F32 }.{
	is_eq : _
	encoder_for : _
	parser_for : _

	## `near` and `far` are the smallest and the largest distance, in metres. `pitch` is the angle
	## of the look below level, and `fovy` the vertical field of view, both in radians. The point
	## that the camera looks at stays in the map from (`x`, `z`) with `width` and `depth`.
	## `scroll` is how far the keys or the edge move the camera in one second, as a multiple of its
	## distance. A pointer at most `edge` CSS pixels from the edge of the surface scrolls.
	Config : { near : F32, far : F32, pitch : F32, fovy : F32, x : F32, z : F32, width : F32, depth : F32, scroll : F32, edge : F32 }

	## For a map of 512 m.
	config : Overhead.Config
	config = { near: 12, far: 120, pitch: 0.95, fovy: 0.7, x: 0, z: 0, width: 512, depth: 512, scroll: 1, edge: 12 }

	## The surface in device pixels, with the device pixels of one CSS pixel.
	Size : { width : U32, height : U32, scale : F32 }

	## What the player does in one frame. `scroll` is from -1 to 1 on each axis, x to the right
	## and y ahead. `pointer` scrolls at the edge. `turn` is radians, positive turns the land
	## clockwise. `zoom` above 1 comes closer. With `Hold` the point of the land under the pixel
	## `from` is under the pixel `to` after the step. While a box is dragged, give `Out` as
	## `pointer`, so that the land stays.
	Input : {
		size : Overhead.Size,
		dt : F32,
		scroll : { x : F32, y : F32 },
		pointer : [At({ x : F32, y : F32 }), Out],
		turn : F32,
		zoom : F32,
		hold : [Free, Hold({ from : { x : F32, y : F32 }, to : { x : F32, y : F32 } })],
	}

	## A frame of `dt` seconds in which the player does nothing.
	still : Overhead.Size, F32 -> Overhead.Input
	still = |size, dt| { size, dt, scroll: { x: 0, y: 0 }, pointer: Out, turn: 0, zoom: 1, hold: Free }

	## `input` with the pan and the pinch of a `Gesture` of the package `input`. Other events change
	## nothing.
	follow : Overhead.Input, [Pan({ from : { x : F32, y : F32 }, to : { x : F32, y : F32 } }), Pinch({ from : { x : F32, y : F32 }, to : { x : F32, y : F32 }, factor : F32, turn : F32 }), ..] -> Overhead.Input
	follow = |input, event|
		match event {
			Pan({ from, to }) => { ..input, hold: Hold({ from, to }) }
			Pinch({ from, to, factor, turn }) => { ..input, hold: Hold({ from, to }), zoom: input.zoom * factor, turn: input.turn + turn }
			_ => input
		}

	## A camera that looks at (`x`, `z`) from `distance`, along `+z`.
	new : Overhead.Config, { x : F32, z : F32 }, F32 -> Overhead
	new = |rules, { x, z }, away| {
		{ rules, x: held_x(rules, x), y: 0, z: held_z(rules, z), far: away.max(rules.near).min(rules.far), yaw: 0 }
	}

	## The point that the camera looks at.
	focus : Overhead -> Vec3.Vec3
	focus = |o| { x: o.x, y: o.y, z: o.z }

	distance : Overhead -> F32
	distance = |o| o.far

	## The direction of the look, as in `Camera.forward`.
	yaw : Overhead -> F32
	yaw = |o| o.yaw

	## Look at (`x`, `z`), for example after a click on a minimap.
	look_at : Overhead, { x : F32, z : F32 } -> Overhead
	look_at = |o, { x, z }| { ..o, x: held_x(o.rules, x), z: held_z(o.rules, z) }

	step : Overhead, Overhead.Input, (F32, F32 -> F32) -> Overhead
	step = |o, input, height_at| {
		# The point that the player holds, before anything moves.
		held = match input.hold {
			Hold({ from, to }) =>
				match ground(o, from, input.size, height_at) {
					Ground(at) => Some({ at, to })
					Sky => No
				}
			Free => No
		}
		turned = { ..o, yaw: o.yaw + input.turn, far: (o.far / input.zoom.max(0.001)).max(o.rules.near).min(o.rules.far) }
		moved = scrolled(turned, input)
		match held {
			Some({ at, to }) => {
				# The height of the camera stays while the player holds the land, so the point
				# comes under the pixel exactly.
				match ray(moved, to, input.size) {
					Ok({ origin, dir }) if dir.y < 0 => {
						t = (at.y - origin.y) / dir.y
						moved.look_at({ x: moved.x + at.x - origin.x - dir.x * t, z: moved.z + at.z - origin.z - dir.z * t })
					}
					_ => moved
				}
			}
			No => {
				land = height_at(moved.x, moved.z)
				{ ..moved, y: moved.y + (land - moved.y) * (input.dt * 8).min(1) }
			}
		}
	}

	camera : Overhead -> Camera.Camera
	camera = |o| {
		target = Overhead.focus(o)
		eye = Vec3.sub(target, Vec3.scale(Camera.forward(o.yaw, -o.rules.pitch), o.far))
		{ ..Camera.look_at(eye, target), fovy: o.rules.fovy, near: 0.5, far: 2000 }
	}

	## The point of the land under a pixel of the surface. `Sky` when the ray misses the land.
	ground : Overhead, { x : F32, y : F32 }, Overhead.Size, (F32, F32 -> F32) -> [Ground(Vec3.Vec3), Sky]
	ground = |o, pixel, size, height_at|
		match ray(o, pixel, size) {
			Ok({ origin, dir }) if dir.y < -0.02 => march(origin, dir, o.far, height_at)
			_ => Sky
		}

	## The ids of the entities of `store` whose point, `lift` above its place, is in the box of the
	## picture from `from` to `to`, added to `ids`. `alpha` is that of the picture (`Game.alpha`).
	pick : Overhead, { from : { x : F32, y : F32 }, to : { x : F32, y : F32 }, size : Overhead.Size, alpha : F32, lift : F32 }, Store(e), List(Store.Id) -> List(Store.Id) where [e.pose3 : e -> Store.Pose3]
	pick = |o, { from, to, size, alpha, lift }, store, ids| {
		m = seen(o, size)
		(wide, high) = (size.width.to_f32(), size.height.to_f32())
		# The box in clip space, so that no point needs a division.
		left = from.x.min(to.x) / wide * 2 - 1
		right = from.x.max(to.x) / wide * 2 - 1
		top = 1 - from.y.min(to.y) / high * 2
		bottom = 1 - from.y.max(to.y) / high * 2
		store.fold_drawn3(
			alpha,
			ids,
			|found, id, _, at| {
				y = at.y + lift
				w = m.c0.w * at.x + m.c1.w * y + m.c2.w * at.z + m.c3.w
				x = m.c0.x * at.x + m.c1.x * y + m.c2.x * at.z + m.c3.x
				if x >= left * w and x <= right * w {
					h = m.c0.y * at.x + m.c1.y * y + m.c2.y * at.z + m.c3.y
					if (h >= bottom * w and h <= top * w) found.append(id) else found
				} else {
					found
				}
			},
		)
	}

	## The entity whose point is nearest to the pixel `at` in the picture, at most `radius` device
	## pixels away. It takes the arguments of `pick` for one point.
	pick_at : Overhead, { at : { x : F32, y : F32 }, radius : F32, size : Overhead.Size, alpha : F32, lift : F32 }, Store(e) -> [Hit(Store.Id), Miss] where [e.pose3 : e -> Store.Pose3]
	pick_at = |o, { at, radius, size, alpha, lift }, store| {
		m = seen(o, size)
		(wide, high) = (size.width.to_f32(), size.height.to_f32())
		start : { found : [Hit(Store.Id), Miss], best : F32 }
		start = { found: Miss, best: radius * radius }
		store.fold_drawn3(
			alpha,
			start,
			|best, id, _, place|
				match Camera.project_with(m, { x: place.x, y: place.y + lift, z: place.z }, { width: wide, height: high }) {
					Screen(s) => {
						(x, y) = (s.x - at.x, s.y - at.y)
						square = x * x + y * y
						if (square <= best.best) { found: Hit(id), best: square } else best
					}
					Behind => best
				},
		).found
	}
}

held_x : Overhead.Config, F32 -> F32
held_x = |rules, x| x.max(rules.x).min(rules.x + rules.width)

held_z : Overhead.Config, F32 -> F32
held_z = |rules, z| z.max(rules.z).min(rules.z + rules.depth)

seen = |o, size| Camera.view_proj(o.camera(), size.width.to_f32() / size.height.max(1).to_f32())

ray = |o, pixel, size|
	Camera.viewport(o.camera(), { width: size.width.to_f32(), height: size.height.to_f32() }).map_ok(|view| Camera.unproject(view, pixel))

# The move of the keys and of a pointer at the edge of the surface.
scrolled : Overhead, Overhead.Input -> Overhead
scrolled = |o, input| {
	{ size, dt, scroll, pointer, .. } = input
	(wide, high) = (size.width.to_f32(), size.height.to_f32())
	edge = match pointer {
		# A pointer beside the surface, as over the rest of a page, does not scroll.
		At(at) if at.x >= 0 and at.y >= 0 and at.x < wide and at.y < high => {
			margin = o.rules.edge * size.scale
			{
				x: if (at.x < margin) -1 else if (at.x >= wide - margin) 1 else 0,
				y: if (at.y < margin) 1 else if (at.y >= high - margin) -1 else 0,
			}
		}
		_ => { x: 0, y: 0 }
	}
	right = (scroll.x + edge.x).max(-1).min(1)
	ahead = (scroll.y + edge.y).max(-1).min(1)
	way = o.far * o.rules.scroll * dt
	(sin, cos) = (Math.sin(o.yaw), Math.cos(o.yaw))
	o.look_at({ x: o.x + (sin * ahead - cos * right) * way, z: o.z + (cos * ahead + sin * right) * way })
}

# Steps along the ray to the first point below the land, then halves the last step. `far` is the
# distance of the camera, which sets the smallest step.
march : Vec3.Vec3, Vec3.Vec3, F32, (F32, F32 -> F32) -> [Ground(Vec3.Vec3), Sky]
march = |origin, dir, far, height_at| {
	above = |t| origin.y + dir.y * t - height_at(origin.x + dir.x * t, origin.z + dir.z * t)
	var $before = 0.F32
	var $t = 0.F32
	var $gap = above(0)
	var $i = 0.U64
	while $gap > 0 and $i < 256 {
		$before = $t
		$t = $t + ($gap / 2).max(far / 100)
		$gap = above($t)
		$i = $i + 1
	}
	if $gap > 0 {
		Sky
	} else {
		var $low = $before
		var $high = $t
		var $j = 0.U64
		while $j < 20 {
			mid = ($low + $high) / 2
			if above(mid) > 0 {
				$low = mid
			} else {
				$high = mid
			}
			$j = $j + 1
		}
		Ground(Vec3.add(origin, Vec3.scale(dir, $high)))
	}
}

# ------------------------------------------------------------ tests

screen_size : Overhead.Size
screen_size = { width: 800, height: 600, scale: 1 }

flat : F32, F32 -> F32
flat = |_, _| 0

# Land that rises to the east and the north.
slope : F32, F32 -> F32
slope = |x, z| (x - 256) * 0.2 + (z - 256) * 0.1

looking : Overhead
looking = Overhead.new(Overhead.config, { x: 256, z: 256 }, 40)

idle : Overhead.Input
idle = Overhead.still(screen_size, 1 / 60)

near3 : Vec3.Vec3, Vec3.Vec3, F32 -> Bool
near3 = |a, b, by| Vec3.length(Vec3.sub(a, b)) < by

# The pixel under which the camera shows the point.
shows : Overhead, Vec3.Vec3 -> { x : F32, y : F32 }
shows = |o, p|
	match Camera.project(o.camera(), p, { width: 800, height: 600 }) {
		Screen(s) => { x: s.x, y: s.y }
		Behind => { x: -1, y: -1 }
	}

near2 : { x : F32, y : F32 }, { x : F32, y : F32 }, F32 -> Bool
near2 = |a, b, by| (a.x - b.x).abs() < by and (a.y - b.y).abs() < by

spot : Overhead, F32, F32 -> Vec3.Vec3
spot = |o, x, y|
	match o.ground({ x, y }, screen_size, slope) {
		Ground(p) => p
		Sky => { x: -1, y: -1, z: -1 }
	}

# The point of the land under a pixel lies on the land and shows at that pixel.
expect {
	p = spot(looking, 100, 500)
	(p.y - slope(p.x, p.z)).abs() < 0.01 and near2(shows(looking, p), { x: 100, y: 500 }, 0.1)
}

# A ray that looks up, or past the land, gives `Sky`.
expect Overhead.new({ ..Overhead.config, pitch: 0.1 }, { x: 0, z: 0 }, 40).ground({ x: 400, y: 0 }, screen_size, flat) == Sky

# A pan keeps the point under the finger, also on a slope.
expect {
	p = spot(looking, 300, 400)
	o = looking.step({ ..idle, hold: Hold({ from: { x: 300, y: 400 }, to: { x: 450, y: 250 } }) }, slope)
	near2(shows(o, p), { x: 450, y: 250 }, 0.2)
}

# A pinch keeps the point between the fingers in place, also with a turn, on a slope.
expect {
	p = spot(looking, 200, 450)
	o = looking.step({ ..idle, zoom: 1.6, turn: 0.4, hold: Hold({ from: { x: 200, y: 450 }, to: { x: 200, y: 450 } }) }, slope)
	near2(shows(o, p), { x: 200, y: 450 }, 0.2) and (o.distance() - 25).abs() < 0.001 and (o.yaw() - 0.4).abs() < 0.0001
}

# A positive turn turns the land clockwise in the picture: a point to the right of the middle
# goes down.
expect {
	o = looking.step({ ..idle, turn: 0.3 }, flat)
	right = shows(o, spot(looking, 500, 300))
	ahead = shows(o, spot(looking, 400, 200))
	right.y > 320 and ahead.x > 420
}

# The distance stays between `near` and `far`.
expect looking.step({ ..idle, zoom: 100 }, flat).distance() == 12 and looking.step({ ..idle, zoom: 0.01 }, flat).distance() == 120
expect Overhead.new(Overhead.config, { x: 0, z: 0 }, 500).distance() == 120

# A scroll ahead goes to the top of the picture, one to the right to its right, at one distance a
# second, also when the camera looks another way.
expect {
	turned = looking.step({ ..idle, turn: 1.2 }, flat)
	ahead = turned.step({ ..idle, dt: 0.1, scroll: { x: 0, y: 1 } }, flat)
	aside = turned.step({ ..idle, dt: 0.1, scroll: { x: 1, y: 0 } }, flat)
	seen_at = |after| shows(turned, after.focus())
	seen_at(ahead).y < 295 and (seen_at(ahead).x - 400).abs() < 1 and seen_at(aside).x > 405 and (seen_at(aside).y - 300).abs() < 1 and near3(ahead.focus(), { ..turned.focus(), x: ahead.focus().x, z: ahead.focus().z }, 0.01) and (Vec3.length(Vec3.sub(ahead.focus(), turned.focus())) - 4).abs() < 0.01
}

# The edge scrolls, a corner in both directions, and the middle and `Out` do not.
expect {
	moved = |pointer| {
		o = looking.step({ ..idle, dt: 0.1, pointer }, flat)
		(o.focus().x - 256, o.focus().z - 256)
	}
	(lx, lz) = moved(At({ x: 3, y: 300 }))
	(cx, cz) = moved(At({ x: 799, y: 2 }))
	lx > 3.9 and lz == 0 and cx < -3.9 and cz > 3.9 and moved(At({ x: 400, y: 300 })) == (0, 0) and moved(Out) == (0, 0) and moved(At({ x: -5, y: 300 })) == (0, 0) and moved(At({ x: 400, y: 600 })) == (0, 0)
}

# The edge is in CSS pixels.
expect {
	o = looking.step({ ..idle, size: { ..screen_size, scale: 3 }, pointer: At({ x: 30, y: 300 }) }, flat)
	o.focus().x > 256
}

# The focus stays in the map, and follows the height of the land, but not while the land is held.
expect {
	far_off = looking.step({ ..idle, dt: 100, scroll: { x: -1, y: 1 } }, flat)
	far_off.focus().x == 512 and far_off.focus().z == 512
}
expect {
	land = |_, _| 8
	o = looking.step({ ..idle, dt: 1 }, land)
	held = looking.step({ ..idle, dt: 1, hold: Hold({ from: { x: 400, y: 300 }, to: { x: 400, y: 300 } }) }, land)
	o.focus().y == 8 and held.focus().y == 0
}

# `follow` takes pans and pinches, and nothing else.
expect {
	pan = Overhead.follow(idle, Pan({ from: { x: 1, y: 2 }, to: { x: 3, y: 4 } }))
	pinch = Overhead.follow(idle, Pinch({ from: { x: 1, y: 2 }, to: { x: 3, y: 4 }, factor: 2, turn: 0.5 }))
	tap = Overhead.follow(idle, Tap({ at: { x: 1, y: 2 } }))
	pan.hold == Hold({ from: { x: 1, y: 2 }, to: { x: 3, y: 4 } }) and pinch.zoom == 2 and pinch.turn == 0.5 and tap == idle
}

# A pick has the entities whose lifted point is in the box, from any corner, and a pick of a point
# has the nearest one.
Body := { x : F32, z : F32 }.{
	pose3 : Body -> Store.Pose3
	pose3 = |b| { x: b.x, y: 0, z: b.z, qx: 0, qy: 0, qz: 0, qw: 1 }

	alive : Body -> Bool
	alive = |_| True
}

bodies : Store(Body)
bodies = [(256, 256), (262, 256), (256, 266), (400, 400), (256, 100)].fold(Store.with_capacity3(5), |s, (x, z)| s.spawn3({ x, z }).0)

picked : { x : F32, y : F32 }, { x : F32, y : F32 } -> U64
picked = |from, to| looking.pick({ from, to, size: screen_size, alpha: 1, lift: 1 }, bodies, []).len()

expect picked({ x: 0, y: 0 }, { x: 800, y: 600 }) == 3
expect picked({ x: 800, y: 600 }, { x: 0, y: 0 }) == 3
expect picked({ x: 380, y: 260 }, { x: 420, y: 300 }) == 1 and picked({ x: 0, y: 0 }, { x: 20, y: 20 }) == 0
expect {
	p = shows(looking, { x: 262, y: 1, z: 256 })
	near_it = looking.pick_at({ at: { x: p.x + 3, y: p.y }, radius: 20, size: screen_size, alpha: 1, lift: 1 }, bodies)
	far_off = looking.pick_at({ at: { x: 20, y: 20 }, radius: 20, size: screen_size, alpha: 1, lift: 1 }, bodies)
	second = looking.pick({ from: { x: p.x - 2, y: p.y - 2 }, to: { x: p.x + 2, y: p.y + 2 }, size: screen_size, alpha: 1, lift: 1 }, bodies, []).first()
	near_it == second.map_ok(|id| Hit(id)).ok_or(Miss) and near_it != Miss and far_off == Miss
}

# A pick takes only the points inside its box, also not those below it or behind the camera.
expect {
	(s1, middle) = Store.with_capacity3(4).spawn3(Body.({ x: 256, z: 256 }))
	(s2, _) = s1.spawn3(Body.({ x: 256, z: 150 }))
	(s3, below) = s2.spawn3(Body.({ x: 256, z: 244 }))
	upper = looking.pick({ from: { x: 0, y: 0 }, to: { x: 800, y: 310 }, size: screen_size, alpha: 1, lift: 0 }, s3, [])
	all = looking.pick({ from: { x: 0, y: 0 }, to: { x: 800, y: 600 }, size: screen_size, alpha: 1, lift: 0 }, s3, [])
	upper == [middle] and all == [middle, below]
}

# The height of the camera follows the land a part of the way in each step.
expect {
	raised = looking.step(idle, |_, _| 12)
	(raised.focus().y - 12 * 8 / 60).abs() < 0.001
}

# Keys and the pointer at the edge together are as fast as one of them.
expect {
	keys = looking.step({ ..idle, scroll: { x: 1, y: 0 } }, flat)
	both = looking.step({ ..idle, scroll: { x: 1, y: 0 }, pointer: At({ x: 799, y: 300 }) }, flat)
	keys.focus().x != 256 and keys.focus().x == both.focus().x
}
