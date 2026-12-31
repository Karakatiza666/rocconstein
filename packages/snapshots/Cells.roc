import core.Store
import Row

## Reads the numbers of a `Row`, in the order in which they were written.
##
##     (at, r1) = cells.pose3(256, 2)
##     (kind, _) = r1.num()
##
## What moves is read between two states (`real`, `pose`, `pose3`), and the rest from the older one of them.
Cells :: { now : List(I32), next : List(I32), at : U64, alpha : F32 }.{

	## Between a row and the row of the same thing in the next state. `alpha`: 0 is the first one.
	between : { now : List(I32), next : List(I32), alpha : F32 } -> Cells
	between = |{ now, next, alpha }| { now, next, at: 0, alpha }

	of : List(I32) -> Cells
	of = |now| { now, next: now, at: 0, alpha: 0 }

	int : Cells -> (I32, Cells)
	int = |c| (c.now.get(c.at) ?? 0, { ..c, at: c.at + 1 })

	num : Cells -> (U32, Cells)
	num = |c| {
		(n, rest) = c.int()
		(n.to_u32_wrap(), rest)
	}

	flag : Cells -> (Bool, Cells)
	flag = |c| {
		(n, rest) = c.int()
		(n != 0, rest)
	}

	real : Cells, F32 -> (F32, Cells)
	real = |c, per| (mix(c, c.at, c.alpha) / per, { ..c, at: c.at + 1 })

	exact : Cells -> (F32, Cells)
	exact = |c| {
		(n, rest) = c.num()
		(F32.from_bits(n), rest)
	}

	## A thing that is more than `far` away along an axis in the next state has jumped, and stays until
	## then.
	pose3 : Cells, F32, F32 -> (Store.Pose3, Cells)
	pose3 = |c, per, far| {
		jumped = [0, 1, 2].any(|i| is_far(c, c.at + i, per * far))
		alpha = if (jumped) 0 else c.alpha
		at = |i| mix(c, c.at + i, alpha)
		next = |i| (c.next.get(c.at + i) ?? 0).to_f32()
		dot = [3, 4, 5, 6].fold(0.F32, |sum, i| sum + mix(c, c.at + i, 0) * next(i))
		# The short way round.
		turn = |i| mix(c, c.at + i, 0) * (1 - alpha) + next(i) * (if (dot < 0) -alpha else alpha)
		(qx, qy, qz, qw) = (turn(3), turn(4), turn(5), turn(6))
		size = (qx * qx + qy * qy + qz * qz + qw * qw).sqrt()
		turned = if (size > 0) { qx: qx / size, qy: qy / size, qz: qz / size, qw: qw / size } else { qx: 0, qy: 0, qz: 0, qw: 1 }
		({ x: at(0) / per, y: at(1) / per, z: at(2) / per, qx: turned.qx, qy: turned.qy, qz: turned.qz, qw: turned.qw }, { ..c, at: c.at + 7 })
	}

	pose : Cells, F32, F32 -> (Store.Pose, Cells)
	pose = |c, per, far| {
		jumped = [0, 1].any(|i| is_far(c, c.at + i, per * far))
		alpha = if (jumped) 0 else c.alpha
		({ x: mix(c, c.at, alpha) / per, y: mix(c, c.at + 1, alpha) / per, angle: mix(c, c.at + 2, alpha) / 1000 }, { ..c, at: c.at + 3 })
	}
}

mix : Cells, U64, F32 -> F32
mix = |c, i, alpha| {
	a = (c.now.get(i) ?? 0).to_f32()
	a + ((c.next.get(i) ?? 0).to_f32() - a) * alpha
}

is_far : Cells, U64, F32 -> Bool
is_far = |c, i, far| ((c.next.get(i) ?? 0).to_f32() - (c.now.get(i) ?? 0).to_f32()).abs() > far

expect {
	(x, r1) = Cells.between({ now: [100, 5, 0x3FC0_0000], next: [200, 9, 0], alpha: 0.25 }).real(100)
	(n, r2) = r1.num()
	(e, r3) = r2.exact()
	(none, _) = r3.int()
	x == 1.25 and n == 5 and e == 1.5 and none == 0
}

# Halfway between two places and two turns, whose quaternions have other signs.
expect {
	a = Row.empty.pose3({ x: 0, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }, 100).done()
	b = [100, 200, 300, 0, -1000, 0, 0]
	(p, _) = Cells.between({ now: a, next: b, alpha: 0.5 }).pose3(100, 5)
	(back, _) = Cells.between({ now: b, next: [100, 200, 300, 0, 1000, 0, 0], alpha: 0.5 }).pose3(100, 5)
	p.x == 0.5 and p.y == 1 and p.z == 1.5 and (p.qw - 0.70710677).abs() < 0.0001 and (p.qy + 0.70710677).abs() < 0.0001 and back.qy == -1
}

# A thing that jumped does not fly over the map.
expect {
	c = |far| Cells.between({ now: [0, 0, 0, 0, 0, 0, 1000], next: [900, 0, 0, 0, 0, 0, 1000], alpha: 0.5 }).pose3(100, far)
	(jumped, _) = c(5)
	(flew, _) = c(10)
	jumped.x == 0 and flew.x == 4.5
}

expect {
	(p, _) = Cells.between({ now: [0, 0, 0], next: [100, 200, 1000], alpha: 0.5 }).pose(100, 5)
	p == { x: 0.5, y: 1, angle: 0.5 }
}
