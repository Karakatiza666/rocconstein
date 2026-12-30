import Frustum
import Mat4
import Math
import Vec3
import Vec4

## A perspective camera.
##
## Parts ported from rocco packages/camera/Camera.roc (commit 7b39af8): `viewport` and
## `unproject`, from `projector_for` and `unproject_with`.
## Copyright (c) 2026 Braeden Foster, UPL-1.0 (see LICENSE and NOTICE).
## The rest is written from the standard formulas. The function names `look_at`, `orbit_step`
## and `project` follow the camera of rocco.
##
## Yaw is a turn about `+y`, as in `Quat.from_yaw`: yaw 0 looks along `+z`, and a larger yaw
## turns to the left. So a mouse move to the right lowers the yaw. Pitch is positive upward and
## stays within `max_pitch`.
Camera := [].{

	## `fovy` is the vertical field of view in radians.
	Camera : { eye : Vec3.Vec3, target : Vec3.Vec3, up : Vec3.Vec3, fovy : F32, near : F32, far : F32 }

	## A camera set up once for a target of one size, for `unproject`. Make it with `viewport`.
	Viewport :: {
		eye : Vec3.Vec3,
		forward : Vec3.Vec3,
		# From the middle of the picture to its right and top edge, at distance 1.
		half_right : Vec3.Vec3,
		half_up : Vec3.Vec3,
		width : F32,
		height : F32,
	}

	## The largest pitch, just short of straight up.
	max_pitch : F32
	max_pitch = 1.55

	## A camera at `eye` that looks at `target`: up `+y`, 60 degrees, from 0.1 to 1000. Change
	## the fields of the record for other values. `eye` and `target` must differ.
	look_at : Vec3.Vec3, Vec3.Vec3 -> Camera.Camera
	look_at = |eye, target| { eye, target, up: { x: 0.0, y: 1.0, z: 0.0 }, fovy: 1.0471976, near: 0.1, far: 1000.0 }

	## The unit direction of a yaw and a pitch.
	forward : F32, F32 -> Vec3.Vec3
	forward = |yaw, pitch| {
		level = Math.cos(pitch)
		{ x: level * Math.sin(yaw), y: Math.sin(pitch), z: level * Math.cos(yaw) }
	}

	## The level unit direction to the right of a yaw, for side steps.
	right : F32 -> Vec3.Vec3
	right = |yaw| { x: -Math.cos(yaw), y: 0.0, z: Math.sin(yaw) }

	## A first person camera at `eye`. The pitch is clamped to `max_pitch`.
	fly : Vec3.Vec3, F32, F32 -> Camera.Camera
	fly = |eye, yaw, pitch| look_at(eye, Vec3.add(eye, forward(yaw, clamp_pitch(pitch))))

	## Moves the eye on a sphere about the target: adds `yaw` to its angle about `+y` and
	## `pitch` to its height angle, which is clamped to `max_pitch`. The distance stays.
	orbit_step : Camera.Camera, F32, F32 -> Camera.Camera
	orbit_step = |cam, yaw, pitch| {
		offset = Vec3.sub(cam.eye, cam.target)
		radius = Vec3.length(offset)
		level = Math.sqrt(offset.x * offset.x + offset.z * offset.z)
		turn = Math.atan2({ x: offset.z, y: offset.x }) + yaw
		height = clamp_pitch(Math.atan2({ x: level, y: offset.y }) + pitch)
		{ ..cam, eye: Vec3.add(cam.target, Vec3.scale(forward(turn, height), radius)) }
	}

	## The view matrix.
	view : Camera.Camera -> Mat4.Mat4
	view = |cam| Mat4.look_at(cam.eye, cam.target, cam.up)

	## Projection times view. `aspect` is width over height of the target.
	view_proj : Camera.Camera, F32 -> Mat4.Mat4
	view_proj = |cam, aspect|
		Mat4.mul(Mat4.perspective({ fovy: cam.fovy, aspect, near: cam.near, far: cam.far }), view(cam))

	## The culling planes of the camera.
	frustum : Camera.Camera, F32 -> Frustum.Frustum
	frustum = |cam, aspect| Frustum.from_view_proj(view_proj(cam, aspect))

	## Where a world point lands on a target of `width` by `height` pixels: `x` to the right and
	## `y` down from the top left corner, and `depth` 0 at `near` to 1 at `far`. The point can
	## be off the target. A point behind the eye gives `Behind`.
	project : Camera.Camera, Vec3.Vec3, { width : F32, height : F32 } -> [Screen({ x : F32, y : F32, depth : F32 }), Behind]
	project = |cam, p, size| project_with(view_proj(cam, size.width / size.height), p, size)

	## As `project`, for many points: `seen` is the `view_proj` of the camera and the target.
	project_with : Mat4.Mat4, Vec3.Vec3, { width : F32, height : F32 } -> [Screen({ x : F32, y : F32, depth : F32 }), Behind]
	project_with = |seen, p, { width, height }| {
		clip = Mat4.mul_vec(seen, { x: p.x, y: p.y, z: p.z, w: 1.0 })
		if clip.w <= 0.0 {
			Behind
		} else {
			s = 1.0 / clip.w
			Screen({ x: (clip.x * s + 1.0) * 0.5 * width, y: (1.0 - clip.y * s) * 0.5 * height, depth: clip.z * s })
		}
	}

	## Sets up the camera for a target of `width` by `height` pixels. `NoView` when nothing can
	## be seen: `eye` is at `target`, `fovy` is not between 0 and a half turn, or a side of the
	## target is not positive.
	viewport : Camera.Camera, { width : F32, height : F32 } -> Try(Camera.Viewport, [NoView])
	viewport = |cam, { width, height }| {
		distance = Vec3.length(Vec3.sub(cam.target, cam.eye))
		# NaN fails each test, so it gives `NoView`.
		if distance > 0.0 and cam.fovy > 0.0 and cam.fovy < 3.1415927 and width > 0.0 and height > 0.0 {
			# The rows of the view matrix are the axes that `project` uses, also for an `up`
			# along the line of sight.
			{ c0, c1, c2, .. } = view(cam)
			half = cam.fovy / 2.0
			tan_half = Math.sin(half) / Math.cos(half)
			Ok(
				{
					eye: cam.eye,
					forward: { x: -c0.z, y: -c1.z, z: -c2.z },
					half_right: Vec3.scale({ x: c0.x, y: c1.x, z: c2.x }, tan_half * (width / height)),
					half_up: Vec3.scale({ x: c0.y, y: c1.y, z: c2.y }, tan_half),
					width,
					height,
				},
			)
		} else {
			Err(NoView)
		}
	}

	## The world ray under a point of the target, the inverse of `project`: for picking and
	## aiming at the pointer. `x` and `y` are in the pixels of the size given to `viewport`,
	## from the top left corner, and can be off the target. The ray starts at the eye, and
	## `dir` has length 1.
	unproject : Camera.Viewport, { x : F32, y : F32 } -> { origin : Vec3.Vec3, dir : Vec3.Vec3 }
	unproject = |seen, { x, y }| {
		across = x / seen.width * 2.0 - 1.0
		upward = 1.0 - y / seen.height * 2.0
		dir = Vec3.add(seen.forward, Vec3.add(Vec3.scale(seen.half_right, across), Vec3.scale(seen.half_up, upward)))
		{ origin: seen.eye, dir: Vec3.normalize(dir) }
	}
}

