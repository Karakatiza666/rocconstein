import math.Math
import rb.Store
import Troop

## A figure as the 8 words that the shader reads (troops.wgsl). The place of its clips in the
## table of the frame is not known to a step, so `clip` and `from` are the ids of the handles.
##
## | Word | Content |
## | --- | --- |
## | 0 to 2 | the position |
## | 3 | the turn around y as the tangent of a quarter of the angle, snorm16. Then the speeds of the two clips in 1/32, a byte each |
## | 4 | the colour of the team, and the length of the fade in 1/100 s |
## | 5 | the numbers of the two clips in the table, a byte each. Then x and z of the turn, 2 x snorm8 |
## | 6 | the time at which the fade started |
## | 7 | the times of the two clips at that moment, 2 x 15 bits in 1/512 s. The highest bit of each is 1 for a clip that ends |
Row := { x : F32, y : F32, z : F32, turn : U32, tint : U32, lean : U32, turned : F32, times : U32, clip : U32, from : U32, model : U32 }.{
	is_eq : _
	encoder_for : _
	parser_for : _

	bytes : U64
	bytes = 32

	of : Troop, Store.Pose3 -> Row
	of = |troop, at| {
		p = troop.parts()
		# Both signs of a quaternion are one turn. With w at least 0, the tangent is from -1 to 1.
		sign = if (at.qw < 0) -1 else 1
		upright = Math.sqrt(at.qy * at.qy + at.qw * at.qw)
		turn = if (upright > 0) sign * at.qy / (upright + sign * at.qw) else 0
		speeds = speed(p.now.rate).bitwise_or(speed(p.was.rate).shl_wrap(8))
		{
			x: at.x,
			y: at.y,
			z: at.z,
			turn: snorm(turn, 32767, 0xFFFF).bitwise_or(speeds.shl_wrap(16)),
			tint: p.colour.bitwise_and(0xFF_FFFF).bitwise_or((p.fade * 100 + 0.5).to_u32_wrap().shl_wrap(24)),
			lean: snorm(sign * at.qx, 127, 0xFF).shl_wrap(16).bitwise_or(snorm(sign * at.qz, 127, 0xFF).shl_wrap(24)),
			turned: p.turned,
			times: moment(p.now).bitwise_or(moment(p.was).shl_wrap(16)),
			clip: p.now.clip,
			from: p.was.clip,
			model: p.model,
		}
	}

	## The words behind the first three. `clip` and `from` are the numbers in the table.
	lean_with : Row, U32, U32 -> U32
	lean_with = |r, clip, from| r.lean.bitwise_or(clip).bitwise_or(from.shl_wrap(8))
}

speed : F32 -> U32
speed = |x| (x * 32 + 0.5).max(0).min(255).to_u32_wrap()

moment : Troop.Part -> U32
moment = |p| (p.time * 512 + 0.5).max(0).min(32767).to_u32_wrap().bitwise_or(if (p.once) 0x8000 else 0)

snorm : F32, F32, U32 -> U32
snorm = |x, most, mask| {
	size = (x.abs().min(1) * most + 0.5).to_u32_wrap()
	if (x < 0) (0.U32).minus_wrap(size).bitwise_and(mask) else size
}

# ---- Tests

expect snorm(-1, 127, 0xFF) == 0x81 and snorm(0.5, 32767, 0xFFFF) == 16384 and snorm(2, 127, 0xFF) == 127

test_row : { x : F32, y : F32, z : F32, w : F32 } -> Row
test_row = |q| {
	troop = Troop.start({ id: 5 }, { id: 65537, seconds: 2, loops: Bool.True }, 1).team(0xFF11_2233).play({ id: 65538, seconds: 1, loops: Bool.False }, { now: 2, fade: 0.25 })
	Row.of(troop, { x: 1, y: 2, z: 3, qx: q.x, qy: q.y, qz: q.z, qw: q.w })
}

# The angle of a turn around y from its word, as the shader reads it: y and w.
turn_back : Row -> (F32, F32)
turn_back = |r| {
	half = r.turn.bitwise_and(0xFFFF)
	t = (if (half > 32767) half.to_f32() - 65536 else half.to_f32()) / 32767
	(2 * t / (1 + t * t), (1 - t * t) / (1 + t * t))
}

# The words of a figure, and turns by a quarter, by a half, and by the other quaternion of a turn.
expect {
	r = test_row({ x: 0, y: 0.6, z: 0, w: 0.8 })
	near = |(y, w), (a, b)| (y - a).abs() < 0.0001 and (w - b).abs() < 0.0001
	r.tint == 0x1911_2233 and r.turned == 2 and r.times == 0x0200_8000 and r.turn.shr_zf_wrap(16) == 0x2020 and r.clip == 65538 and r.from == 65537 and r.model == 5
		and near(turn_back(r), (0.6, 0.8))
		and near(turn_back(test_row({ x: 0, y: -1, z: 0, w: 0 })), (-1, 0))
		and near(turn_back(test_row({ x: 0, y: -0.6, z: 0, w: -0.8 })), (0.6, 0.8))
}

# Each clip has its own speed: 0.5 for the one before, and 1 for the new one.
expect {
	slow = Troop.start({ id: 5 }, { id: 65537, seconds: 2, loops: Bool.True, pace: 2 }, 0).play_paced({ id: 65537, seconds: 2, loops: Bool.True, pace: 2 }, { speed: 1, now: 1, fade: 0 })
	both = slow.play({ id: 65538, seconds: 1, loops: Bool.False }, { now: 2, fade: 0.25 })
	Row.of(both, { x: 0, y: 0, z: 0, qx: 0, qy: 0, qz: 0, qw: 1 }).turn == 0x1020_0000
}

# A figure on a slope keeps x and z of its turn, with the sign of the turn.
expect test_row({ x: 0.5, y: 0, z: -0.25, w: -0.8 }).lean_with(3, 9) == 0x20C0_0903 and test_row({ x: 0.5, y: 0, z: -0.25, w: 0.8 }).lean == 0xE040_0000
