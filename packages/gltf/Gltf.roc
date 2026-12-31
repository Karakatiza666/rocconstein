import anim.Pose
import assets.Pack
import assets.Vertex
import Bones
import Clips
import Coat
import Glb
import Mesh
import Png
import Scene
import Space exposing [Mat]
import Tree

## A `.glb` file as models and clips in the formats of a pack.
Gltf :: [].{

	## What a file cannot say, or says wrongly.
	##
	## - `kit`: each node at the top of the scene is a model with the name of the node, and its
	##   origin is the origin of that node. Without it, the file is one model.
	## - `crowd`: each mesh is a model with the name of its node, and all of them have the skeleton
	##   and the clips of the file, for the package `troops`. It has no sockets.
	## - `scale` multiplies all sizes.
	## - `one_sided`: draw no material from behind, also if the file says so. Some exporters mark
	##   every material as two-sided, which costs speed.
	## - `rate`: poses for each second of a clip, 30 without it.
	## - `clips` changes the clips with these names. `call` is a new name. `pace` is a speed in
	##   units of the game for each second, for a clip whose pace the bake does not find.
	## - `masks`: a part of the skeleton, the joint of the node `node` with all joints below it.
	## - `sockets`: a place for another model, at the node `node`.
	## - `materials` says more about the materials with these names: `scatter` is the light through a leaf, wax or
	##   skin, and `tile` gives the textures a page of their own.
	## - `set` is the name of the set of textures of all models of the file (`sets` of the bake).
	Options : {
		kit ?: Bool,
		crowd ?: Bool,
		scale ?: F64,
		one_sided ?: Bool,
		rate ?: F64,
		clips ?: List({ clip : Str, call ?: Str, loops ?: Bool, markers ?: List({ name : Str, at : List(F64) }), pace ?: F64 }),
		masks ?: List({ name : Str, node : Str }),
		sockets ?: List({ name : Str, node : Str }),
		materials ?: List({ name : Str, scatter ?: Coat.Scattered, tile ?: Bool }),
		set ?: Str,
	}

	## `sheet` and `first_*` of `row` are 0, and so are the `groups` of `joints`: they depend on
	## the other files of the pack. `masks` has the numbers of joints.
	Model : {
		name : Str,
		row : Pack.Model,
		vertices : List(U8),
		indices : List(U8),
		materials : List(Gltf.Material),
		joints : List(Pose.Joint),
		sockets : List(Str),
		masks : List({ name : Str, joints : List(U32) }),
	}

	## A material row of `draw` without its layer. The maps are images of the file.
	Material : {
		coat : Coat.Material,
		cutoff : F64,
		rect : Mesh.Rect,
		# What the last byte of its vertices is.
		other : [Nothing, Wind, Occlusion],
	}

	## `first_key` of `row` is 0.
	## `pace` is the speed over the ground at which the feet do not slide, or 0.
	Clip : { name : Str, row : Pack.Clip, keys : List(U8), pace : F32 }

	## `notes`: what the pack cannot show as the file has it.
	## `set` is that of the options, or "".
	Made : { set : Str, models : List(Gltf.Model), clips : List(Gltf.Clip), images : List({ number : U64, bytes : List(U8) }), notes : List(Str) }

	## The paths of the pictures that the options name.
	pictures : Gltf.Options -> List(Str)
	pictures = |options| {
		weight = |scatter| match scatter {
			Leaf(g) => g.?weight ?? Same(1)
			Solid(g) => g.?weight ?? Same(1)
			Skin(g) => g.?weight ?? Same(1)
		}
		(options.?materials ?? []).keep_oks(|m| m.?scatter).keep_oks(
			|s| match weight(s) {
				Map(path) => Ok(path)
				Same(_) => Err({})
			},
		).fold([], |list, p| if (list.contains(p)) list else list.append(p))
	}

	## Read a file. `name` is the name of its model. `more`: the files of `pictures`.
	read : List(U8), Str, Gltf.Options, List({ path : Str, bytes : List(U8) }) -> Try(Gltf.Made, [Refused(Str)])
	read = |bytes, name, options, more_pictures| {
		doc = Glb.parse(bytes)?
		scene = Scene.read(doc)?
		size = options.?scale ?? 1
		if !(size > 0 and size < 1000000) {
			return Err(Refused("the option `scale` is not a number above 0"))
		}
		is_kit = options.?kit ?? Bool.False
		is_crowd = options.?crowd ?? Bool.False
		if is_kit and is_crowd {
			return Err(Refused("the options `kit` and `crowd` do not go together"))
		}
		moved = Clips.moved(doc, scene)
		start = Space.scaling(size)
		bones = if (is_kit) Bones.empty else Bones.read(doc, scene, start, moved)?
		if is_crowd and bones.joints().is_empty() {
			return Err(Refused("a crowd needs a skeleton"))
		}
		meshes = scene.order().keep_if(|i| !scene.node(i).mesh.is_null())
		groups = if is_kit {
			roots = scene.order().keep_if(|i| scene.node(i).parent == Scene.none)
			if roots.len() > 4096 {
				return Err(Refused("the kit has more than 4096 nodes at the top"))
			}
			roots.map(
				|r| {
					marks = scene.nodes_marked(r)
					at = scene.node(r).move
					{ name: scene.node(r).name, start: Space.times(start, { ..Space.identity, a3: 0 - at.x, b3: 0 - at.y, c3: 0 - at.z }), nodes: meshes.keep_if(|i| scene.nearest(marks, i) == r) }
				},
			).keep_if(|g| !g.nodes.is_empty())
		} else if meshes.is_empty() {
			[]
		} else if is_crowd {
			names = meshes.fold(
				[],
				|list, i| {
					own = level_name(scene.node(i).name).name
					if (list.contains(own)) list else list.append(own)
				},
			)
			if names.len() > 4096 {
				return Err(Refused("the crowd has more than 4096 models"))
			}
			names.map(|own| { name: own, start, nodes: meshes.keep_if(|i| level_name(scene.node(i).name).name == own) })
		} else {
			[{ name, start, nodes: meshes }]
		}
		own = doc.json.get("images").items().len()
		image_at = |n| if (n < own) picture(doc, n) else more_pictures.get(n - own).map_ok(|p| { number: n, bytes: p.bytes }).map_err(|_| Refused("a picture is missing"))
		same = List.repeat({}, own + more_pictures.len()).map_with_index(|_, n| image_at(n).map_err(|_| None).map_ok(|p| Png.one_colour(p.bytes)) ?? Err(None))
		scatters = scatters_of(doc, options, own, more_pictures.map(|p| p.path))?
		context = { doc, scene, options, is_kit, is_crowd, same, scatters }
		(models, still_bones, _, notes) = groups.fold_try(
			([], bones, Mesh.all_room, []),
			|(list, b, room, old), group| {
				made = model_of(context, b, group, room)?
				Ok((list.append(made.model), made.bones, made.room, old.concat(made.notes)))
			},
		)?
		(clips, more) = if (is_kit) ([], kit_notes(doc)) else clips_of(context, still_bones, name, models.map(|m| m.hulls))?
		if models.is_empty() and clips.is_empty() {
			return Err(Refused("the file has no mesh and no animation"))
		}
		used = models.join_map(|m| m.model.materials.join_map(images_of))
		images = used.sort().fold([], |list, n| if (list.last() == Ok(n)) list else list.append(n)).map_try(image_at)?
		if images.fold(0.U64, |sum, i| sum + i.bytes.len()) > 536870912 {
			return Err(Refused("the pictures of the file have more than 512 MiB"))
		}
		for image in images {
			Png.check(image.bytes)?
		}
		all_notes = notes.concat(more).fold([], |list, n| if (list.contains(n)) list else list.append(n))
		count = all_notes.len()
		Ok({
			set: options.?set ?? "",
			models: models.map(|m| widened(m, clips, still_bones)),
			clips: clips.map(|c| c.clip),
			images,
			notes: if (count > 20) all_notes.take_first(20).append("and ${(count - 20).to_str()} more messages") else all_notes,
		})
	}
}

