## `Stride.step` is ported from rocco `packages/controller/Controller.roc` (commit 7b39af8).
## Copyright (c) 2026 Braeden Foster, UPL-1.0 (see LICENSE and NOTICE).
import math.Math

## How a walking character turns and changes its speed: a heading that follows the stick and a
## speed that grows and falls along it. The contact with the ground is the job of the character in
## the physics world. An entity keeps a `Stride` and walks with it:
##
##     stride = p.stride.step(tuning, { move: c.input.axis2(Move), grounded: p.body.grounded, dt: c.dt })
##     { ..p, stride, body: p.body.walk(stride.velocity(), if (jump) 5 else 0) }
Stride :: { heading : F32, speed : F32 }.{
	encoder_for : _
	parser_for : _

	## `walk` is the speed in m/s with the stick at 70 %, `run` the speed at 100 %. `turn` is in
	## radians a second. `accel` and `decel` are in m/s a second. In the air, `air_turn` and
	## `air_accel` are the parts of `turn` and `accel` that are left, and the character does not
	## slow down. A stick below `rest` (0 to 1) asks for nothing.
	Tuning : { walk : F32, run : F32, turn : F32, accel : F32, decel : F32, air_turn : F32, air_accel : F32, rest : F32 }

	## For a character of about 1.5 m.
	tuning : Stride.Tuning
	tuning = { walk: 2.5, run: 8, turn: 6.2831855, accel: 12, decel: 24, air_turn: 0.6, air_accel: 0.5, rest: 0.05 }

	## At rest. `heading`: 0 looks along +z, and a quarter turn more looks along +x.
	new : F32 -> Stride
	new = |angle| { heading: wrap(angle), speed: 0 }

	heading : Stride -> F32
	heading = |s| s.heading

	speed : Stride -> F32
	speed = |s| s.speed

	## The velocity over the ground, for `Body.walk`.
	velocity : Stride -> { x : F32, z : F32 }
	velocity = |s| { x: Math.sin(s.heading) * s.speed, z: Math.cos(s.heading) * s.speed }

	## `move`: a direction in the world with a length up to 1. Its x is the x of the world and its
	## y the z of the world.
	step : Stride, Stride.Tuning, { move : { x : F32, y : F32 }, grounded : Bool, dt : F32 } -> Stride
	step = |s, t, { move, grounded, dt }| {
		tilt = Math.sqrt(move.x * move.x + move.y * move.y).min(1)
		wanted = wanted_speed(t, tilt)
		{
			heading: if tilt < t.rest {
				s.heading
			} else {
				reach = t.turn * dt * (if (grounded) 1 else t.air_turn)
				gap = wrap(Math.atan2({ x: move.y, y: move.x }) - s.heading)
				wrap(s.heading + gap.min(reach).max(-reach))
			},
			speed: if grounded {
				approach(s.speed, wanted, (if (wanted < s.speed) t.decel else t.accel) * dt)
			} else {
				approach(s.speed, wanted.max(s.speed), t.accel * t.air_accel * dt)
			},
		}
	}
}

# The stick where the walk ends and the run begins.
walk_tilt : F32
walk_tilt = 0.7

wanted_speed : Stride.Tuning, F32 -> F32
wanted_speed = |t, tilt|
	if tilt < t.rest {
		0
	} else if tilt < walk_tilt {
		t.walk * tilt / walk_tilt
	} else {
		t.walk + (t.run - t.walk) * (tilt - walk_tilt) / (1 - walk_tilt)
	}

approach : F32, F32, F32 -> F32
approach = |value, to, by| if (value < to) (value + by).min(to) else (value - by).max(to)

# The same angle in -pi to pi.
wrap : F32 -> F32
wrap = |angle| Math.atan2({ x: Math.cos(angle), y: Math.sin(angle) })

# ------------------------------------------------------------ tests

near : F32, F32 -> Bool
near = |a, b| (a - b).abs() < 0.0001

# `n` steps of 0.1 s.
steps : Stride, U64, { move : { x : F32, y : F32 }, grounded : Bool } -> Stride
steps = |s, n, { move, grounded }| if (n == 0) s else steps(s.step(Stride.tuning, { move, grounded, dt: 0.1 }), n - 1, { move, grounded })

still : { x : F32, y : F32 }
still = { x: 0, y: 0 }

forward : { x : F32, y : F32 }
forward = { x: 0, y: 1 }

running : Stride
running = steps(Stride.new(0), 10, { move: forward, grounded: True })

# Speed grows by `accel` up to `run`, and falls by `decel`.
expect near(steps(Stride.new(0), 1, { move: forward, grounded: True }).speed(), 1.2)

expect near(running.speed(), 8) and near(running.heading(), 0) and near(running.velocity().z, 8) and near(running.velocity().x, 0)

expect near(steps(running, 1, { move: still, grounded: True }).speed(), 5.6) and near(steps(running, 9, { move: still, grounded: True }).speed(), 0)

# The stick: nothing below `rest`, `walk` at 70 %, `run` at 100 % and past it.
expect [0.04, 0.35, 0.7, 0.85, 1, 3].map(|y| steps(Stride.new(0), 20, { move: { x: 0, y }, grounded: True }).speed()).map2([0, 1.25, 2.5, 5.25, 8, 8], near).all(|ok| ok)

# The heading turns by `turn`, 0.62831855 in a step, and not past the stick. +x is a quarter turn.
expect {
	right = { move: { x: 1, y: 0 }, grounded: True }
	one = steps(Stride.new(0), 1, right)
	done = steps(Stride.new(0), 10, right)
	near(one.heading(), 0.62831855) and near(done.heading(), 1.5707964) and near(done.velocity().x, 8) and near(done.velocity().z, 0)
}

# It turns the short way, also over pi.
expect {
	s = steps(Stride.new(3), 1, { move: { x: Math.sin(-3), y: Math.cos(-3) }, grounded: True })
	near(s.heading(), -3)
}

expect near(steps(Stride.new(-3), 1, { move: { x: Math.sin(2), y: Math.cos(2) }, grounded: True }).heading(), 2.6548667)

# A stick at rest keeps the heading.
expect near(steps(Stride.new(1), 3, { move: { x: 0.04, y: 0 }, grounded: True }).heading(), 1)

# In the air: a part of the turn and of the speed-up, and no slowing down.
expect {
	air = steps(Stride.new(0), 1, { move: { x: 1, y: 0 }, grounded: False })
	near(air.heading(), 0.37699113) and near(air.speed(), 0.6) and near(steps(running, 5, { move: still, grounded: False }).speed(), 8)
}

expect near(Stride.new(7).heading(), 0.7168147)
