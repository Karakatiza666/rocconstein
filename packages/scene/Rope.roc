import assets.Look
import math.Pose
import math.Quat
import math.Vec3
import Ref

## A rope between the middles of two parts of a rig, for the picture only: it pulls nothing. It is
## a straight line when its ends are `length` or more apart. When they are nearer, it hangs.
##
## A rope that pulls is a joint of `phys` between `Rig.Built.body` and another body.
Rope :: { a : Ref, b : Ref, length : F32, radius : F32, colour : U32, line : U32 }.{
	between : Ref, Ref, F32 -> Rope
	between = |a, b, length| if length > 0 {
		{ a, b, length, radius: 0.02, colour: 0xFF30_3840, line: 0 }
	} else {
		crash "Rope.between(${a.text()}, ${b.text()}): the length is above 0"
	}

	## Half the thickness.
	radius : Rope, F32 -> Rope
	radius = |r, radius_m| { ..r, radius: radius_m }

	## The colour (0xAABBGGRR).
	paint : Rope, U32 -> Rope
	paint = |r, colour| { ..r, colour }

	to_rig_part : Rope -> [RopePart(Rope)]
	to_rig_part = |r| RopePart(r)

	## Engine: the line of the rope in its `.rocl` file.
	on_line : Rope, U32 -> Rope
	on_line = |r, line| { ..r, line }

	## Engine: the rope for a message.
	text : Rope -> Str
	text = |r| "the rope from ${r.a.text()} to ${r.b.text()}${if (r.line == 0) "" else " (line ${r.line.to_str()})"}"

	## Engine: the fields, for `Rig.build`.
	parts : Rope -> { a : Ref, b : Ref, length : F32, radius : F32, colour : U32 }
	parts = |r| { a: r.a, b: r.b, length: r.length, radius: r.radius, colour: r.colour }

	## Engine: `f` for each straight piece of a rope between two points.
	pieces : { length : F32, radius : F32, colour : U32, .. }, Vec3.Vec3, Vec3.Vec3, a, (a, Look, Pose.Flat -> a) -> a
	pieces = |rope, from, to, start, f| {
		apart = Vec3.length(Vec3.sub(to, from))
		slack = rope.length * rope.length - apart * apart
		if slack <= 0 or slack.is_nan() {
			piece(rope, from, to, start, f)
		} else {
			# The drop of a parabola with this length, exact for a rope that is almost straight.
			hang(rope, from, to, 0.433 * slack.sqrt(), 0, from, start, f)
		}
	}
}

# The straight pieces of a rope that hangs.
piece_count : U64
piece_count = 8

hang : { length : F32, radius : F32, colour : U32, .. }, Vec3.Vec3, Vec3.Vec3, F32, U64, Vec3.Vec3, a, (a, Look, Pose.Flat -> a) -> a
hang = |rope, from, to, drop, i, last, out, f| if i == piece_count {
	out
} else {
	t = (i + 1).to_f32() / piece_count.to_f32()
	straight = Vec3.lerp(from, to, t)
	next = { ..straight, y: straight.y - 4 * drop * t * (1 - t) }
	hang(rope, from, to, drop, i + 1, next, piece(rope, last, next, out, f), f)
}

piece : { length : F32, radius : F32, colour : U32, .. }, Vec3.Vec3, Vec3.Vec3, a, (a, Look, Pose.Flat -> a) -> a
piece = |rope, from, to, out, f| {
	way = Vec3.sub(to, from)
	size = Vec3.length(way)
	if size < 0.0001 {
		out
	} else {
		rot = Quat.between({ x: 0, y: 1, z: 0 }, Vec3.scale(way, 1 / size))
		# Longer by the radius at each end, so that two pieces leave no gap where they meet.
		f(out, Look.box(rope.radius, size / 2 + rope.radius, rope.radius, rope.colour), Pose.flat({ pos: Vec3.lerp(from, to, 0.5), rot }))
	}
}

# ------------------------------------------------------------ tests

of_length : F32 -> { length : F32, radius : F32, colour : U32 }
of_length = |length| { length, radius: 0.01, colour: 7 }

drawn : F32, Vec3.Vec3 -> List((Look, Pose.Flat))
drawn = |length, to| Rope.pieces(of_length(length), { x: 0, y: 5, z: 0 }, to, [], |l, look, at| l.append((look, at)))

# Taut, or pulled longer than it is: one piece from end to end.
expect [4, 3].all(
	|length| match drawn(length, { x: 4, y: 5, z: 0 }) {
		[(look, at)] => (look.sy - 2.01).abs() < 0.0001 and at.x == 2 and at.y == 5 and look.colour == 7
		_ => False
	},
)

# A slack rope is about as long as its length says, hangs below its ends, and its pieces meet.
expect {
	all = drawn(4.4, { x: 4, y: 5, z: 0 })
	total = all.fold(0, |sum, (look, _)| sum + 2 * (look.sy - 0.01))
	lowest = all.fold(9, |low, (_, at)| at.y.min(low))
	all.len() == 8 and (total - 4.4).abs() < 0.05 and lowest > 3 and lowest < 4.5
}

# Both ends at one place: no NaN.
expect drawn(1, { x: 0, y: 5, z: 0 }).all(|(look, at)| look.sy.is_finite() and at.y.is_finite() and at.qw.is_finite())

# A piece of no length has no direction, and is not drawn.
expect piece(of_length(1), Vec3.zero, Vec3.zero, 0, |n, _, _| n + 1) == 0

expect Rope.between(Ref.of("a"), Ref.of("b"), 2).on_line(4).text() == "the rope from a to b (line 4)"