# The images that a material uses.
images_of : Gltf.Material -> List(U64)
images_of = |{ coat, .. }| [coat.base_map, coat.normal_map, coat.rough_map, coat.shade_map, coat.glow_map, Coat.weight_map(coat)].keep_oks(|m| m)

Context : { doc : Glb.Doc, scene : Scene, options : Gltf.Options, is_kit : Bool, is_crowd : Bool, same : List(Try(U32, [None])), scatters : List(Told) }

# What the options say about a material.
Told : { name : Str, scatter : [NoScatter, Scatter(Coat.Scatter)], tile : Bool }

scatters_of : Glb.Doc, Gltf.Options, U64, List(Str) -> Try(List(Told), [Refused(Str)])
scatters_of = |doc, options, first, paths| {
	names = doc.json.get("materials").items().map(|m| m.get("name").text() ?? "")
	find = |path| paths.find_first_index(|p| p == path).map_ok(|i| first + i).map_err(|_| Refused("the option `weight` names the picture ${path}, which is not in the folder of the file"))
	(options.?materials ?? []).map_try(
		|m| {
			if !names.contains(m.name) {
				return Err(Refused("the option `materials` names `${m.name}`. The file has the materials ${Str.join_with(names.map(|n| "`${n}`"), ", ")}"))
			}
			scatter = match m.?scatter {
				Ok(s) => Scatter(Coat.scattered(s, m.name, find)?)
				Err(_) => NoScatter
			}
			Ok({ name: m.name, scatter, tile: m.?tile ?? Bool.False })
		},
	)
}

