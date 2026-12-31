import anim.Pose
import Bones
import Glb exposing [View]
import Scene
import Space exposing [Place, Turn, Vec]
import Tree

## The animations of a file as poses at equal times.
Clips :: [].{

	## `keys` has 16 bytes for each joint of each pose (the README of `anim`). `poses` has the
	## same places before the rounding, a list for each joint.
	Clip : { seconds : F32, samples : U64, extent : F32, keys : List(U8), poses : List(List(Place)) }

	## Keys of all clips of a file: 32 MiB.
	max_keys : U64
	max_keys = 2_097_152

	## Which nodes an animation moves.
	moved : Glb.Doc, Scene -> List(Bool)
	moved = |doc, scene| doc.json.get("animations").items().fold(
		List.repeat(Bool.False, doc.json.get("nodes").items().len()),
		|marks, animation| animation.get("channels").items().fold(
			marks,
			|list, channel| match channel.get("target").get("node").whole() {
				Ok(i) if i < list.len() and path_of(channel) != Other and scene.order().len() > 0 => list.set(i, Bool.True) ?? []
				_ => list
			},
		),
	)

	## The clip of an animation: `rate` poses in each second, and one at the end. The last pose of
	## a clip that loops is the first one.
	read : Glb.Doc, Scene, Bones, Tree, { rate : F64, loops : Bool, keys_left : U64 } -> Try(Clips.Clip, [Refused(Str)])
	read = |doc, scene, bones, animation, { rate, loops, keys_left }| {
		joints = bones.joints()
		samplers = animation.get("samplers").items()
		var $channels = []
		var $end = 0.F64
		var $times = 0.U64
		for channel in animation.get("channels").items() {
			path = path_of(channel)
			node = channel.get("target").get("node").whole() ?? Scene.none
			if path != Other and joints.any(|j| j.node == node) {
				track = track_of(doc, samplers, channel, path)?
				$times = $times + track.times.count
				if $times > max_times {
					return Err(Refused("it has more than ${max_times.to_str()} keys"))
				}
				check_times(track.times)?
				$end = $end.max(Glb.at(track.times, track.times.count - 1, 0))
				$channels = $channels.append({ node, path, track })
			}
		}
		# Without this check, one key far away gives poses without end.
		if $end > 3600 {
			return Err(Refused("it is longer than an hour"))
		}
		steps = ($end * rate - 0.001).ceiling_to_u64_try() ?? 0
		samples = steps + 1
		if samples * joints.len() > keys_left {
			return Err(Refused("the animations of the file have more than ${Clips.max_keys.to_str()} keys, which is ${rate.to_str()} poses a second for each joint"))
		}
		channels = $channels
		seconds = $end
		poses = joints.map_try(|j| column(scene, j, channels, { seconds, steps, loops }))?
		extent = reach_of(poses)
		Ok({ seconds: seconds.to_f32_wrap(), samples, extent, keys: keys_of(poses, samples, extent), poses })
	}

	## The keys of a clip for a crowd. Each joint is a root, and its key takes a vertex from the
	## rest pose straight to the pose, so a shader needs no other joint and no rest pose.
	flat : Clips.Clip, Bones -> { keys : List(U8), extent : F32 }
	flat = |clip, bones| {
		joints = bones.joints()
		undo = joints.map(|j| Space.inverse(j.rest))
		rows = List.repeat({}, clip.samples).map_with_index(|_, k| List.map2(places_at(clip, joints, k), undo, Space.compose))
		poses = joints.map_with_index(|_, j| rows.map(|row| row.get(j) ?? Space.here))
		extent = reach_of(poses)
		{ keys: keys_of(poses, clip.samples, extent), extent }
	}

	## The largest distance of a vertex from the origin of the model in any pose.
	radius : Clips.Clip, Bones, List(Bones.Hull) -> F64
	radius = |clip, bones, hulls| {
		joints = bones.joints()
		var $most = 0.F64
		var $k = 0.U64
		while $k < clip.samples {
			for (place, hull) in List.map2(places_at(clip, joints, $k), hulls, |p, h| (p, h)) {
				if hull.far >= 0 {
					$most = $most.max(Space.length({ x: place.x, y: place.y, z: place.z }) + hull.far * place.s)
				}
			}
			$k = $k + 1
		}
		$most
	}

	## The speed over the ground, in units of the model for each second, at which the feet of a
	## clip that stays in place do not slide. 0 if nothing walks: a clip that stands still, one
	## that moves the model itself, or a file without a mesh.
	##
	## Between two poses, the lowest corner of the boxes stands on the ground, if it is close to
	## the lowest point of the whole clip. Most of these moves go one way, and those of a foot
	## that swings forward go the other way. In a run, both feet are in the air for a time and
	## almost still, so moves slower than half of the fast ones do not count. The pace is the
	## middle one of the others.
	pace : Clips.Clip, Bones, List(Bones.Hull) -> F64
	pace = |clip, bones, hulls| pace_of(clip, bones.joints(), hulls)
}

