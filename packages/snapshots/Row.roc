import core.Store

## The numbers of one thing in a state: what `shows` writes. All are whole numbers of 32 bits, so a number
## that did not change since the last state costs nothing, and a small change one byte.
##
##     |row, t| row.pose3(t.pose3(), 256).num(t.kind)
##
## `Cells` reads them in the same order.
Row :: { cells : List(I32) }.{

	empty : Row
	empty = { cells: [] }

	of : List(I32) -> Row
	of = |cells| { cells: cells }

	done : Row -> List(I32)
	done = |row| row.cells

	int : Row, I32 -> Row
	int = |row, n| { cells: row.cells.append(n) }

	num : Row, U32 -> Row
	num = |row, n| row.int(n.to_i32_wrap())

	flag : Row, Bool -> Row
	flag = |row, on| row.int(if (on) 1 else 0)

	## A number in steps of `1 / per`. What is no number, or too large for 32 bits, becomes 0. `per` of 256
	## is 4 mm for a length in metres.
	real : Row, F32, F32 -> Row
	real = |row, x, per| row.int((x * per).round_to_i32_try() ?? 0)

	## All bits of a number, up to 5 bytes for each change. For the own figure, which must be the same on
	## both machines.
	exact : Row, F32 -> Row
	exact = |row, x| row.num(x.to_bits())

	## A place in steps of `1 / per`, and a turn.
	pose3 : Row, Store.Pose3, F32 -> Row
	pose3 = |row, p, per| {
		# The same turn has two quaternions. One of them keeps the changes small.
		sign = if (p.qw < 0) -1 else 1
		placed = row.real(p.x, per).real(p.y, per).real(p.z, per)
		placed.real(p.qx * sign, turn_per).real(p.qy * sign, turn_per).real(p.qz * sign, turn_per).real(p.qw * sign, turn_per)
	}

	pose : Row, Store.Pose, F32 -> Row
	pose = |row, p, per| row.real(p.x, per).real(p.y, per).real(p.angle, turn_per)
}

turn_per : F32
turn_per = 1000

expect Row.empty.real(1.5, 256).num(7).flag(True).int(-2).done() == [384, 7, 1, -2]
expect Row.empty.real(F32.nan, 256).real(F32.infinity, 1).real(3e9, 1).done() == [0, 0, 0]
expect Row.empty.pose3({ x: 1, y: 2, z: 3, qx: 0.6, qy: 0, qz: 0, qw: -0.8 }, 10).done() == [10, 20, 30, -600, 0, 0, 800]
