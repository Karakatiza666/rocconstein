import Glb
import Scene
import Space exposing [Mat, Place, Vec]
import Tree

## The skeleton of a file: the joints of its skins and the nodes that its animations move, so a
## model of rigid parts with animated nodes has a skeleton too.
Bones :: { joints : List(Bones.Joint), skins : List(Bones.Skin) }.{

	## `node` is `Scene.none` for the joint that stands still. `rest` is the place of the joint
	## when its vertices are where the pack stores them, in the space of the model. `above` holds
	## the nodes between the parent joint and this one, which do not move.
	##
	## A file can have a node with a scale of 100 or 0.01 above its joints, and a key of a pack
	## stores a scale in steps of 1 / 8,192. So the scale of each joint is multiplied by `unit`,
	## which makes it 1 where its node stands. `rest` and `above` have these units already.
	Joint : { node : U64, parent : U32, rest : Place, above : Mat, unit : F64 }

	## `to_model` takes the vertices of a mesh with this skin to the space of the model. Joint `i`
	## of the skin has the number `numbers[i]` in the skeleton.
	Skin : { skin : U64, to_model : Mat, numbers : List(U32) }

	max_joints : U64
	max_joints = 256

	no_parent : U32
	no_parent = 0xFFFF_FFFF

	## The vertices that a joint moves. `far` is the distance from the joint to the farthest one, in
	## the scale of the joint, or less than 0 if there is none. `low` and `high` are the corners of
	## a box around the vertices that the joint moves most, where the pack stores them.
	Hull : { far : F64, low : Vec, high : Vec }

	bare : Bones.Hull
	bare = { far: -1, low: { x: huge, y: huge, z: huge }, high: { x: 0 - huge, y: 0 - huge, z: 0 - huge } }

	## A file with no skeleton.
	empty : Bones
	empty = { joints: [], skins: [] }

	joints : Bones -> List(Bones.Joint)
	joints = |b| b.joints

	skin : Bones, U64 -> Try(Bones.Skin, [NotFound])
	skin = |b, i| b.skins.find_first(|s| s.skin == i)

	## `start` moves the whole scene, and `moved` marks the nodes with an animation.
	read : Glb.Doc, Scene, Mat, List(Bool) -> Try(Bones, [Refused(Str)])
	read = |doc, scene, start, moved| {
		meshes = scene.order().keep_if(|i| !scene.node(i).mesh.is_null())
		all_skins = doc.json.get("skins").items()
		if all_skins.len() > max_skins {
			return Err(Refused("the file has more than 1024 skins"))
		}
		named = meshes.keep_oks(|i| scene.node(i).skin.whole())
		used = all_skins.map_with_index(|_, i| i).keep_if(|i| meshes.is_empty() or named.contains(i))
		shown = scene.order().fold(moved.map(|_| Bool.False), mark)
		sources = used.map_try(|i| source_of(doc, shown, i, all_skins.get(i) ?? Null))?

		marks = sources.fold(needed(scene, moved), |list, s| s.nodes.fold(list, mark))
		nodes = scene.order().keep_if(|i| marks.get(i) ?? Bool.False)
		if nodes.is_empty() {
			return Ok(Bones.empty)
		}
		if nodes.len() > Bones.max_joints {
			return Err(too_many(nodes.len()))
		}
		joint_list = nodes.map_try(|i| joint_of(scene, start, marks, nodes, i))?
		sources.fold_try({ joints: joint_list, skins: [] }, |b, s| add_skin(b, scene, start, nodes, s))
	}

	## The number of the joint that moves node `i`, and the matrix from the node to the space of
	## the model with the skeleton at rest. `Err` when no joint moves it.
	holder : Bones, Scene, U64 -> Try((U32, Mat), [NotFound])
	holder = |b, scene, i| {
		var $at = i
		while $at != Scene.none {
			at = $at
			match b.joints.find_first_index(|j| j.node == at) {
				Ok(number) => {
					joint = b.joints.get(number) ?? still
					return Ok((number.to_u32_wrap(), Space.times(node_rest(joint), scene.between(at, i))))
				}
				Err(_) => {
					$at = scene.node(at).parent
				}
			}
		}
		Err(NotFound)
	}

	## The skeleton with one more joint, which has no node and never moves, and its number.
	with_still : Bones -> Try((Bones, U32), [Refused(Str)])
	with_still = |b| match b.joints.find_first_index(|j| j.node == Scene.none) {
		Ok(number) => Ok((b, number.to_u32_wrap()))
		Err(_) => {
			if b.joints.len() >= Bones.max_joints {
				return Err(too_many(b.joints.len() + 1))
			}
			Ok(({ ..b, joints: b.joints.append(still) }, b.joints.len().to_u32_wrap()))
		}
	}

	## The numbers of the joints of node `i` and of all nodes below it.
	below : Bones, Scene, U64 -> List(U32)
	below = |b, scene, i| {
		root = scene.nodes_marked(i)
		b.joints.map_with_index(|j, n| (j.node, n.to_u32_wrap())).keep_if(|(node, _)| scene.nearest(root, node) == i).map(|(_, n)| n)
	}
}