Group : { name : Str, start : Mat, nodes : List(U64) }

# A model with what is needed to include its clips in its radius.
Draft : { model : Gltf.Model, hulls : List(Bones.Hull) }

ClipDraft : { clip : Gltf.Clip, poses : Clips.Clip }

picture : Glb.Doc, U64 -> Try({ number : U64, bytes : List(U8) }, [Refused(Str)])
picture = |doc, number| {
	tree = doc.json.get("images").items().get(number) ?? Null
	view = tree.get("bufferView").whole() ? |_| Refused("a picture of the file has no data")
	Ok({ number, bytes: Glb.bytes_of(doc, view)? })
}

kit_notes : Glb.Doc -> List(Str)
kit_notes = |doc| if (doc.json.get("animations").items().is_empty()) [] else ["the file is a kit, so its animations are left out"]

model_of : Context, Bones, Group, Mesh.Room -> Try({ model : Draft, bones : Bones, room : Mesh.Room, notes : List(Str) }, [Refused(Str)])
model_of = |context, bones_before, given, room_before| {
	{ doc, scene, options, is_crowd, same, scatters, .. } = context
	number_of = |i| level_name(scene.node(i).name).level
	by_level = [0.U64, 1, 2, 3].map(|n| given.nodes.keep_if(|i| number_of(i) == n)).drop_if(|nodes| nodes.is_empty())
	level_of = |i| by_level.find_first_index(|nodes| nodes.contains(i)) ?? 0
	group = { ..given, nodes: by_level.join() }
	named = |i| "the node `${scene.node(i).name}`"
	parts_of = |i| scene.node(i).mesh.whole().map_ok(|m| (doc.json.get("meshes").items().get(m) ?? Null).get("primitives").items().len()) ?? 0
	if group.nodes.fold(0.U64, |sum, i| sum + parts_of(i)) > 16384 {
		return Err(Refused("the model has more than 16384 parts"))
	}
	pieces = group.nodes.map_try(
		|i| {
			at = scene.node(i).mesh.whole().map_ok(|m| doc.json.get("meshes").items().get(m) ?? Null) ?? Null
			if (at.is_null()) Err(Refused("${named(i)} names a mesh that does not exist")) else Ok(at.get("primitives").items().map(|p| (i, p)))
		},
	)?.join()
	# The materials in the order of their first use.
	numbers = pieces.fold(
		[],
		|list, (_, p)| {
			n = p.get("material").whole() ?? Scene.none
			if (list.contains(n)) list else list.append(n)
		},
	)
	if numbers.len() > Vertex.most_materials {
		return Err(Refused("the model has ${numbers.len().to_str()} materials, and a vertex can name ${Vertex.most_materials.to_str()}. Give parts of it one material, or cut it into several models"))
	}
	read_coats = numbers.map_try(|n| if (n == Scene.none) Ok((Coat.plain, [])) else Coat.read(doc, n))?
	told = |coat| match scatters.find_first(|s| s.name == coat.name) {
		Ok({ scatter, tile, .. }) => { ..coat, scatter, tile }
		Err(_) => coat
	}
	coats = read_coats.map(|(coat, _)| Coat.folded(told(coat), |n| same.get(n) ?? Err(None)))
	var $bones = bones_before
	var $room = room_before
	var $parts = []
	# The corners of each level so far.
	var $counts = by_level.map(|_| 0.U64)
	var $notes = read_coats.join_map(|(_, notes)| notes)
	for (i, piece) in pieces {
		slot = numbers.find_first_index(|n| n == (piece.get("material").whole() ?? Scene.none)) ?? 0
		(hold, to_model, bones) = hold_of(context, $bones, group.start, i)?
		$bones = bones
		uv_set = (coats.get(slot) ?? Coat.plain).uv_set
		if !piece.get("targets").is_null() {
			$notes = $notes.append("the model has blend shapes, which are left out")
		}
		if !piece.get("attributes").get("JOINTS_1").is_null() {
			$notes = $notes.append("some vertices have more than 4 joints. The first 4 are used")
		}
		match Mesh.part(doc, piece, { slot: slot.to_u32_wrap(), to_model, hold, uv_set }, $room) {
			Ok((part, room)) => {
				if part.uvs.is_err() and Coat.has_maps(coats.get(slot) ?? Coat.plain) {
					$notes = $notes.append("${named(i)} has a texture and no texture coordinates")
				}
				level = level_of(i)
				$parts = $parts.append((level, part))
				$counts = $counts.set(level, ($counts.get(level) ?? 0) + part.corners.len()) ?? []
				$room = room
			}
			Err(NoTriangles) => {
				$notes = $notes.append("${named(i)} has points or lines, which are left out")
			}
			Err(Refused(why)) => return Err(Refused("${named(i)}: ${why}"))
		}
	}
	(bones, counts, all_parts) = ($bones, $counts, $parts)
	# The hero skin is the last part of the indices of each level.
	is_hero = |p| match (coats.get(p.slot.to_u64()) ?? Coat.plain).scatter {
		Scatter({ kind: Hero, .. }) => Bool.True
		_ => Bool.False
	}
	(sorted_parts, heroes) = counts.fold(
		([], []),
		|(list, sums), _| {
			own = all_parts.keep_if(|(level, _)| level == sums.len()).map(|(_, p)| p)
			skin = own.keep_if(is_hero)
			(list.concat(own.drop_if(is_hero)).concat(skin), sums.append(skin.fold(0.U32, |n, p| n + p.corners.len().to_u32_wrap())))
		},
	)
	parts = sorted_parts
	if counts.any(|n| n == 0) {
		return Err(Refused("the model `${group.name}` has no triangles"))
	}
	bounds = Mesh.bounds(parts, coats, bones)?
	(low, high) = (bounds.low, bounds.high)
	size = [low.x, low.y, low.z, high.x, high.y, high.z].fold(0.F64, |most, x| most.max(x.abs()))
	extent = Mesh.extent_for(size)
	skinned = !bones.joints().is_empty()
	others = coats.map_with_index(|coat, slot| other_of(coat, parts.keep_if(|p| p.slot.to_u64() == slot))).map_try(|other| other)?
	coated = finished(coats, others, bounds.rects, is_crowd or (options.?one_sided ?? Bool.False))
	# A vertex keeps no opacity, and a solid material has none.
	alpha_notes = coats.map_with_index(|coat, slot| (coat, slot)).keep_if(|(coat, slot)| coat.kind != Solid and coat.scatter == NoScatter and parts.any(|p| p.slot.to_u64() == slot and Mesh.has_alpha(p))).map(
		|(coat, _)| "the material `${coat.name}` has vertex colours with an alpha below 1, which is left out. Give the opacity to the base colour of the material or its map, or to the instance in the game. A material with `scatter` keeps it",
	)
	(sockets, socket_notes) = sockets_of(context, bones)?
	(masks, mask_notes) = masks_of(context, bones)?
	vertices = Mesh.vertices(parts, coats, coated.list.map(|m| m.rect), { extent: extent.to_f64(), skinned, two: is_crowd })?
	indices = Mesh.indices(parts)
	middle = { x: (low.x + high.x) / 2, y: (low.y + high.y) / 2, z: (low.z + high.z) / 2 }
	wide = (high.x - low.x).max(high.y - low.y).max(high.z - low.z)
	error_of = |n| (by_level.get(n) ?? []).fold(Err(NotNumber), |found, i| if (found.is_ok()) found else scene.node(i).extras.get("error").number().map_err(|_| NotNumber)) ?? coarse_error(wide, counts.get(n) ?? 0)
	lods = counts.map_with_index(|index_count, n| { first_index: counts.take_first(n).sum().to_u32_wrap(), index_count: index_count.to_u32_wrap(), error: if (n == 0) 0 else error_of(n).to_f32_wrap(), hero_count: heroes.get(n) ?? 0 })
	match lods.find_first(|l| !(l.error >= 0 and l.error < 1000000)) {
		Ok(_) => return Err(Refused("the property `error` of a level of the model `${group.name}` is not a number of at least 0"))
		Err(_) => {}
	}
	row = {
		cx: middle.x.to_f32_wrap(),
		cy: middle.y.to_f32_wrap(),
		cz: middle.z.to_f32_wrap(),
		radius: rounded_up(bounds.radius),
		extent,
		kind: coated.kind,
		sheet: Pack.no_sheet,
		first_vertex: 0,
		skinned,
		casts: coated.kind != 2,
		first_material: 0,
		first_joint: 0,
		joints: bones.joints().len().to_u32_wrap(),
		lods,
		sockets: sockets.map(|s| s.row),
	}
	model = {
		name: group.name,
		row,
		vertices,
		indices,
		materials: coated.list,
		joints: bones.joints().map(|j| joint_row(if (is_crowd) { ..j, rest: Space.here, parent: Bones.no_parent } else j)),
		sockets: sockets.map(|s| s.name),
		masks: masks,
	}
	Ok({ model: { model, hulls: bounds.hulls }, bones, room: $room, notes: $notes.concat(coated.notes).concat(alpha_notes).concat(if (is_crowd and coated.kind != 0) ["the crowd has materials with holes or glass, which `troops` draws solid"] else []).concat(socket_notes).concat(mask_notes) })
}

