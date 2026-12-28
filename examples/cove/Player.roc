import Knight
import Signals
import anim.Anim
import assets.Look
import game.Body
import game.Stride
import input.Actions
import math.Math
import math.Quat
import phys.Phys
import rb.Game
import rb.Out
import rb.Store

## The knight. Its body is a capsule, and its model stands on the lower end of the capsule.
Player := { body : Body, stride : Stride, anim : Anim, home : Phys.Pose, air : U32 }.{
	new : Phys.Pose -> Player
	new = |at| { body: Body.new(at), stride: Stride.new(0), anim: Anim.start(Knight.idle), home: at, air: 0 }

	body : Player -> Body
	body = |p| p.body

	with_body : Player, Body -> Player
	with_body = |p, b| { ..p, body: b }

	spec : Player -> Phys.Spec
	spec = |p| { ..Phys.solid(Capsule({ r: radius, half: 0.6 }), p.body.at), kind: Character }

	alive : Player -> Bool
	alive = |_| True

	pose3 : Player -> Store.Pose3
	pose3 = |{ body: { at, .. }, stride, .. }| {
		q = Quat.from_yaw(stride.heading())
		{ x: at.x, y: at.y - 0.6 - radius, z: at.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }
	}

	look : Player -> Look
	look = |_| Look.model(Knight.knight)

	anim : Player -> Anim
	anim = |p| p.anim

	## `yaw`: where the camera looks, so that up on the stick is away from it.
	step : Player, Game.Ctx(Actions(Signals.Act)), F32, Out(Signals.Ev, Signals.Cue) -> (Player, Out(Signals.Ev, Signals.Cue))
	step = |p, c, yaw, out| {
		grounded = p.body.grounded
		stick = c.input.axis2(Move)
		part = if (c.input.down(Walk)) 0.6 else 1
		(sin, cos) = (Math.sin(yaw) * part, Math.cos(yaw) * part)
		move = { x: stick.y * sin - stick.x * cos, y: stick.y * cos + stick.x * sin }
		stride = p.stride.step(tuning, { move, grounded, dt: c.dt })
		jump = if (grounded and c.input.pressed(Jump)) 5 else 0
		air = if (grounded) 0 else p.air + 1
		slash = if (c.input.pressed(Slash)) gait(p.anim, stride.speed(), air).overlay(Knight.slash, { mask: Knight.upper_body, fade: 0.1 }) else gait(p.anim, stride.speed(), air)
		moved = { ..p, stride, air, anim: slash.advance(c.dt), body: p.body.walk(stride.velocity(), jump) }
		(if (p.body.at.y < -3) { ..moved, body: p.body.do(Place(p.home)) } else moved, moved.heard(p.air, out))
	}

	heard : Player, U32, Out(Signals.Ev, Signals.Cue) -> Out(Signals.Ev, Signals.Cue)
	heard = |p, air_before, out| {
		{ x, y, z, .. } = p.body.at
		feet = { x, y: y - 1, z }
		way = { x: Math.sin(p.stride.heading()), y: 0, z: Math.cos(p.stride.heading()) }
		landed = p.air == 0 and air_before > 8
		out1 = if ((p.air == 0 and p.anim.passed(Knight.footstep)) or landed) out.cue(Footstep(feet)) else out
		out2 = if (p.anim.passed(Knight.swing)) out1.cue(Swing({ x, y, z })) else out1
		if (p.anim.passed(Knight.strike)) out2.emit(Struck({ at: { x: x + way.x * 0.9, y: y + 0.4, z: z + way.z * 0.9 }, way })) else out2
	}
}

radius : F32
radius = 0.4

# The speeds at which the feet of the two clips stand still on the ground, in m/s.
walk_pace : F32
walk_pace = 0.8

run_pace : F32
run_pace = 4.3

tuning : Stride.Tuning
tuning = { ..Stride.tuning, walk: 1.5, run: 4.5, turn: 10 }

gait : Anim, F32, U32 -> Anim
gait = |anim, speed, air|
	if air > 6 {
		anim.play(Knight.fall, 0.2)
	} else if speed > 2.2 {
		anim.play_synced(Knight.run, 0.2).at_speed(speed / run_pace)
	} else if speed > 0.1 {
		anim.play_synced(Knight.walk, 0.2).at_speed(speed / walk_pace)
	} else {
		anim.play(Knight.idle, 0.25)
	}