huge : F64
huge = 1000000000

max_skins : U64
max_skins = 1024

still : Bones.Joint
still = { node: Scene.none, parent: 0xFFFF_FFFF, rest: Space.here, above: Space.identity, unit: 1 }

# The rest place of the node of a joint, without `unit`.
node_rest : Bones.Joint -> Mat
node_rest = |j| Space.of_place({ ..j.rest, s: j.rest.s / j.unit })

too_many : U64 -> [Refused(Str)]
too_many = |n| Refused("the skeleton has ${n.to_str()} joints. The limit is 256")

mark : List(Bool), U64 -> List(Bool)
mark = |list, i| if (i < list.len()) list.set(i, Bool.True) ?? [] else list

# The nodes with an animation that move something: a mesh or a joint of a skin below them. All of
# them in a file that has only animations.
needed : Scene, List(Bool) -> List(Bool)
needed = |scene, moved| {
	has_mesh = scene.order().any(|i| !scene.node(i).mesh.is_null())
	if !has_mesh {
		return moved
	}
	# From the last node to the first, a parent comes after its children.
	carries = scene.order().fold_rev(
		moved.map(|_| Bool.False),
		|i, list| {
			n = scene.node(i)
			is_used = (list.get(i) ?? Bool.False) or (!n.mesh.is_null() and n.skin.is_null())
			if (is_used) mark(mark(list, i), n.parent) else list
		},
	)
	moved.map_with_index(|is_moved, i| is_moved and (carries.get(i) ?? Bool.False))
}

place_of : Mat, Str, Str -> Try(Place, [Refused(Str)])
place_of = |m, name, what| match Space.to_place(m) {
	Ok(p) => Ok(p)
	Err(Uneven) => Err(Refused("${what} the joint `${name}` has different scales along its axes. Apply the scale in the modelling program"))
	Err(Mirrored) => Err(Refused("${what} the joint `${name}` mirrors. Apply the scale in the modelling program"))
	Err(Flat) => Err(Refused("${what} the joint `${name}` has the scale 0"))
}

joint_of : Scene, Mat, List(Bool), List(U64), U64 -> Try(Bones.Joint, [Refused(Str)])
joint_of = |scene, start, marks, nodes, i| {
	n = scene.node(i)
	parent = scene.nearest(marks, n.parent)
	between = scene.between(parent, n.parent)
	place = |k| place_of(Space.times(start, scene.between(Scene.none, k)), scene.node(k).name, "the place of")
	rest = place(i)?
	number = nodes.find_first_index(|k| k == parent) ?? Bones.no_parent.to_u64()
	above = if (parent == Scene.none) Space.times(start, between) else Space.times(Space.scaling(place(parent)?.s), between)
	Ok({ node: i, parent: number.to_u32_wrap(), rest: { ..rest, s: 1 }, above, unit: 1 / rest.s })
}