pace_of : Clips.Clip, List(Bones.Joint), List(Bones.Hull) -> F64
pace_of = |clip, joints, hulls| {
	boxes = List.map2(joints, hulls, |j, h| if (h.low.x <= h.high.x) corners(Space.inverse(j.rest), h) else [])
	corners_at = |k| List.map2(places_at(clip, joints, k), boxes, |place, box| box.map(|c| Space.apply(place, c))).join()
	first = corners_at(0)
	height = |points, start, pick| points.fold(start, |y, p| pick(y, p.y))
	top = height(first, 0 - far_away, |a, b| a.max(b))
	var $floor = height(first, far_away, |a, b| a.min(b))
	var $before = first
	var $steps = []
	var $k = 1.U64
	while $k < clip.samples {
		after = corners_at($k)
		$floor = height(after, $floor, |a, b| a.min(b))
		start = { high: far_away, sum: far_away, x: 0, z: 0 }
		$steps = $steps.append(List.map2($before, after, |a, b| (a, b)).fold(start, |low, (a, b)| if (a.y + b.y < low.sum) { high: a.y.max(b.y), sum: a.y + b.y, x: b.x - a.x, z: b.z - a.z } else low))
		$before = after
		$k = $k + 1
	}
	seconds = clip.seconds.to_f64() / (clip.samples - 1).to_f64()
	# A closure below must not capture a `var`.
	floor = $floor
	tall = top - floor
	slow = 0.05 * tall
	size = |s| Space.length({ x: s.x, y: 0, z: s.z })
	stands = $steps.keep_if(|s| s.high <= floor + 0.05 * tall)
	moves = stands.map(|s| { x: s.x / seconds, z: s.z / seconds }).keep_if(|v| size(v) > slow)
	votes = moves.fold({ x: 0, z: 0 }, |sum, v| { x: sum.x + v.x / size(v), z: sum.z + v.z / size(v) })
	if moves.len() * 10 < clip.samples or size(votes) == 0 {
		return 0
	}
	speeds = moves.map(|v| (v.x * votes.x + v.z * votes.z) / size(votes)).keep_if(|v| v > 0)
	fast = part_of(speeds, 3)
	part_of(speeds.keep_if(|v| v >= fast / 2), 2)
}

far_away : F64
far_away = 1000000000

