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
		reach = poses.fold(0.F64, |most, list| list.fold(most, |m, p| m.max(p.x.abs()).max(p.y.abs()).max(p.z.abs())))
		extent = reach.to_f32_wrap()
		Ok({ seconds: seconds.to_f32_wrap(), samples, extent, keys: keys_of(poses, samples, extent), poses })
	}

	## The largest distance of a vertex from the origin of the model in any pose. `reach` is the
	## distance from each joint to its farthest vertex, measured in the scale of the joint, or less
	## than 0 for a joint without vertices.
	radius : Clips.Clip, Bones, List(F64) -> F64
	radius = |clip, bones, reach| {
		joints = bones.joints()
		var $most = 0.F64
		var $k = 0.U64
		while $k < clip.samples {
			var $places = List.with_capacity(joints.len())
			var $j = 0.U64
			while $j < joints.len() {
				parent = (joints.get($j) ?? no_joint).parent
				local = (clip.poses.get($j) ?? []).get($k) ?? Space.here
				place = if (parent == Bones.no_parent) local else Space.compose($places.get(parent.to_u64()) ?? Space.here, local)
				far = reach.get($j) ?? -1
				if far >= 0 {
					$most = $most.max(Space.length({ x: place.x, y: place.y, z: place.z }) + far * place.s)
				}
				$places = $places.append(place)
				$j = $j + 1
			}
			$k = $k + 1
		}
		$most
	}
}

max_times : U64
max_times = 16_777_216

no_joint : Bones.Joint
no_joint = { node: Scene.none, parent: Bones.no_parent, rest: Space.here, above: Space.identity, unit: 1 }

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