# The name of a model and the number of its level of detail, from the name of a node:
# `Rider_lod2` is level 2 of `Rider`, and a name without the ending is level 0.
level_name : Str -> { name : Str, level : U64 }
level_name = |full| {
	bytes = full.to_utf8()
	digit = (bytes.last() ?? 0).to_u64()
	if bytes.len() > 5 and digit >= '1' and digit <= '3' and full.with_ascii_lowercased().drop_suffix(Str.from_utf8(bytes.take_last(1)) ?? "").ends_with("_lod") {
		{ name: Str.from_utf8(bytes.drop_last(5)) ?? full, level: digit - '0' }
	} else {
		{ name: full, level: 0 }
	}
}

# How far the surface of a coarse level is from the real one, for a model of this size: a
# quarter of the side of its triangles, if they lie over the whole model.
coarse_error : F64, U64 -> F64
coarse_error = |wide, corners| wide / (4 * (corners // 3).to_f64().sqrt())

# The next F32 that is not smaller, or a little more.
rounded_up : F64 -> F32
rounded_up = |x| (x * 1.000001).to_f32_wrap()

joint_row : Bones.Joint -> Pose.Joint
joint_row = |{ rest: r, parent, .. }| {
	rest = { x: r.x.to_f32_wrap(), y: r.y.to_f32_wrap(), z: r.z.to_f32_wrap(), qx: r.qx.to_f32_wrap(), qy: r.qy.to_f32_wrap(), qz: r.qz.to_f32_wrap(), qw: r.qw.to_f32_wrap(), s: r.s.to_f32_wrap() }
	Pose.joint_of(rest, { parent, groups: 0 })
}

# What moves the vertices of node `i`, and the matrix from its mesh to the model.
hold_of : Context, Bones, Mat, U64 -> Try((Mesh.Hold, Mat, Bones), [Refused(Str)])
hold_of = |{ scene, is_kit, .. }, bones, start, i| match scene.node(i).skin.whole() {
	Ok(_) if is_kit => Err(Refused("the node `${scene.node(i).name}` has a skeleton, which a model of a kit cannot have"))
	Ok(s) => match bones.skin(s) {
		Ok(skin) => Ok((Skin(skin.numbers), skin.to_model, bones))
		Err(NotFound) => Err(Refused("the node `${scene.node(i).name}` names a skin that does not exist"))
	}
	Err(_) => match bones.holder(scene, i) {
		Ok((joint, to_model)) => Ok((One(joint), to_model, bones))
		Err(NotFound) => {
			to_model = Space.times(start, scene.between(Scene.none, i))
			if bones.joints().is_empty() {
				Ok((Still, to_model, bones))
			} else {
				(more, joint) = bones.with_still()?
				Ok((One(joint), to_model, more))
			}
		}
	}
}

# The last byte of a vertex is the wind or the light of the sky, for all parts of a material alike.
other_of : Coat.Material, List(Mesh.Part) -> Try([Nothing, Wind, Occlusion], [Refused(Str)])
other_of = |coat, parts| match (parts.any(|p| p.wind.is_ok()), parts.any(|p| p.occlusion.is_ok())) {
	(Bool.True, Bool.True) => Err(Refused("the material `${coat.name}` has the vertex attributes _WIND and _OCCLUSION. A vertex has room for one of them"))
	(Bool.True, _) => Ok(Wind)
	(_, Bool.True) => Ok(Occlusion)
	_ => Ok(Nothing)
}

# The materials with their rectangles, and the one kind that the whole model has.
finished : List(Coat.Material), List([Nothing, Wind, Occlusion]), List(Mesh.Rect), Bool -> { list : List(Gltf.Material), kind : U32, notes : List(Str) }
finished = |coats, others, rects, one_sided| {
	is_glass = |c| c.kind == Glass
	all_glass = coats.all(is_glass)
	mixed = !all_glass and coats.any(is_glass)
	has_holes = coats.any(
		|c| match c.kind {
			Mask(_) => Bool.True
			_ => Bool.False
		},
	)
	two_sided = !one_sided and coats.any(|c| c.two_sided)
	list = coats.map2(others, |coat, other| (coat, other)).map2(
		rects,
		|(coat, other), r| {
			cutoff = match coat.kind {
				Mask(least) => least
				Glass => if (mixed and coat.base_map.is_ok()) 0.5 else 0
				Solid => 0
			}
			is_used = Coat.has_maps(coat) and r.u1 >= r.u0
			{ coat, cutoff, rect: if (is_used) r else { u0: 0, v0: 0, u1: 1, v1: 1 }, other }
		},
	)
	{
		list,
		kind: if (all_glass) 2 else if (has_holes or mixed or two_sided) 1 else 0,
		notes: if (mixed) ["the model has transparent and solid materials. All are drawn solid, with holes where a texture is clear. Make the transparent part a model of its own"] else [],
	}
}

sockets_of : Context, Bones -> Try((List({ name : Str, row : Pack.Socket }), List(Str)), [Refused(Str)])
sockets_of = |{ scene, options, is_kit, is_crowd, .. }, bones| {
	if is_kit or is_crowd {
		return Ok(([], []))
	}
	asked = (options.?sockets ?? []).map_try(
		|s| match scene.named(s.node) {
			Ok(node) => Ok({ name: s.name, node })
			Err(NotFound) => Err(no_node(scene, s.node))
		},
	)?
	own = scene.order().keep_oks(
		|node| {
			n = scene.node(node)
			match n.extras.get("socket").text() {
				Ok(name) => Ok({ name, node })
				Err(_) => {
					lower = n.name.with_ascii_lowercased()
					if ((lower.starts_with("socket_") or lower.starts_with("socket.")) and n.name.count_utf8_bytes() > 7) Ok({ name: Str.from_utf8(n.name.to_utf8().drop_first(7)) ?? n.name, node }) else Err(NotFound)
				}
			}
		},
	).keep_if(|s| !asked.any(|a| a.node == s.node))
	all = asked.concat(own)
	if all.len() > 64 {
		return Err(Refused("the model has more than 64 sockets"))
	}
	if bones.joints().is_empty() {
		return Ok(([], if (all.is_empty()) [] else ["the model has sockets and no skeleton, so the sockets are left out"]))
	}
	rows = all.map_try(
		|{ name, node }| {
			(joint, m) = bones.holder(scene, node) ? |_| Refused("the socket `${name}` has no joint above it")
			p = match Space.to_place(m) {
				Ok(place) => place
				Err(_) => return Err(Refused("the socket `${name}` has different scales along its axes"))
			}
			Ok({ name, row: { joint, x: p.x.to_f32_wrap(), y: p.y.to_f32_wrap(), z: p.z.to_f32_wrap(), qx: p.qx.to_f32_wrap(), qy: p.qy.to_f32_wrap(), qz: p.qz.to_f32_wrap(), qw: p.qw.to_f32_wrap() } })
		},
	)?
	Ok((rows, []))
}

no_node : Scene, Str -> [Refused(Str)]
no_node = |scene, name| {
	names = scene.order().take_first(20).map(|i| scene.node(i).name)
	Refused("the options name the node `${name}`, which the file does not have. It has: ${Str.join_with(names, ", ")}${if (scene.order().len() > 20) ", .." else ""}")
}

masks_of : Context, Bones -> Try((List({ name : Str, joints : List(U32) }), List(Str)), [Refused(Str)])
masks_of = |{ scene, options, is_kit, .. }, bones| {
	if is_kit {
		return Ok(([], []))
	}
	asked = (options.?masks ?? []).map_try(
		|m| match scene.named(m.node) {
			Ok(node) => Ok({ name: m.name, node })
			Err(NotFound) => Err(no_node(scene, m.node))
		},
	)?
	own = scene.order().keep_oks(|node| scene.node(node).extras.get("mask").text().map_ok(|name| { name, node }))
	all = asked.concat(own)
	if all.len() > 32 {
		return Err(Refused("the file has more than 32 masks"))
	}
	if bones.joints().is_empty() {
		return Ok(([], if (all.is_empty()) [] else ["the model has masks and no skeleton, so the masks are left out"]))
	}
	list = all.map_try(
		|{ name, node }| {
			joints = bones.below(scene, node)
			if (joints.is_empty()) Err(Refused("the mask `${name}` has no joints")) else Ok({ name, joints })
		},
	)?
	Ok((list, []))
}

# The name of a clip without the name of its skeleton in front (`Armature|Walk`) and `_loop`
# behind.
short_name : Str -> { name : Str, loops : Bool }
short_name = |full| {
	last = full.split_on("|").last() ?? full
	lower = last.with_ascii_lowercased()
	loops = lower.ends_with("_loop") or lower.ends_with("-loop") or lower.ends_with(".loop")
	{ name: if (loops) Str.from_utf8(last.to_utf8().drop_last(5)) ?? last else last, loops }
}

clips_of : Context, Bones, Str, List(List(Bones.Hull)) -> Try((List(ClipDraft), List(Str)), [Refused(Str)])
clips_of = |{ doc, scene, options, is_crowd, .. }, bones, file_name, hulls| {
	rate = options.?rate ?? 30
	if !(rate >= 1 and rate <= 240) {
		return Err(Refused("the option `rate` is not from 1 to 240"))
	}
	trees = doc.json.get("animations").items()
	if trees.len() > 1024 {
		return Err(Refused("the file has more than 1024 animations"))
	}
	has_mesh = scene.order().any(|i| !scene.node(i).mesh.is_null())
	named = trees.map_with_index(
		|tree, i| {
			full = tree.get("name").text() ?? (if (trees.len() == 1 and !has_mesh) file_name else "clip_${i.to_str()}")
			short = short_name(full)
			{ tree, full, short }
		},
	)
	changes = options.?clips ?? []
	match changes.find_first(|c| !named.any(|n| n.full == c.clip or n.short.name == c.clip)) {
		Ok(c) => return Err(Refused("the options name the clip `${c.clip}`, which the file does not have. It has: ${Str.join_with(named.map(|n| n.short.name), ", ")}"))
		Err(_) => {}
	}
	if bones.joints().is_empty() {
		return Ok(([], if (trees.is_empty()) [] else ["the animations of the file move no mesh, so they are left out"]))
	}
	(list, _) = named.fold_try(
		([], Clips.max_keys),
		|(before, keys_left), { tree, full, short }| {
			change = changes.find_first(|c| c.clip == full or c.clip == short.name)
			extras = tree.get("extras")
			name = match change {
				Ok(c) => c.?call ?? short.name
				Err(_) => short.name
			}
			in_file = short.loops or extras.get("loop").is_true()
			loops = match change {
				Ok(c) => c.?loops ?? in_file
				Err(_) => in_file
			}
			about = |Refused(why)| Refused("the clip `${full}`: ${why}")
			poses = Clips.read(doc, scene, bones, tree, { rate, loops, keys_left }).map_err(about)?
			asked = match change {
				Ok(c) => c.?markers ?? []
				Err(_) => []
			}
			markers = markers_of(asked.concat(markers_in(extras)), poses.seconds).map_err(about)?
			per_second = if (poses.samples > 1) (poses.samples - 1).to_f32() / poses.seconds else 0
			stored = if (is_crowd) Clips.flat(poses, bones) else { keys: poses.keys, extent: poses.extent }
			row = { seconds: poses.seconds, loops, joints: bones.joints().len().to_u32_wrap(), keys_per_second: per_second, first_key: 0, samples: poses.samples.to_u32_wrap(), extent: stored.extent, markers }
			measured = |_| if (loops) hulls.fold(0.F64, |most, h| most.max(Clips.pace(poses, bones, h))) else 0
			pace = match change {
				Ok(c) => c.?pace ?? measured({})
				Err(_) => measured({})
			}
			if !(pace >= 0 and pace < 1000000) {
				return Err(about(Refused("the option `pace` is not a number of at least 0")))
			}
			clip = { name, row, keys: stored.keys, pace: pace.to_f32_wrap() }
			Ok((before.append({ clip, poses }), keys_left - poses.samples * bones.joints().len()))
		},
	)?
	Ok((list, []))
}

# The markers in the custom properties of an animation: `markers` with a time or a list of times
# for each name.
markers_in : Tree -> List({ name : Str, at : List(F64) })
markers_in = |extras| extras.get("markers").fields().map(
	|{ name, value }| {
		at = match value {
			Number(n) => [n]
			_ => value.items().keep_oks(|t| t.number())
		}
		{ name, at }
	},
)

markers_of : List({ name : Str, at : List(F64) }), F32 -> Try(List(Pack.Marker), [Refused(Str)])
markers_of = |named, seconds| {
	all = named.join_map(|{ name, at }| at.map(|t| { name, at: t.to_f32_wrap() }))
	if all.len() > 256 {
		return Err(Refused("it has more than 256 markers"))
	}
	match all.find_first(|m| !(m.at >= 0 and m.at <= seconds)) {
		Ok(m) => return Err(Refused("the marker `${m.name}` at ${m.at.to_str()} s is not inside of its ${seconds.to_str()} s"))
		Err(_) => {}
	}
	Ok(all.sort_with(|a, b| if (a.at < b.at) Before else if (a.at > b.at) After else Same))
}

# The radius of a model for culling must also cover its poses.
widened : Draft, List(ClipDraft), Bones -> Gltf.Model
widened = |{ model, hulls }, clips, bones| {
	row = model.row
	most = clips.fold(row.radius, |r, c| r.max(rounded_up(Clips.radius(c.poses, bones, hulls))))
	{ ..model, row: { ..row, radius: most } }
}
