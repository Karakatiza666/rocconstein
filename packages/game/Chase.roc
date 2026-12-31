import math.Camera
import math.Math
import math.Vec3
import phys.Phys
import phys.Sim
import rb.Game
import Loop
import Slow

## A camera behind a character. It comes closer when a wall stands between the two, and goes back
## slowly when the way is free. With a wall close behind the character it goes up and looks down
## at the ground ahead of the character.
##
##     # In a phase of each step
##     g.edit(|w| { ..w, chase: w.chase.step(w.sim, Chase.tuning, { at: head, yaw: w.yaw, pitch: w.pitch, mask: walls, dt: c.dt }) })
##     # In the draw
##     s.eye(Deep(w.chase.camera({ at: drawn_head, yaw: w.yaw, pitch: w.pitch, alpha: s.alpha() })))
##
## `mask` has the layers that hide the character, without its own layer. The world of the bodies
## needs `keep` of at least 1 in its config.
Chase :: { far : F32, was_far : F32, up : F32, was_up : F32 }.{
	is_eq : _
	encoder_for : _
	parser_for : _

	## `far` is the distance with a free way, and `near` the smallest one. `gap` is the room
	## between the camera and a wall. Below the distance `rise`, the camera goes up by what is
	## missing. `closer` and `away` are seconds: how fast it comes and goes. `down` is the angle
	## in radians below the way to the camera that must be free too, so that a low wall does not
	## hide the character.
	Tuning : { far : F32, near : F32, gap : F32, rise : F32, closer : F32, away : F32, down : F32 }

	## For a character of about 2 m.
	tuning : Chase.Tuning
	tuning = { far: 6, near: 0.1, gap: 0.3, rise: 3, closer: 0.06, away: 0.35, down: 0.25 }

	new : Chase.Tuning -> Chase
	new = |t| {
		up = (t.rise - t.far).max(0)
		{ far: t.far, was_far: t.far, up, was_up: up }
	}

	## `at` is the point that the camera looks at, such as the head. `yaw` and `pitch` are the
	## direction of the look, as in `Camera.forward`.
	step : Chase, Sim(b), Chase.Tuning, { at : Vec3.Vec3, yaw : F32, pitch : F32, mask : U32, dt : F32 } -> Chase
	step = |c, sim, t, { at, yaw, pitch, mask, dt }| {
		if sim.config().keep == 0 {
			crash "Chase.step: the physics world keeps no steps for rays. Give its config `keep` of at least 1"
		}
		back = Vec3.scale(Camera.forward(yaw, pitch), -1)
		side = Vec3.scale(Camera.right(yaw), t.gap)
		len = t.far + t.gap
		middle = free_way(sim, { mask, from: at, way: back, len, flat: 2 })
		left = free_way(sim, { mask, from: Vec3.sub(at, side), way: back, len, flat: 2 })
		right = free_way(sim, { mask, from: Vec3.add(at, side), way: back, len, flat: 2 })
		# The floor is always below, so what lies flat does not count here.
		lower = Vec3.scale(Camera.forward(yaw, pitch + t.down), -1)
		part = Vec3.dot(lower, back)
		low = free_way(sim, { mask, from: at, way: lower, len, flat: 0.7 }) * part
		far = (middle.min(left).min(right).min(if (low < t.far * part) low else len) - t.gap).min(t.far).max(t.near)
		wanted_up = (t.rise - far).max(0)
		up = if (wanted_up > 0) wanted_up.min((free_way(sim, { mask, from: at, way: { x: 0, y: 1, z: 0 }, len: wanted_up + t.gap, flat: 2 }) - t.gap).max(0)) else 0
		{
			far: eased(c.far, far, if (far < c.far) t.closer else t.away, dt),
			was_far: c.far,
			up: eased(c.up, up, if (up > c.up) t.closer else t.away, dt),
			was_up: c.up,
		}
	}

	## The camera at the part `alpha` of the way from the last step to this one. `at` is the
	## point of `step` where the character is drawn.
	camera : Chase, { at : Vec3.Vec3, yaw : F32, pitch : F32, alpha : F32 } -> Camera.Camera
	camera = |c, { at, yaw, pitch, alpha }| {
		far = c.was_far + (c.far - c.was_far) * alpha
		up = c.was_up + (c.up - c.was_up) * alpha
		behind = Vec3.sub(at, Vec3.scale(Camera.forward(yaw, pitch), far))
		# Above the character, a look at its head would go straight down.
		ahead = Vec3.scale({ x: Math.sin(yaw), y: 0, z: Math.cos(yaw) }, up / 2)
		Camera.look_at({ ..behind, y: behind.y + up }, Vec3.add(at, ahead))
	}
}