Source : { skin : U64, nodes : List(U64), binds : List(Mat) }

source_of : Glb.Doc, List(Bool), U64, Tree -> Try(Source, [Refused(Str)])
source_of = |doc, shown, i, tree| {
	nodes = tree.get("joints").items().map(|t| t.whole() ?? Scene.none)
	if nodes.is_empty() or nodes.len() > Bones.max_joints {
		return Err(too_many(nodes.len()))
	}
	match nodes.find_first(|k| !(shown.get(k) ?? Bool.False)) {
		Ok(_) => return Err(Refused("a joint of a skin is not in the scene"))
		Err(_) => {}
	}
	binds = match tree.get("inverseBindMatrices").whole() {
		Err(_) => nodes.map(|_| Space.identity)
		Ok(a) => {
			v = Glb.accessor(doc, a, "MAT4")?
			if v.count < nodes.len() {
				return Err(Refused("a skin has fewer matrices than joints"))
			}
			nodes.map_with_index(|_, k| Space.of_columns(|c| Glb.at(v, k, c)))
		}
	}
	Ok({ skin: i, nodes, binds })
}

# The rest place of each joint comes from the matrices of the skin, because the nodes can stand
# in the first pose of an animation. The vertices and the joints of the skin stay together, and
# go to the place of a joint that an earlier skin has, or else to the node of the first joint.
#
# Two skins can have a joint in different rest places. The second one gets a joint of its own,
# which moves in the same way.
add_skin : Bones, Scene, Mat, List(U64), Source -> Try(Bones, [Refused(Str)])
add_skin = |b, scene, start, nodes, source| {
	number_of = |node| nodes.find_first_index(|k| k == node) ?? 0
	is_set = |number| b.skins.any(|s| s.numbers.contains(number.to_u32_wrap()))
	numbers = source.nodes.map(number_of)
	first = numbers.map_with_index(|n, i| (n, i)).fold((U64.highest, 0.U64), |best, pair| if (pair.0 < best.0) pair else best).1
	(joint, at_rest) = match numbers.find_first_index(is_set) {
		Ok(i) => (i, node_rest(b.joints.get(numbers.get(i) ?? 0) ?? still))
		Err(_) => (first, Space.times(start, scene.between(Scene.none, source.nodes.get(first) ?? 0)))
	}
	to_model = Space.times(at_rest, source.binds.get(joint) ?? Space.identity)
	var $joints = b.joints
	var $numbers = []
	for (number, bind) in numbers.map2(source.binds, |x, y| (x, y)) {
		old = $joints.get(number) ?? still
		name = scene.node(old.node).name
		inverse = Space.inverse(place_of(bind, name, "the skin of")?)
		bound = place_of(Space.times(to_model, Space.of_place(inverse)), name, "the skin of")?
		rest = { ..bound, s: bound.s * old.unit }
		if !is_set(number) {
			$joints = $joints.set(number, { ..old, rest }) ?? []
			$numbers = $numbers.append(number.to_u32_wrap())
		} else if is_same(old.rest, rest) {
			$numbers = $numbers.append(number.to_u32_wrap())
		} else {
			$numbers = $numbers.append($joints.len().to_u32_wrap())
			$joints = $joints.append({ ..old, rest })
		}
	}
	if $joints.len() > Bones.max_joints {
		return Err(too_many($joints.len()))
	}
	Ok({ joints: $joints, skins: b.skins.append({ skin: source.skin, to_model, numbers: $numbers }) })
}

is_same : Place, Place -> Bool
is_same = |a, b| {
	dot = a.qx * b.qx + a.qy * b.qy + a.qz * b.qz + a.qw * b.qw
	reach = 0.0001 * (1 + Space.length({ x: a.x, y: a.y, z: a.z }))
	Space.distance({ x: a.x, y: a.y, z: a.z }, { x: b.x, y: b.y, z: b.z }) < reach and dot.abs() > 0.9999999 and (a.s - b.s).abs() < 0.0001 * a.s
}
