import Labels
import assets.Look
import draw.Pen
import math.Math
import math.Quat
import rb.Game
import rb.Store

## A townsperson, who walks around a house again and again. `name` is the number of the name.
Person := { cx : F32, cz : F32, rx : F32, rz : F32, way : F32, speed : F32, name : U64 }.{
	alive : Person -> Bool
	alive = |_| True

	## `way`: how far the person has walked, from the corner at -x and -z, to +x first.
	pose3 : Person -> Store.Pose3
	pose3 = |p| {
		(wide, deep) = (2 * p.rx, 2 * p.rz)
		w = p.way
		(x, z, yaw) =
			if w < wide {
				(w - p.rx, 0 - p.rz, 1.5707964)
			} else if w < wide + deep {
				(p.rx, w - wide - p.rz, 0)
			} else if w < 2 * wide + deep {
				(p.rx - (w - wide - deep), p.rz, -1.5707964)
			} else {
				(0 - p.rx, p.rz - (w - 2 * wide - deep), 3.1415927)
			}
		q = Quat.from_yaw(yaw)
		{ x: p.cx + x, y: 0.6 + 0.05 * Math.sin(w * 7).abs(), z: p.cz + z, qx: q.x, qy: q.y, qz: q.z, qw: q.w }
	}

	look : Person -> Look
	look = |p| if (p.name.rem_by(3) == 0) Look.box(0.22, 0.6, 0.16, 0xFF50_90E0) else if (p.name.rem_by(3) == 1) Look.box(0.22, 0.6, 0.16, 0xFF80_C060) else Look.box(0.22, 0.6, 0.16, 0xFFC0_80D0)

	## The name over the head.
	draw3 : Person, Pen, Store.Pose3 -> Pen
	draw3 = |p, pen, at| Labels.outlined(pen, Labels.name(p.name), Labels.white, { x: at.x, y: 1.55, z: at.z })

	step : Person, Game.Ctx(i) -> Person
	step = |p, c| {
		round = 4 * (p.rx + p.rz)
		way = p.way + p.speed * c.dt
		{ ..p, way: if (way >= round) way - round else way }
	}
}