# The way from `from` to the first surface, or `len`. A surface whose normal has a `y` of `flat` or
# more does not count. Without a result of the world yet, all is free.
free_way : Sim(b), { mask : U32, from : Vec3.Vec3, way : Vec3.Vec3, len : F32, flat : F32 } -> F32
free_way = |sim, { mask, from, way, len, flat }| {
	ask = { what: Ray({ dx: way.x, dy: way.y, dz: way.z, len }), from: { ..Phys.identity, x: from.x, y: from.y, z: from.z }, mask, at: Now }
	match sim.ray_at(sim.view_step(), ask) {
		Ok(Hit({ x, y, z, ny, .. })) if ny < flat => Vec3.length(Vec3.sub({ x, y, z }, from))
		_ => len
	}
}

# `now` on its way to `wanted`: a third of it is left after about `seconds`.
eased : F32, F32, F32, F32 -> F32
eased = |now, wanted, seconds, dt| now + (wanted - now) * dt / (seconds + dt)

# ------------------------------------------------------------ tests

W : { sim : Sim(Slow) }

sim_of : Game.Lens(W, Sim(Slow), b, c)
sim_of = |w, b, f| {
	(a, c) = f(w.sim, b)
	({ sim: a }, c)
}

test_spec : Game.Spec(W, {}, {}, [Nothing], Loop.Lent({}, Slow.Mail, {}))
test_spec = { step_ns: 16666667, max_steps: 1, events: 4, cues: { room: 4, window: 0 }, stores: [], phases: [Loop.contacts("contacts", sim_of, |g, _, _| g), Loop.seal("seal", sim_of)], huds: [], merge: |a, _| a }

# A world with boxes that do not move, each with its middle and its half size.
yard : List((Vec3.Vec3, Vec3.Vec3)) -> Sim(Slow)
yard = |boxes| {
	box = |({ x, y, z }, half)| { ..Phys.solid(Box({ hx: half.x, hy: half.y, hz: half.z }), { ..Phys.identity, x, y, z }), kind: Static }
	sim = boxes.fold(Slow.start({ ..Phys.config(8), keep: 1 }), |s, b| s.add(box(b)).0)
	List.repeat({}, 4).fold(Game.start(test_spec, { sim: sim }), |state, input| Game.one(test_spec, state, input, Loop.lend({}, Open, Vsync, {}, [])).0).user.sim
}

ground : (Vec3.Vec3, Vec3.Vec3)
ground = ({ x: 0, y: -0.5, z: 0 }, { x: 20, y: 0.5, z: 20 })

# A wall behind the character with its near side at `z` and its top at `top`.
wall : F32, F32 -> (Vec3.Vec3, Vec3.Vec3)
wall = |z, top| ({ x: 0, y: top / 2, z: z - 0.5 }, { x: 10, y: top / 2, z: 0.5 })

after : List((Vec3.Vec3, Vec3.Vec3)), F32, U64 -> Chase
after = |boxes, pitch, n| {
	sim = yard(boxes)
	List.repeat({}, n).fold(Chase.new(Chase.tuning), |c, _| c.step(sim, Chase.tuning, { at: head, yaw: 0, pitch, mask: 1, dt: 1 / 60 }))
}

