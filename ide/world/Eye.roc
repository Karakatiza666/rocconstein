import math.Camera
import math.Pose
import math.Vec3
import Shown

## The camera of the panel. It looks at `target` from the distance `away`, so a turn goes around
## what the author looks at.
Eye := { target : Vec3.Vec3, yaw : F32, pitch : F32, away : F32 }.{

	Size : { width : F32, height : F32 }

	is_eq : _

	start : Eye
	start = { target: Vec3.zero, yaw: 0.5, pitch: -0.6, away: 20 }

	camera : Eye -> Camera.Camera
	camera = |e| {
		cam = Camera.look_at(Vec3.sub(e.target, Vec3.scale(Camera.forward(e.yaw, e.pitch), e.away)), e.target)
		{ ..cam, near: (e.away * 0.01).max(0.02), far: e.away * 4 + 500 }
	}

	## The turn for a move of the pointer in pixels.
	turn : Eye, { x : F32, y : F32 } -> Eye
	turn = |e, by| { ..e, yaw: e.yaw - by.x * 0.008, pitch: (e.pitch - by.y * 0.008).max(-Camera.max_pitch).min(Camera.max_pitch) }

	## The thing under the pointer stays there, when it is as far away as the target.
	pan : Eye, { x : F32, y : F32 }, Eye.Size -> Eye
	pan = |e, by, size| {
		pixel = Eye.pixel_size(e.away, size)
		right = Camera.right(e.yaw)
		up = Vec3.cross(right, Camera.forward(e.yaw, e.pitch))
		{ ..e, target: Vec3.add(e.target, Vec3.add(Vec3.scale(right, -by.x * pixel), Vec3.scale(up, by.y * pixel))) }
	}

	## The size of a pixel in the world at a distance.
	pixel_size : F32, Eye.Size -> F32
	pixel_size = |away, size| 2 * away * half_view / size.height.max(1)

	## `steps`: of the wheel, positive for further away.
	zoom : Eye, F32 -> Eye
	zoom = |e, steps| { ..e, away: (e.away * (1 + 0.12 * steps.max(-4).min(4))).max(0.3).min(2000) }

	front : Eye -> Eye
	front = |e| { ..e, yaw: 0, pitch: 0 }

	## From the side of +x.
	side : Eye -> Eye
	side = |e| { ..e, yaw: -1.5707964, pitch: 0 }

	top : Eye -> Eye
	top = |e| { ..e, yaw: 0, pitch: -Camera.max_pitch }

	## The same direction, with all things in the picture.
	fit : Eye, List(Shown) -> Eye
	fit = |e, things| {
		seen = things.keep_if(Shown.is_drawn)
		match bounds(seen) {
			Err(Empty) => e
			Ok({ low, high }) => {
				radius = 0.5 * Vec3.length(Vec3.sub(high, low))
				{ ..e, target: Vec3.lerp(low, high, 0.5), away: (radius * 2.1).max(1.5) }
			}
		}
	}

	## The eye a part of the way to another one: 0 is `from` and 1 is `to`.
	between : Eye, Eye, F32 -> Eye
	between = |from, to, t| {
		s = t * t * (3 - 2 * t)
		mix = |a, b| a + (b - a) * s
		full = 6.2831855
		# The short way round.
		half_turns = (to.yaw - from.yaw) / full
		near_yaw = to.yaw - full * floor(half_turns + 0.5)
		{ target: Vec3.lerp(from.target, to.target, s), yaw: mix(from.yaw, near_yaw), pitch: mix(from.pitch, to.pitch), away: mix(from.away, to.away) }
	}
}

# The tangent of half of the angle of view of `Camera.look_at`.
half_view : F32
half_view = 0.57735026

floor : F32 -> F32
floor = |v| {
	n = v.to_i32_wrap().to_f32()
	if (n > v) n - 1 else n
}

bounds : List(Shown) -> Try({ low : Vec3.Vec3, high : Vec3.Vec3 }, [Empty])
bounds = |things| {
	each = |f, a, b| { x: f(a.x, b.x), y: f(a.y, b.y), z: f(a.z, b.z) }
	things.fold(
		Err(Empty),
		|so_far, s| {
			{ pos, .. } = Pose.of_flat(s.at)
			r = Vec3.length(Shown.half_size(s.shape))
			h = match s.drawn {
				Marker(_) => { x: 1, y: 1, z: 1 }
				# A turned box reaches further, at most to its corner.
				_ => if (s.at.qw.abs() > 0.999) Shown.half_size(s.shape) else { x: r, y: r, z: r }
			}
			(low, high) = (Vec3.sub(pos, h), Vec3.add(pos, h))
			match so_far {
				Ok(b) => Ok({ low: each(|p, q| p.min(q), b.low, low), high: each(|p, q| p.max(q), b.high, high) })
				Err(Empty) => Ok({ low, high })
			}
		},
	)
}

window : Eye.Size
window = { width: 800, height: 600 }

screen : Eye, Vec3.Vec3 -> (F32, F32)
screen = |e, p|
	match Camera.project(e.camera(), p, window) {
		Screen(s) => (s.x, s.y)
		Behind => (-1, -1)
	}

is_near : (F32, F32), (F32, F32) -> Bool
is_near = |a, b| (a.0 - b.0).abs() < 1.5 and (a.1 - b.1).abs() < 1.5

dot_at : F32, F32, F32 -> Shown
dot_at = |x, y, z| { number: 0, owner: Level, line: 1, at: { x, y, z, qx: 0, qy: 0, qz: 0, qw: 1 }, drawn: Marker(0), shape: Ball(1), label: "" }

# The front view looks along +z, so +x is on the left. The side view stands at +x.
expect is_near(screen(Eye.start.front(), { x: 0, y: 1, z: 0 }), (400, 274)) and screen(Eye.start.front(), { x: 1, y: 0, z: 0 }).0 < 390
expect Eye.start.side().camera().eye.x > 19.9 and Eye.start.top().camera().eye.y > 19.9
# A pan moves the target by the pixels of the pointer.
expect {
	e = Eye.start
	is_near(screen(e.pan({ x: 30, y: -50 }, window), Vec3.zero), (430, 250)) and is_near(screen(e, Vec3.zero), (400, 300))
}
expect Eye.start.turn({ x: 0, y: 10000 }).pitch == -Camera.max_pitch and Eye.start.zoom(1).away > 20 and Eye.start.zoom(-1).away < 20 and Eye.start.zoom(-100).away > 1
# All things are in the picture, and an empty level keeps the camera.
expect {
	e = Eye.start.fit([dot_at(-10, 0, 3), dot_at(30, 5, -8)])
	[{ x: -10, y: 0, z: 3 }, { x: 30, y: 5, z: -8 }].map(|p| screen(e, p)).all(|(x, y)| x > 0 and x < 800 and y > 0 and y < 600)
}
expect Eye.start.fit([]) == Eye.start
expect {
	(a, b) = ({ ..Eye.start, yaw: 3 }, { ..Eye.start, yaw: -3, away: 40 })
	middle = Eye.between(a, b, 0.5)
	Eye.between(a, b, 0) == a and (Eye.between(a, b, 1).away - 40).abs() < 0.001 and (middle.away - 30).abs() < 0.001 and (middle.yaw - 3.1415927).abs() < 0.001
}
