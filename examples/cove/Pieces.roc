import Arena
import Props
import Signals
import assets.Look
import draw.Models
import game.Body
import game.Joint
import math.Math
import math.Quat
import math.Vec3
import phys.Phys
import rb.Game
import rb.Out
import rb.Store

## The things that move: crates, lamps, the raft and the coins.
Pieces :: [].{
	Emits : Out(Signals.Ev, Signals.Cue)

	## A strike of the sword in this step.
	Blow : [NoBlow, Blow({ at : Signals.Vec, way : Signals.Vec })]

	## A crate, or a lamp. Its rope goes to `hook` until it breaks.
	Loose := { body : Body, spec : Phys.Spec, look : Look, joint : [Free, Hangs({ joint : Joint, hook : Vec3.Vec3 })] }.{
		encoder_for : _
		parser_for : _

		body : Loose -> Body
		body = |l| l.body

		with_body : Loose, Body -> Loose
		with_body = |l, b| { ..l, body: b }

		spec : Loose -> Phys.Spec
		spec = |l| l.spec

		pose3 : Loose -> Store.Pose3
		pose3 = |l| l.body.at

		alive : Loose -> Bool
		alive = |l| l.body.at.y > -8

		look : Loose -> Look
		look = |l| l.look

		## A strike in reach pushes the thing.
		step : Loose, Game.Ctx(i), Pieces.Blow, Pieces.Emits -> (Loose, Pieces.Emits)
		step = |l, _, blow, out|
			match blow {
				Blow({ at, way }) if near(at, l.body.at, 1.1) => {
					m = l.mass()
					({ ..l, body: l.body.do(Kick({ ix: way.x * 4 * m, iy: 2 * m, iz: way.z * 4 * m })) }, out.cue(Knock(at)))
				}
				_ => (l, out)
			}

		hang : Loose, Phys.Joint, Phys.Pose -> Loose
		hang = |l, joint, { x, y, z, .. }| { ..l, joint: Hangs({ joint: Joint.of(joint), hook: { x, y, z } }) }

		## A new rope to the same hook, such as after a load.
		rehang : Loose, Phys.Joint -> Loose
		rehang = |l, joint|
			match l.joint {
				Hangs({ hook, .. }) => { ..l, joint: Hangs({ joint: Joint.of(joint), hook }) }
				Free => l
			}

		## The rope `broken` broke. Its lamp falls.
		fall : Loose, Phys.Joint -> Loose
		fall = |l, broken|
			match l.joint {
				Hangs({ joint, .. }) if joint.handle() == broken => { ..l, joint: Free }
				_ => l
			}

		## The rope of a lamp that is drawn at `at`.
		draw_rope : Models, Store.Id, Loose, Store.Pose3 -> Models
		draw_rope = |models, _, l, at|
			match l.joint {
				Hangs({ hook, .. }) => {
					up = Quat.rotate({ x: 0, y: rope_end, z: 0 }, { x: at.qx, y: at.qy, z: at.qz, w: at.qw })
					top = Vec3.add({ x: at.x, y: at.y, z: at.z }, up)
					way = Vec3.sub(hook, top)
					length = Vec3.length(way)
					q = Quat.between({ x: 0, y: 1, z: 0 }, Vec3.normalize(way))
					middle = Vec3.add(top, Vec3.scale(way, 0.5))
					models.one(Look.box(0.015, length / 2, 0.015, 0xFF30_4050), { x: middle.x, y: middle.y, z: middle.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w })
				}
				Free => models
			}

		is_lamp : Loose -> Bool
		is_lamp = |l| l.look.model == Props.lamp.id

		# All loose things are boxes of density 1.
		mass : Loose -> F32
		mass = |l|
			match l.spec.shape {
				Box({ hx, hy, hz }) => 8 * hx * hy * hz
				_ => 1
			}
	}

	crate : Phys.Spec -> Pieces.Loose
	crate = |spec| { body: Body.new(spec.at), spec, look: Look.model(Props.crate), joint: Free }

	## A lamp below `hook`, without its rope yet.
	lamp : Phys.Pose -> Pieces.Loose
	lamp = |hook| {
		spec = { ..Phys.solid(Box({ hx: 0.22, hy: 0.28, hz: 0.22 }), { ..hook, y: hook.y - 1 }), report: True }
		{ body: Body.new(spec.at), spec, look: Look.model(Props.lamp), joint: Free }
	}

	raft : Phys.Spec, F32 -> Pieces.Raft
	raft = |spec, to| { body: Body.new(spec.at), spec, to, time: 0 }

	## The rope from the top of a lamp to its hook. A hard pull breaks it.
	rope : Phys.Body, Phys.Pose -> Phys.JointSpec
	rope = |held, hook| {
		a: held,
		b: World,
		on_a: { ..Phys.identity, y: rope_end },
		on_b: hook,
		kind: Rope({ min: 0, max: 0.65, spring: Hard }),
		collide: False,
		break_at: Impulse(0.09),
	}

	## The raft goes from one end to the other and back.
	Raft := { body : Body, spec : Phys.Spec, to : F32, time : F32 }.{
		encoder_for : _
		parser_for : _

		body : Raft -> Body
		body = |r| r.body

		with_body : Raft, Body -> Raft
		with_body = |r, b| { ..r, body: b }

		spec : Raft -> Phys.Spec
		spec = |r| r.spec

		pose3 : Raft -> Store.Pose3
		pose3 = |r| r.body.at

		alive : Raft -> Bool
		alive = |_| True

		look : Raft -> Look
		look = |_| Look.model(Props.raft)

		step : Raft, Game.Ctx(i) -> Raft
		step = |r, c| {
			from = r.spec.at.x
			part = 0.5 - 0.5 * Math.cos(r.time * 0.6)
			{ ..r, time: r.time + c.dt, body: r.body.do(Place({ ..r.spec.at, x: from + (r.to - from) * part })) }
		}
	}

	Coin := { at : Phys.Pose, turn : F32, taken : Bool }.{
		encoder_for : _
		parser_for : _

		pose3 : Coin -> Store.Pose3
		pose3 = |c| {
			q = Quat.from_yaw(c.turn)
			{ x: c.at.x, y: c.at.y + 0.08 * Math.sin(c.turn), z: c.at.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }
		}

		alive : Coin -> Bool
		alive = |c| !c.taken

		look : Coin -> Look
		look = |_| Look.model(Props.coin)

		step : Coin, Game.Ctx(i), Phys.Pose, Pieces.Emits -> (Coin, Pieces.Emits)
		step = |c, ctx, player, out|
			if near(c.at, player, 0.9) {
				({ ..c, taken: True }, out.emit(Found).cue(Coin({ x: c.at.x, y: c.at.y, z: c.at.z })))
			} else {
				({ ..c, turn: c.turn + 2.5 * ctx.dt }, out)
			}
	}
}

# Where the rope is tied, above the middle of a lamp.
rope_end : F32
rope_end = 0.35

near : { x : F32, y : F32, z : F32, .. }, { x : F32, y : F32, z : F32, .. }, F32 -> Bool
near = |a, b, reach| {
	(x, y, z) = (a.x - b.x, a.y - b.y, a.z - b.z)
	x * x + y * y + z * z < reach * reach
}