# The number behind `quarters` quarters of the sorted list.
part_of : List(F64), U64 -> F64
part_of = |list, quarters| {
	count = list.len()
	list.sort_with(|a, b| if (a < b) Before else if (a > b) After else Same).get(count * quarters // 4) ?? 0
}

corners : Place, Bones.Hull -> List(Vec)
corners = |undo, { low, high, .. }| [
	{ x: low.x, y: low.y, z: low.z },
	{ x: high.x, y: low.y, z: low.z },
	{ x: low.x, y: high.y, z: low.z },
	{ x: high.x, y: high.y, z: low.z },
	{ x: low.x, y: low.y, z: high.z },
	{ x: high.x, y: low.y, z: high.z },
	{ x: low.x, y: high.y, z: high.z },
	{ x: high.x, y: high.y, z: high.z },
].map(|c| Space.apply(undo, c))

# The places of all joints in pose `k`, in the space of the model.
places_at : Clips.Clip, List(Bones.Joint), U64 -> List(Place)
places_at = |clip, joints, k| {
	var $places = List.with_capacity(joints.len())
	for (joint, column_) in List.map2(joints, clip.poses, |j, c| (j, c)) {
		local = column_.get(k) ?? Space.here
		place = if (joint.parent == Bones.no_parent) local else Space.compose($places.get(joint.parent.to_u64()) ?? Space.here, local)
		$places = $places.append(place)
	}
	$places
}

max_times : U64
max_times = 16_777_216

Path : [Move, Turn, Scale, Other]

path_of : Tree -> Path
path_of = |channel| match channel.get("target").get("path").text() ?? "" {
	"translation" => Move
	"rotation" => Turn
	"scale" => Scale
	_ => Other
}

Track : { times : View, values : View, kind : [Linear, Step, Cubic] }

Channel : { node : U64, path : Path, track : Track }

track_of : Glb.Doc, List(Tree), Tree, Path -> Try(Track, [Refused(Str)])
track_of = |doc, samplers, channel, path| {
	sampler = channel.get("sampler").whole().map_ok(|i| samplers.get(i) ?? Null) ?? Null
	times = Glb.accessor(doc, sampler.get("input").whole() ?? Scene.none, "SCALAR")?
	values = Glb.accessor(doc, sampler.get("output").whole() ?? Scene.none, if (path == Turn) "VEC4" else "VEC3")?
	kind = match sampler.get("interpolation").text() ?? "LINEAR" {
		"STEP" => Step
		"CUBICSPLINE" => Cubic
		_ => Linear
	}
	need = if (kind == Cubic) 3 * times.count else times.count
	if (values.count < need) Err(Refused("a track has fewer values than times")) else Ok({ times, values, kind })
}

check_times : View -> Try({}, [Refused(Str)])
check_times = |times| {
	var $last = -1.F64
	var $i = 0.U64
	while $i < times.count {
		t = Glb.at(times, $i, 0)
		if !(t >= 0 and t > $last and t.is_finite()) {
			return Err(Refused("the times of a track do not grow"))
		}
		$last = t
		$i = $i + 1
	}
	Ok({})
}

# The places of a joint relative to its parent at all times of the clip.
column : Scene, Bones.Joint, List(Channel), { seconds : F64, steps : U64, loops : Bool } -> Try(List(Place), [Refused(Str)])
column = |scene, joint, channels, { seconds, steps, loops }| {
	still = joint.node == Scene.none
	n = scene.node(joint.node)
	track = |path| channels.find_first(|c| c.node == joint.node and c.path == path).map_ok(|c| c.track)
	(moves, turns, scales) = (track(Move), track(Turn), track(Scale))
	if still or (moves.is_err() and turns.is_err() and scales.is_err()) {
		place = if (still) Space.here else local_place(joint, n.move, n.turn, n.scale, n.name)?
		return Ok(List.repeat(place, steps + 1))
	}
	var $out = List.with_capacity(steps + 1)
	var $at = (0.U64, 0.U64, 0.U64)
	var $k = 0.U64
	while $k <= steps {
		time = if (steps == 0 or (loops and $k == steps)) 0 else seconds * $k.to_f64() / steps.to_f64()
		(m, t, s) = if (time == 0) (0, 0, 0) else $at
		(move, m1) = vec_at(moves, n.move, m, time)
		(turn, t1) = turn_at(turns, n.turn, t, time)
		(scale, s1) = vec_at(scales, n.scale, s, time)
		place = local_place(joint, move, turn, scale, n.name)?
		$out = $out.append(place)
		$at = (m1, t1, s1)
		$k = $k + 1
	}
	Ok($out)
}

# A scale of 0 hides a part in a pose, so it is allowed here.
local_place : Bones.Joint, Vec, Turn, Vec, Str -> Try(Place, [Refused(Str)])
local_place = |{ above, unit, node: _, parent: _, rest: _ }, move, turn, scale, name| {
	hides = scale.x.abs() < 0.00001 and scale.y.abs() < 0.00001 and scale.z.abs() < 0.00001
	size = if (hides) { x: 1, y: 1, z: 1 } else scale
	match Space.to_place(Space.times(above, Space.of_parts(move, turn, size))) {
		Ok(p) if hides => Ok({ ..p, s: 0 })
		Ok(p) if p.s * unit < 7.99 => Ok({ ..p, s: p.s * unit })
		Ok(_) => Err(Refused("the joint `${name}` grows to 8 times its size or more in a pose"))
		Err(Flat) => Err(Refused("the joint `${name}` has the scale 0 along one axis in a pose"))
		Err(_) => Err(Refused("the joint `${name}` has different scales along its axes in a pose"))
	}
}

# The key at or before `time`, from key `from` on.
key_before : View, U64, F64 -> U64
key_before = |times, from, time| {
	var $i = from
	while $i + 1 < times.count and Glb.at(times, $i + 1, 0) <= time {
		$i = $i + 1
	}
	$i
}

# The part of the way from key `i` to the next one, and the seconds between them.
way : View, U64, F64 -> { part : F64, gap : F64 }
way = |times, i, time| {
	start = Glb.at(times, i, 0)
	if i + 1 >= times.count or time <= start {
		{ part: 0, gap: 0 }
	} else {
		gap = Glb.at(times, i + 1, 0) - start
		{ part: (time - start) / gap, gap }
	}
}

vec_at : Try(Track, _), Vec, U64, F64 -> (Vec, U64)
vec_at = |found, other, from, time| match found {
	Err(_) => (other, 0)
	Ok(track) => {
		i = key_before(track.times, from, time)
		one = |c| number_at(track, i, c, way(track.times, i, time))
		({ x: one(0), y: one(1), z: one(2) }, i)
	}
}

turn_at : Try(Track, _), Turn, U64, F64 -> (Turn, U64)
turn_at = |found, other, from, time| match found {
	Err(_) => (other, 0)
	Ok(track) => {
		i = key_before(track.times, from, time)
		w = way(track.times, i, time)
		turn = if track.kind == Linear {
			key = |k| Space.unit({ x: Glb.at(track.values, k, 0), y: Glb.at(track.values, k, 1), z: Glb.at(track.values, k, 2), w: Glb.at(track.values, k, 3) })
			if (w.part > 0) Space.between(key(i), key(i + 1), w.part) else key(i)
		} else {
			one = |c| number_at(track, i, c, w)
			Space.unit({ x: one(0), y: one(1), z: one(2), w: one(3) })
		}
		(turn, i)
	}
}

# Number `c` of a track behind key `i`.
number_at : Track, U64, U64, { part : F64, gap : F64 } -> F64
number_at = |{ values, kind, times: _ }, i, c, { part, gap }| {
	t = part
	match kind {
		Step => Glb.at(values, i, c)
		Linear => {
			a = Glb.at(values, i, c)
			if (t > 0) a + (Glb.at(values, i + 1, c) - a) * t else a
		}
		Cubic => {
			# Each key has a tangent, a value and another tangent.
			a = Glb.at(values, 3 * i + 1, c)
			if t > 0 {
				b = Glb.at(values, 3 * i + 4, c)
				out = Glb.at(values, 3 * i + 2, c) * gap
				in_ = Glb.at(values, 3 * i + 3, c) * gap
				(t2, t3) = (t * t, t * t * t)
				(2 * t3 - 3 * t2 + 1) * a + (t3 - 2 * t2 + t) * out + (3 * t2 - 2 * t3) * b + (t3 - t2) * in_
			} else {
				a
			}
		}
	}
}

# The largest number in the places.
reach_of : List(List(Place)) -> F32
reach_of = |poses| poses.fold(0.F64, |most, list| list.fold(most, |m, p| m.max(p.x.abs()).max(p.y.abs()).max(p.z.abs()))).to_f32_wrap()

keys_of : List(List(Place)), U64, F32 -> List(U8)
keys_of = |poses, samples, extent| {
	var $out = List.with_capacity(16 * samples * poses.len())
	var $k = 0.U64
	while $k < samples {
		for column_ in poses {
			p = column_.get($k) ?? Space.here
			at = { x: p.x.to_f32_wrap(), y: p.y.to_f32_wrap(), z: p.z.to_f32_wrap(), qx: p.qx.to_f32_wrap(), qy: p.qy.to_f32_wrap(), qz: p.qz.to_f32_wrap(), qw: p.qw.to_f32_wrap(), s: p.s.to_f32_wrap() }
			key = Pose.key_of(at, extent)
			$out = $out |> put(key.qxy) |> put(key.qzw) |> put(key.txy) |> put(key.tzs)
		}
		$k = $k + 1
	}
	$out
}

put : List(U8), U32 -> List(U8)
put = |out, w| out.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap())