clamp_pitch : F32 -> F32
clamp_pitch = |pitch|
	if pitch > Camera.max_pitch {
		Camera.max_pitch
	} else if pitch < -Camera.max_pitch {
		-Camera.max_pitch
	} else {
		pitch
	}

near3 : Vec3.Vec3, Vec3.Vec3 -> Bool
near3 = |a, b| Vec3.length(Vec3.sub(a, b)) < 0.001

at : F32, F32, F32 -> Vec3.Vec3
at = |x, y, z| { x, y, z }

half_pi : F32
half_pi = 1.5707964

screen_at : Camera.Camera, Vec3.Vec3, F32, F32 -> Bool
screen_at = |cam, p, x, y|
	match Camera.project(cam, p, { width: 800.0, height: 400.0 }) {
		Screen(s) => (s.x - x).abs() < 0.01 and (s.y - y).abs() < 0.01
		Behind => False
	}

expect near3(Camera.forward(0.0, 0.0), at(0.0, 0.0, 1.0))

expect near3(Camera.forward(half_pi, 0.0), at(1.0, 0.0, 0.0))

expect near3(Camera.forward(0.0, half_pi), at(0.0, 1.0, 0.0))

# right is forward cross up.
expect near3(Camera.right(0.7), Vec3.cross(Camera.forward(0.7, 0.0), at(0.0, 1.0, 0.0)))

expect {
	cam = Camera.fly(at(1.0, 2.0, 3.0), half_pi, 0.0)
	cam.eye == at(1.0, 2.0, 3.0) and near3(cam.target, at(2.0, 2.0, 3.0))
}

expect near3(Camera.fly(Vec3.zero, 0.0, 3.0).target, Camera.forward(0.0, Camera.max_pitch))

expect near3(Camera.fly(Vec3.zero, 0.0, -3.0).target, Camera.forward(0.0, -Camera.max_pitch))

# A zero step keeps the eye.
expect {
	cam = Camera.look_at(at(4.0, 5.0, -6.0), at(1.0, 1.0, 1.0))
	near3(Camera.orbit_step(cam, 0.0, 0.0).eye, cam.eye)
}

expect {
	cam = Camera.look_at(at(1.0, 0.0, 5.0), at(1.0, 0.0, 0.0))
	near3(Camera.orbit_step(cam, half_pi, 0.0).eye, at(6.0, 0.0, 0.0))
}