head : Vec3.Vec3
head = { x: 0, y: 1.6, z: 0 }

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.02

# A free way, also over the ground, and without a result of the world.
expect after([ground], -0.3, 60).far == 6 and after([ground], 0.1, 60).far == 6
expect Chase.new(Chase.tuning).step(Slow.start({ ..Phys.config(8), keep: 1 }), Chase.tuning, { at: head, yaw: 0, pitch: 0, mask: 1, dt: 1 / 60 }).far == 6

# A wall 4 m behind the character: the camera stands 0.3 m before it.
expect {
	c = after([ground, wall(-4, 8)], 0, 200)
	near(c.far, 3.7) and c.up == 0
}

# A layer that is not in the mask does not count.
expect {
	sim = yard([wall(-4, 8)])
	Chase.new(Chase.tuning).step(sim, Chase.tuning, { at: head, yaw: 0, pitch: 0, mask: 2, dt: 1 / 60 }).far == 6
}

# The way passes above a wall of 1.8 m that hides the legs of the character: the camera stays
# before the wall. It does not for a wall of 0.4 m.
expect after([ground, wall(-2, 1.8)], -0.3, 300).far < 2.1 and after([ground, wall(-2, 0.4)], -0.3, 300).far == 6

# A pillar beside the way counts when it is closer to it than the gap.
expect {
	pillar = |x| ({ x, y: 4, z: -3 }, { x: 0.2, y: 4, z: 0.2 })
	near(after([pillar(0.4)], 0, 200).far, 2.5) and near(after([pillar(-0.4)], 0, 200).far, 2.5) and after([pillar(0.6)], 0, 200).far == 6
}

# With a wall close behind, the camera goes up, but not through a roof.
expect {
	open = after([ground, wall(-0.5, 8)], 0, 300)
	roof = after([ground, wall(-0.5, 8), ({ x: 0, y: 3.5, z: 0 }, { x: 9, y: 0.5, z: 9 })], 0, 300)
	near(open.far, 0.2) and near(open.up, 2.8) and near(roof.up, 1.1)
}

# A wall that touches the character does not push the camera into the head.
expect after([ground, wall(-0.35, 8)], 0, 300).far >= Chase.tuning.near

# A look from below goes to the ground and not through it.
expect after([ground], 0.4, 200).far < 4

# The camera makes no jump: it comes in a few steps, and goes back slower.
expect {
	sim = yard([wall(-3, 8)])
	clear = yard([])
	steps_of = |start, s, n| List.repeat({}, n).fold([start], |l, _| l.append((l.last() ?? start).step(s, Chase.tuning, { at: head, yaw: 0, pitch: 0, mask: 1, dt: 1 / 60 })))
	come = steps_of(Chase.new(Chase.tuning), sim, 30)
	last = come.last() ?? Chase.new(Chase.tuning)
	go = steps_of(last, clear, 30)
	most = |l| l.fold(0.F32, |m, c| m.max((c.far - c.was_far).abs()))
	most(come) > 0.5 and most(come) < 0.8 and near(last.far, 2.7) and most(go) < 0.2 and (go.last() ?? last).far > 4.5
}

# Between two steps, the camera is between their places. It looks at the character, or ahead of
# it from above.
expect {
	c = { far: 2, was_far: 4, up: 1, was_up: 0 }
	cam = Chase.camera(c, { at: head, yaw: 0, pitch: 0, alpha: 0.5 })
	near(cam.target.z, 0.25) and near(cam.target.y, 1.6) and Chase.camera({ ..c, up: 0, was_up: 0 }, { at: head, yaw: 0, pitch: 0, alpha: 0.5 }).target == head and near(cam.eye.z, -3) and near(cam.eye.y, 2.1) and near(cam.eye.x, 0)
}
