import Hills
import Knight
import Props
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
import stream.Grid
import stream.Zone

## The walker, and the crates that lie on the land.
Things :: [].{
	Emits : Out(Signals.Ev, Signals.Cue)

	Walker := { body : Body, stride : Stride, anim : Anim, air : U32 }.{

		## On the ground at (x, z).
		new : U64, F32, F32 -> Walker
		new = |seed, x, z| { body: Body.new({ ..Phys.identity, x, y: Hills.ground(seed, x, z) + 1.1, z }), stride: Stride.new(0), anim: Anim.start(Knight.idle), air: 0 }

		body : Walker -> Body
		body = |p| p.body

		with_body : Walker, Body -> Walker
		with_body = |p, b| { ..p, body: b }

		spec : Walker -> Phys.Spec
		spec = |p| { ..Phys.solid(Capsule({ r: radius, half: 0.6 }), p.body.at), kind: Character }

		alive : Walker -> Bool
		alive = |_| True

		pose3 : Walker -> Store.Pose3
		pose3 = |{ body: { at, .. }, stride, .. }| {
			q = Quat.from_yaw(stride.heading())
			{ x: at.x, y: at.y - 0.6 - radius, z: at.z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }
		}

		look : Walker -> Look
		look = |_| Look.model(Knight.knight)

		anim : Walker -> Anim
		anim = |p| p.anim

		## `yaw`: where the camera looks. `stick`: where the player goes, seen from the camera.
		step : Walker, Game.Ctx(Actions(Signals.Act)), { yaw : F32, stick : { x : F32, y : F32 } }, Things.Emits -> (Walker, Things.Emits)
		step = |p, c, { yaw, stick }, out| {
			grounded = p.body.grounded
			part = if (c.input.down(Walk)) 0.6 else 1
			(sin, cos) = (Math.sin(yaw) * part, Math.cos(yaw) * part)
			move = { x: stick.y * sin - stick.x * cos, y: stick.y * cos + stick.x * sin }
			stride = p.stride.step(tuning, { move, grounded, dt: c.dt })
			air = if (grounded) 0 else p.air + 1
			jump = if (grounded and c.input.pressed(Jump)) 5 else 0
			({ stride, air, anim: gait(p.anim, stride.speed(), air).advance(c.dt), body: p.body.walk(stride.velocity(), jump) }, out)
		}
	}

	## A crate belongs to the cell `home` that brought it.
	Crate := { body : Body, home : U64, gone : Bool }.{
		body : Crate -> Body
		body = |c| c.body

		with_body : Crate, Body -> Crate
		with_body = |c, b| { ..c, body: b }

		spec : Crate -> Phys.Spec
		spec = |c| Phys.solid(Box({ hx: 0.5, hy: 0.5, hz: 0.5 }), c.body.at)

		alive : Crate -> Bool
		alive = |c| !c.gone

		pose3 : Crate -> Store.Pose3
		pose3 = |c| c.body.at

		look : Crate -> Look
		look = |_| Look.model(Props.crate)

		## A crate goes with the cell that brought it, and with the ground below it.
		step : Crate, Game.Ctx(i), Zone, Things.Emits -> (Crate, Things.Emits)
		step = |c, _, zone, out| {
			stays = zone.live(Grid.from_key(c.home)) and zone.live_at(c.body.at.x, c.body.at.z)
			({ ..c, gone: !stays }, out)
		}
	}

	## The crates of a cell: a heap of three in some cells, always the same ones.
	crates_of : U64, Grid.Cell -> List(Things.Crate)
	crates_of = |seed, cell| {
		home = Grid.key(cell)
		pick = home.bitwise_xor(seed).times_wrap(0x9E37_79B9_7F4A_7C15).shr_zf_wrap(40)
		if pick % 3 != 0 {
			return []
		}
		(x, z) = (cell.x.to_f32() * Hills.edge + 6 + (pick // 3 % 20).to_f32(), cell.z.to_f32() * Hills.edge + 6 + (pick // 60 % 20).to_f32())
		crate = |dx, dy| { body: Body.new({ ..Phys.identity, x: x + dx, y: Hills.ground(seed, x + dx, z) + 0.55 + dy, z }), home, gone: False }
		[crate(0, 0), crate(1.3, 0), crate(0.6, 1.05)]
	}
}

radius : F32
radius = 0.4

tuning : Stride.Tuning
tuning = { ..Stride.tuning, walk: 1.5, run: 6, turn: 8 }

gait : Anim, F32, U32 -> Anim
gait = |anim, speed, air|
	if air > 12 {
		anim.play(Knight.fall, 0.2)
	} else if speed > 2.2 {
		anim.play_paced(Knight.run, { speed, fade: 0.2 })
	} else if speed > 0.1 {
		anim.play_paced(Knight.walk, { speed, fade: 0.2 })
	} else {
		anim.play(Knight.idle, 0.25)
	}