expect {
	cam = Camera.look_at(at(0.0, 0.0, 5.0), Vec3.zero)
	near3(Camera.orbit_step(cam, 0.0, 0.5).eye, Vec3.scale(Camera.forward(0.0, 0.5), 5.0))
}

# The pitch of an orbit stops at max_pitch.
expect {
	cam = Camera.look_at(at(0.0, 0.0, 5.0), Vec3.zero)
	near3(Camera.orbit_step(cam, 0.0, 9.0).eye, Vec3.scale(Camera.forward(0.0, Camera.max_pitch), 5.0))
}

# The target lands in the middle; a point to the right and up lands right and up.
expect screen_at(Camera.look_at(at(0.0, 0.0, 5.0), Vec3.zero), Vec3.zero, 400.0, 200.0)

expect {
	cam = { ..Camera.look_at(at(0.0, 0.0, 5.0), Vec3.zero), fovy: half_pi }
	screen_at(cam, at(5.0, 2.5, 0.0), 600.0, 100.0)
}

expect Camera.project(Camera.look_at(at(0.0, 0.0, 5.0), Vec3.zero), at(0.0, 0.0, 6.0), { width: 800.0, height: 400.0 }) == Behind

expect {
	cam = { ..Camera.look_at(Vec3.zero, at(0.0, 0.0, -1.0)), near: 1.0, far: 3.0 }
	match Camera.project(cam, at(0.0, 0.0, -3.0), { width: 2.0, height: 2.0 }) {
		Screen(s) => (s.depth - 1.0).abs() < 0.0001
		Behind => False
	}
}

# The frustum of the camera keeps what it looks at and drops what is behind it.
expect {
	f = Camera.frustum(Camera.look_at(at(0.0, 0.0, 5.0), Vec3.zero), 2.0)
	Frustum.sphere_visible(f, Vec3.zero, 0.1) and !(Frustum.sphere_visible(f, at(0.0, 0.0, 9.0), 0.1))
}

# The pixel `(x, y)` comes back from a point of its ray, at distance `d` from the eye.
returns_to : Camera.Camera, { width : F32, height : F32 }, { x : F32, y : F32 }, F32 -> Bool
returns_to = |cam, size, pixel, d|
	match Camera.viewport(cam, size) {
		Ok(seen) => {
			{ origin, dir } = Camera.unproject(seen, pixel)
			origin == cam.eye
				and (Vec3.length(dir) - 1.0).abs() < 0.0001
					and match Camera.project(cam, Vec3.add(origin, Vec3.scale(dir, d)), size) {
						Screen(s) => (s.x - pixel.x).abs() < 0.01 and (s.y - pixel.y).abs() < 0.01
						Behind => False
					}
		}
		Err(NoView) => False
	}

# 1000 points: a 40 by 25 grid from corner to corner of a tilted view, at distances 1 to 25.
expect {
	cam = { ..Camera.look_at(at(3.0, 5.0, 8.0), at(-1.0, 0.5, 0.0)), up: at(0.2, 1.0, 0.1) }
	size = { width: 1920.0, height: 1080.0 }
	var $col = 0.U64
	var $all = True
	while $col < 40 {
		var $row = 0.U64
		while $row < 25 {
			pixel = { x: $col.to_f32() * (1920.0 / 39.0), y: $row.to_f32() * 45.0 }
			$all = $all and returns_to(cam, size, pixel, ($row + 1).to_f32())
			$row = $row + 1
		}
		$col = $col + 1
	}
	$all
}

# Straight down, where `project` replaces `up`, and a tall target.
expect returns_to(Camera.look_at(at(0.0, 10.0, 0.0), Vec3.zero), { width: 400.0, height: 800.0 }, { x: 13.0, y: 700.0 }, 10.0)

expect {
	match Camera.viewport(Camera.look_at(at(0.0, 0.0, 5.0), Vec3.zero), { width: 800.0, height: 400.0 }) {
		Ok(seen) => near3(Camera.unproject(seen, { x: 400.0, y: 200.0 }).dir, at(0.0, 0.0, -1.0))
		Err(NoView) => False
	}
}

no_view : Camera.Camera, F32, F32 -> Bool
no_view = |cam, width, height|
	match Camera.viewport(cam, { width, height }) {
		Ok(_) => False
		Err(NoView) => True
	}

expect no_view(Camera.look_at(at(1.0, 2.0, 3.0), at(1.0, 2.0, 3.0)), 800.0, 400.0)

expect {
	cam = Camera.look_at(at(0.0, 0.0, 5.0), Vec3.zero)
	no_view(cam, 0.0, 400.0) and no_view(cam, 800.0, 0.0) and no_view(cam, F32.nan, 400.0)
		and no_view({ ..cam, fovy: 0.0 }, 800.0, 400.0) and no_view({ ..cam, fovy: 3.2 }, 800.0, 400.0)
}
