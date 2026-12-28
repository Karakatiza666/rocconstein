import Labels
import Signals
import Streets
import assets.Look
import draw.Pen
import math.Math
import math.Quat
import phys.Phys
import rb.Game
import rb.Out
import rb.Store
import scene.Do
import scene.Ref

## The guard. Its plan walks from post to post. When it sees the player, it calls, waits a
## moment and follows until the player is far away. Then it walks to the next post.
Guard := { x : F32, z : F32, yaw : F32, alert : Bool, plan : Do.Cursor }.{
	alive : Guard -> Bool
	alive = |_| True

	new : {} -> Guard
	new = |_| {
		at = Streets.streets.pose(Streets.names.post_a)
		{ x: at.x, z: at.z, yaw: 0, alert: False, plan: patrol.start() }
	}

	pose3 : Guard -> Store.Pose3
	pose3 = |g| {
		q = Quat.from_yaw(g.yaw)
		{ x: g.x, y: 0.75, z: g.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }
	}

	look : Guard -> Look
	look = |g| Look.box(0.3, 0.75, 0.22, if (g.alert) 0xFF30_30E0 else 0xFF40_4040)

	## What the guard calls, over its head while it is on alert.
	draw3 : Guard, Pen, Store.Pose3 -> Pen
	draw3 = |g, pen, at| if (g.alert) Labels.outlined(pen, Labels.call({}), Labels.yellow, { x: at.x, y: 2, z: at.z }) else pen

	step : Guard, Game.Ctx(i), Phys.Pose, Out(Signals.Ev, Signals.Cue) -> (Guard, Out(Signals.Ev, Signals.Cue))
	step = |guard, c, player, out| {
		(g, out2, cursor) = patrol.run(guard.plan, { dt: c.dt, facts: { player, dt: c.dt } }, guard, out, act)
		({ ..g, plan: cursor }, out2)
	}
}

# `Walk` goes to a place, a name of the level in the constant.
Job(p) : [Call, Follow, Walk(p)]

Facts : { player : Phys.Pose, dt : F32 }

sight : F32
sight = 5

lost : F32
lost = 9

act : Guard, Out(Signals.Ev, Signals.Cue), Job(Phys.Pose), { facts : Facts, ran : U32 } -> (Guard, Out(Signals.Ev, Signals.Cue), Do.Answer)
act = |g, out, job, { facts, .. }| {
	far = distance(g, facts.player.x, facts.player.z)
	match job {
		Call => ({ ..g, alert: True }, out.emit(Halted), Done)
		Follow =>
			if far > lost {
				({ ..g, alert: False }, out, Done)
			} else {
				(if (far > 1.5) toward(g, facts.player.x, facts.player.z, 3 * facts.dt) else g, out, Busy)
			}
		Walk(to) => {
			there = distance(g, to.x, to.z) < 0.1
			# The walk gives way when the guard sees the player, so the plan goes to the chase.
			(if (there) g else toward(g, to.x, to.z, 1.6 * facts.dt), out, if (far < sight) Failed else if (there) Done else Busy)
		}
	}
}

distance : Guard, F32, F32 -> F32
distance = |g, x, z| {
	(dx, dz) = (x - g.x, z - g.z)
	Math.sqrt(dx * dx + dz * dz)
}

toward : Guard, F32, F32, F32 -> Guard
toward = |g, x, z, most| {
	(dx, dz) = (x - g.x, z - g.z)
	far = Math.sqrt(dx * dx + dz * dz)
	part = if (far > most) most / far else 1
	{ ..g, x: g.x + dx * part, z: g.z + dz * part, yaw: Math.atan2({ x: dz, y: dx }) }
}

# One leg of the round: walk to the post, or else chase the player that was seen on the way.
leg : Ref -> Do(Job(Ref))
leg = |post|
	Do.first({}).steps([
		Do.act(Walk(post)),
		Do.seq({}).steps([Do.act(Call), Do.wait(1), Do.act(Follow)]),
	])

placed : Job(Ref) -> Job(Phys.Pose)
placed = |job|
	match job {
		Walk(post) => Walk(Streets.streets.pose(post))
		Call => Call
		Follow => Follow
	}

patrol : Do.Plan(Job(Phys.Pose))
patrol = Do.loop({}).steps([leg(Streets.names.post_b), leg(Streets.names.post_c), leg(Streets.names.post_d), leg(Streets.names.post_a)]).map(placed).build()