# Tests. A track with the keys 0 at 0 s and 4 at 2 s.
test_view : List(F32) -> View
test_view = |list| {
	bytes = list.join_map(|x| put([], x.to_bits()))
	{ bytes, at: 0, stride: 4, count: list.len(), width: 1, kind: Float, normalized: Bool.False }
}

test_track : [Linear, Step, Cubic], List(F32) -> Track
test_track = |kind, values| { times: test_view([0, 2]), values: test_view(values), kind }

test_number : Track, F64 -> F64
test_number = |track, time| {
	i = key_before(track.times, 0, time)
	number_at(track, i, 0, way(track.times, i, time))
}

expect [0.F64, 1, 1.5, 2, 9].map(|t| test_number(test_track(Linear, [0, 4]), t)) == [0, 2, 3, 4, 4]

expect [0.F64, 1.75, 2, 9].map(|t| test_number(test_track(Step, [0, 4]), t)) == [0, 0, 4, 4]

# The tangents count for each second: the middle is 2 + (1 - 3) * 2 / 8.
expect [0.F64, 1, 2, 9].map(|t| test_number(test_track(Cubic, [7, 0, 1, 3, 4, 7]), t)) == [0, 1.5, 4, 4]

expect check_times(test_view([0, 1, 1])).is_err() and check_times(test_view([-1, 1])).is_err() and check_times(test_view([0, F32.nan])).is_err() and check_times(test_view([0, 1])).is_ok()

# A hip at a height of 1 and two feet below it, boxes of 0.2. A foot stands for four steps of
# 0.1 s and goes 0.2, 0.3, 0.3 and 0.4 back, then swings forward for four steps.
test_joints : List(Bones.Joint)
test_joints = [(Bones.no_parent, 0.F64, 1.F64), (0, -0.2, 0.1), (0, 0.2, 0.1)].map(|(parent, x, y)| { node: 0, parent, rest: { ..Space.here, x, y }, above: Space.identity, unit: 1 })

test_hulls : List(Bones.Hull)
test_hulls = test_joints.map(|{ rest: { x, y, z, .. }, .. }| { far: 0.2, low: { x: x - 0.1, y: y - 0.1, z: z - 0.1 }, high: { x: x + 0.1, y: y + 0.1, z: z + 0.1 } })

test_foot : F64, F64, (U64 -> F64) -> List(Place)
test_foot = |x, lift, z| List.repeat({}, 9).map_with_index(|_, k| {
	up = if (x < 0) k > 4 and k < 8 else k > 0 and k < 4
	{ ..Space.here, x, y: -0.9 + (if (up) lift else 0), z: z(if (x < 0) k else k + 4) }
})

test_walk : F64, (U64 -> F64) -> Clips.Clip
test_walk = |lift, z| { seconds: 0.8, samples: 9, extent: 1, keys: [], poses: [List.repeat({ ..Space.here, y: 1 }, 9), test_foot(-0.2, lift, z), test_foot(0.2, lift, z)] }

# Where a foot is, `k` steps after it comes down.
strides : U64 -> F64
strides = |k| [0.6, 0.4, 0.1, -0.2, -0.6, -0.3, 0, 0.3].get(k % 8) ?? 0

# A foot of the clip `test_beat`: its heights and places in eight steps, `late` steps later.
test_beat : List(F64), List(F64) -> Clips.Clip
test_beat = |heights, zs| {
	foot = |x, late| List.repeat({}, 9).map_with_index(|_, k| {
		n = (k + late) % 8
		{ ..Space.here, x, y: heights.get(n) ?? 0, z: zs.get(n) ?? 0 }
	})
	{ ..test_walk(0, strides), poses: [List.repeat({ ..Space.here, y: 1 }, 9), foot(-0.2, 0), foot(0.2, 4)] }
}

is_near : F64, F64 -> Bool
is_near = |a, b| (a - b).abs() < 0.0001

expect is_near(pace_of(test_walk(0.3, strides), test_joints, test_hulls), 3)

# Backwards and at half the speed.
expect is_near(pace_of(test_walk(0.3, |k| 0 - strides(k) / 2), test_joints, test_hulls), 1.5)

# A run: a foot stands for one step of eight, and in the next three both hang just above the
# ground and move a little.
expect {
	low = -0.89
	is_near(pace_of(test_beat([-0.9, -0.9, low, low, low, -0.7, -0.7, -0.7], [0.3, 0, -0.1, -0.2, -0.3, -0.1, 0, 0.1]), test_joints, test_hulls), 3)
}

# A foot that swings forward is lower than the one that stands.
expect is_near(pace_of(test_beat([-0.9, -0.9, -0.9, -0.9, -0.9, -0.92, -0.92, -0.6], [0.6, 0.3, 0, -0.3, -0.6, -0.6, 0.3, 0.6]), test_joints, test_hulls), 3)

# The pack stores the feet at another height than the clip has them, and the hip moves no vertex.
expect {
	raised = test_joints.map(|j| if (j.parent == 0) { ..j, rest: { ..j.rest, y: 5 } } else j)
	hulls = test_hulls.map(|h| if (h.low.y < 0.5) { ..h, low: { ..h.low, y: 4.9 }, high: { ..h.high, y: 5.1 } } else h)
	is_near(pace_of(test_walk(0.3, strides), raised, hulls), 3) and is_near(pace_of(test_walk(0.3, strides), test_joints, [Bones.bare].concat(test_hulls.drop_first(1))), 3)
}

# Clips that do not walk: the feet stand, or they shift by less than 5% of the height in a second.
expect pace_of(test_walk(0.3, |_| 0), test_joints, test_hulls) == 0 and pace_of(test_walk(0.3, |k| strides(k) / 100), test_joints, test_hulls) == 0

# One pose, and a file without a mesh.
expect pace_of({ ..test_walk(0.3, strides), seconds: 0, samples: 1 }, test_joints, test_hulls) == 0 and pace_of(test_walk(0.3, strides), test_joints, test_joints.map(|_| Bones.bare)) == 0
