import assets.Vertex
import Bones
import Coat
import Glb exposing [View]
import Space exposing [Mat, Vec]
import Tone
import Tree

## The triangles of a model as the vertices and indices of a pack (the README of `draw`).
Mesh :: [].{

	## What moves the vertices: nothing, one joint, or the joints of a skin with their numbers in
	## the skeleton.
	Hold : [Still, One(U32), Skin(List(U32))]

	## A primitive of the file. `order` names the vertices that it uses, in the order of their
	## first use, and `corners` counts in `order`.
	Part : {
		slot : U32,
		to_model : Mat,
		hold : Mesh.Hold,
		points : View,
		normals : Try(View, [None]),
		uvs : Try(View, [None]),
		colours : Try(View, [None]),
		joints : Try(View, [None]),
		weights : Try(View, [None]),
		# The share of the colour of the team, the wind and the light of the sky, from 0 to 1.
		team : Try(View, [None]),
		wind : Try(View, [None]),
		occlusion : Try(View, [None]),
		order : List(U32),
		corners : List(U32),
	}

	## The room that the parts of a file have left, so that a small file with many copies of one
	## mesh cannot fill the memory.
	Room : { vertices : U64, corners : U64 }

	all_room : Mesh.Room
	all_room = { vertices: 8_388_608, corners: 25_165_824 }

	## The extent and the box of the parts, and what each joint moves. `rects` has the lowest and highest texture
	## coordinates of each material.
	Bounds : { low : Vec, high : Vec, radius : F64, rects : List(Rect), hulls : List(Bones.Hull) }

	Rect : { u0 : F64, v0 : F64, u1 : F64, v1 : F64 }

	## `NoTriangles` for points and lines.
	part : Glb.Doc, Tree, { slot : U32, to_model : Mat, hold : Mesh.Hold, uv_set : U64 }, Mesh.Room -> Try((Mesh.Part, Mesh.Room), [Refused(Str), NoTriangles])
	part = |doc, tree, { slot, to_model, hold, uv_set }, room| {
		mode = tree.get("mode").whole() ?? 4
		if mode < 4 or mode > 6 {
			return Err(NoTriangles)
		}
		fields = tree.get("attributes")
		points = Glb.accessor(doc, fields.get("POSITION").whole() ? |_| NoTriangles, "VEC3")?
		optional = |name, type| match fields.get(name).whole() {
			Err(_) => Ok(Err(None))
			Ok(i) => {
				v = Glb.accessor(doc, i, type)?
				if (v.count == points.count) Ok(Ok(v)) else Err(Refused("${name} and POSITION have different lengths"))
			}
		}
		normals = optional("NORMAL", "VEC3")?
		uvs = optional("TEXCOORD_${uv_set.to_str()}", "VEC2")?
		colours = match optional("COLOR_0", "VEC3") {
			Ok(v) => v
			Err(_) => optional("COLOR_0", "VEC4")?
		}
		joints = optional("JOINTS_0", "VEC4")?
		weights = optional("WEIGHTS_0", "VEC4")?
		(team, wind, occlusion) = (optional("_TEAM", "SCALAR")?, optional("_WIND", "SCALAR")?, optional("_OCCLUSION", "SCALAR")?)
		numbers = match tree.get("indices").whole() {
			Err(_) => Err(None)
			Ok(i) => Ok(Glb.accessor(doc, i, "SCALAR")?)
		}
		count = match numbers {
			Ok(v) => v.count
			Err(None) => points.count
		}
		triangles = if (mode == 4) count // 3 else count.minus_saturated(2)
		if points.count > room.vertices or 3 * triangles > room.corners {
			return Err(Refused("the file has more than 8 million vertices or triangles, counted with all copies of its meshes"))
		}
		turned = Space.determinant(to_model) < 0
		number = |k| {
			at = place_in(mode, turned, k)
			match numbers {
				Ok(v) => Glb.index_at(v, at, 0)
				Err(None) => at.to_u32_wrap()
			}
		}
		(order, corners) = if (normals.is_ok()) shared(points.count, 3 * triangles, number)? else split(points.count, 3 * triangles, number)?
		Ok((
			{ slot, to_model, hold, points, normals, uvs, colours, joints, weights, team, wind, occlusion, order, corners },
			{ vertices: room.vertices - points.count, corners: room.corners - 3 * triangles },
		))
	}

	bounds : List(Mesh.Part), List(Coat.Material), Bones -> Try(Mesh.Bounds, [Refused(Str)])
	bounds = |parts, materials, bones| {
		far = 1000000000.F64
		start = {
			low: { x: far, y: far, z: far },
			high: { x: 0 - far, y: 0 - far, z: 0 - far },
			radius: 0,
			rects: materials.map(|_| { u0: far, v0: far, u1: 0 - far, v1: 0 - far }),
			hulls: bones.joints().map(|_| Bones.bare),
		}
		parts.fold_try(start, |b, p| part_bounds(b, p, materials, bones))
	}

	## Whether the colours of a part have an alpha below 1.
	has_alpha : Mesh.Part -> Bool
	has_alpha = |p| match p.colours {
		Ok(c) => c.width == 4 and p.order.any(|i| Glb.at(c, i.to_u64(), 3) < 1)
		Err(None) => Bool.False
	}

	## The vertices of the parts, as `Vertex` lays them out. Positions are parts of
	## `extent`. `two`: a vertex keeps the two joints with the largest weights, which come first.
	vertices : List(Mesh.Part), List(Coat.Material), List(Mesh.Rect), { extent : F64, skinned : Bool, two : Bool } -> Try(List(U8), [Refused(Str)])
	vertices = |parts, materials, rects, { extent, skinned, two }| {
		count = parts.fold(0.U64, |n, p| n + p.order.len())
		start = List.with_capacity(count * (if (skinned) Vertex.skinned_bytes else Vertex.bytes))
		parts.fold_try(
			start,
			|out, p| {
				material = materials.get(p.slot.to_u64()) ?? Coat.plain
				rect = rects.get(p.slot.to_u64()) ?? { u0: 0, v0: 0, u1: 1, v1: 1 }
				put_part(out, p, material, rect, { extent, skinned, two })
			},
		)
	}

	## An extent for positions up to `size`: 32,767 steps of a power of two. The steps start at the
	## origin of a model, so points at multiples of a power of two are exact in models of all sizes.
	extent_for : F64 -> F32
	extent_for = |size| {
		var $extent = 32767.F64
		while $extent < size {
			$extent = $extent * 2
		}
		while $extent / 2 >= size and $extent > smallest_extent {
			$extent = $extent / 2
		}
		$extent.to_f32_wrap()
	}

	## The indices of the parts, which count from the first vertex of the model.
	indices : List(Mesh.Part) -> List(U8)
	indices = |parts| {
		start = List.with_capacity(4 * parts.fold(0.U64, |n, p| n + p.corners.len()))
		parts.fold(
			(start, 0.U32),
			|(out, first), p| {
				base = first
				(p.corners.fold(out, |o, c| word(o, base + c)), first + p.order.len().to_u32_wrap())
			},
		).0
	}
}

smallest_extent : F64
smallest_extent = 0.000001

word : List(U8), U32 -> List(U8)
word = |out, w| out.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap())

# The place of corner `k` in the list of a primitive: triangles, a strip or a fan. A mirror
# turns the triangles around.
place_in : U64, Bool, U64 -> U64
place_in = |mode, turned, k| {
	(t, own) = (k // 3, k % 3)
	c = if (turned and own > 0) 3 - own else own
	match mode {
		4 => 3 * t + c
		# Every other triangle of a strip turns the other way.
		5 => if (t % 2 == 1 and c < 2) t + 1 - c else t + c
		_ => if (c == 0) 0 else t + c
	}
}

outside : [Refused(Str)]
outside = Refused("an index is larger than the number of vertices")

# Each used vertex once.
shared : U64, U64, (U64 -> U32) -> Try((List(U32), List(U32)), [Refused(Str)])
shared = |count, corners, number| {
	var $places = List.repeat(0xFFFF_FFFF.U32, count)
	var $order = List.with_capacity(count.min(corners))
	var $corners = List.with_capacity(corners)
	var $k = 0.U64
	while $k < corners {
		i = number($k)
		if i.to_u64() >= count {
			return Err(outside)
		}
		old = $places.get(i.to_u64()) ?? 0
		if old == 0xFFFF_FFFF {
			new = $order.len().to_u32_wrap()
			$places = $places.set(i.to_u64(), new) ?? []
			$order = $order.append(i)
			$corners = $corners.append(new)
		} else {
			$corners = $corners.append(old)
		}
		$k = $k + 1
	}
	Ok(($order, $corners))
}

# Without normals each triangle is flat and has three vertices of its own.
split : U64, U64, (U64 -> U32) -> Try((List(U32), List(U32)), [Refused(Str)])
split = |count, corners, number| {
	var $order = List.with_capacity(corners)
	var $corners = List.with_capacity(corners)
	var $k = 0.U64
	while $k < corners {
		i = number($k)
		if i.to_u64() >= count {
			return Err(outside)
		}
		$order = $order.append(i)
		$corners = $corners.append($k.to_u32_wrap())
		$k = $k + 1
	}
	Ok(($order, $corners))
}

vec : View, U32 -> Vec
vec = |v, i| {
	k = i.to_u64()
	{ x: Glb.at(v, k, 0), y: Glb.at(v, k, 1), z: Glb.at(v, k, 2) }
}

# The texture coordinates of a vertex in its picture.
uv_at : Mesh.Part, Coat.Material, U32 -> (F64, F64)
uv_at = |p, { uv, .. }, i| match p.uvs {
	Err(None) => (0, 0)
	Ok(v) => {
		(x, y) = (Glb.at(v, i.to_u64(), 0), Glb.at(v, i.to_u64(), 1))
		(uv.a * x + uv.b * y + uv.c, uv.d * x + uv.e * y + uv.f)
	}
}

part_bounds : Mesh.Bounds, Mesh.Part, List(Coat.Material), Bones -> Try(Mesh.Bounds, [Refused(Str)])
part_bounds = |b, p, materials, bones| {
	material = materials.get(p.slot.to_u64()) ?? Coat.plain
	joints = bones.joints()
	var $low = b.low
	var $high = b.high
	var $radius = b.radius
	var $rect = b.rects.get(p.slot.to_u64()) ?? { u0: 0, v0: 0, u1: 0, v1: 0 }
	var $hulls = b.hulls
	for i in p.order {
		at = Space.point(p.to_model, vec(p.points, i))
		far = Space.length(at)
		if !(far < 1000000) {
			return Err(Refused("a vertex lies more than 1,000 km away, or its position is not a number"))
		}
		$low = { x: $low.x.min(at.x), y: $low.y.min(at.y), z: $low.z.min(at.z) }
		$high = { x: $high.x.max(at.x), y: $high.y.max(at.y), z: $high.z.max(at.z) }
		$radius = $radius.max(far)
		(u, v) = uv_at(p, material, i)
		if !(u.abs() < 1000000 and v.abs() < 1000000) {
			return Err(Refused("a texture coordinate is too large or not a number"))
		}
		$rect = { u0: $rect.u0.min(u), v0: $rect.v0.min(v), u1: $rect.u1.max(u), v1: $rect.v1.max(v) }
		match p.hold {
			Still => {}
			One(j) => {
				$hulls = held($hulls, joints, j, at, True)
			}
			Skin(numbers) => {
				(four, weights) = bind_of(p, numbers, i)?
				weight = |shift| weights.shr_zf_wrap(shift).bitwise_and(255)
				most = weight(0).max(weight(8)).max(weight(16)).max(weight(24))
				for shift in [0.U8, 8, 16, 24] {
					if weight(shift) > 0 {
						$hulls = held($hulls, joints, four.shr_zf_wrap(shift).bitwise_and(255), at, weight(shift) == most)
					}
				}
			}
		}
	}
	rects = b.rects.set(p.slot.to_u64(), $rect) ?? []
	Ok({ low: $low, high: $high, radius: $radius, rects, hulls: $hulls })
}

# Joint `j` moves the vertex `at`. `leads`: no other joint moves it more.
held : List(Bones.Hull), List(Bones.Joint), U32, Vec, Bool -> List(Bones.Hull)
held = |hulls, joints, j, at, leads| {
	i = j.to_u64()
	match joints.get(i) {
		Ok({ rest, .. }) => {
			distance = Space.distance(at, { x: rest.x, y: rest.y, z: rest.z }) / rest.s
			old = hulls.get(i) ?? Bones.bare
			grown = if leads {
				{
					far: old.far,
					low: { x: old.low.x.min(at.x), y: old.low.y.min(at.y), z: old.low.z.min(at.z) },
					high: { x: old.high.x.max(at.x), y: old.high.y.max(at.y), z: old.high.z.max(at.z) },
				}
			} else {
				old
			}
			hulls.set(i, { ..grown, far: old.far.max(distance) }) ?? []
		}
		Err(_) => hulls
	}
}

# The four joints of a vertex and their weights in parts of 255, one byte each. A joint without
# weight is 0.
bind_of : Mesh.Part, List(U32), U32 -> Try((U32, U32), [Refused(Str)])
bind_of = |p, numbers, i| match (p.joints, p.weights) {
	(Ok(joints), Ok(weights)) => {
		k = i.to_u64()
		weight = |c| {
			w = Glb.at(weights, k, c)
			if (w > 0 and w < 1000000) w else 0
		}
		(w0, w1, w2, w3) = (weight(0), weight(1), weight(2), weight(3))
		sum = w0 + w1 + w2 + w3
		if sum <= 0 {
			return Ok((numbers.get(0) ?? 0, 255))
		}
		part = |w| (w / sum * 255 + 0.5).to_u32_wrap()
		(b0, b1, b2, b3) = (part(w0), part(w1), part(w2), part(w3))
		joint = |b, c| if (b == 0) Ok(0) else numbers.get(Glb.index_at(joints, k, c).to_u64()).map_err(|_| Refused("a vertex names a joint that its skin does not have"))
		(j0, j1, j2, j3) = (joint(b0, 0)?, joint(b1, 1)?, joint(b2, 2)?, joint(b3, 3)?)
		# The largest weight takes the rounding errors of all.
		most = b0.max(b1).max(b2).max(b3)
		lead = if (b0 == most) 0.U8 else if (b1 == most) 8 else if (b2 == most) 16 else 24
		error = (255.U32).minus_wrap(b0 + b1 + b2 + b3)
		Ok((j0 + 256 * j1 + 65536 * j2 + 16777216 * j3, (b0 + 256 * b1 + 65536 * b2 + 16777216 * b3).plus_wrap(error.shl_wrap(lead))))
	}
	_ => Err(Refused("a mesh with a skin has no joints or weights"))
}

# The two joints with the largest weights, the largest one first. They share 255 as before.
two_of : (U32, U32) -> (U32, U32)
two_of = |(four, weights)| {
	byte = |w, i| w.shr_zf_wrap(8 * i).bitwise_and(255)
	largest = |but| [0.U8, 1, 2, 3].fold(if (but == 0) 1 else 0, |best, i| if (i != but and byte(weights, i) > byte(weights, best)) i else best)
	a = largest(4)
	b = largest(a)
	(wa, wb) = (byte(weights, a), byte(weights, b))
	kept = (255 * wa + (wa + wb) // 2) // (wa + wb)
	if (kept == 255) (byte(four, a), 255) else (byte(four, a) + 256 * byte(four, b), kept + 256 * (255 - kept))
}

# The alpha of a vertex: the type of the light through its material, with the opacity.
light_of : Coat.Material, F64 -> U32
light_of = |{ scatter, .. }, opacity| match scatter {
	NoScatter => Vertex.alpha(Opaque)
	Scatter({ kind, .. }) => match kind {
		Leaf => Vertex.alpha(Leaf(opacity))
		Solid => Vertex.alpha(Solid(opacity))
		Skin => Vertex.alpha(Skin(opacity))
		Hero => Vertex.alpha(Hero(opacity))
	}
}

put_part : List(U8), Mesh.Part, Coat.Material, Mesh.Rect, { extent : F64, skinned : Bool, two : Bool } -> Try(List(U8), [Refused(Str)])
put_part = |before, p, material, rect, { extent, skinned, two }| {
	k = if (extent > 0) 1 / extent else 0
	for_normals = Space.for_normals(p.to_model)
	(wide, high) = (rect.u1 - rect.u0, rect.v1 - rect.v0)
	(ku, kv) = (if (wide > 0) 1 / wide else 0, if (high > 0) 1 / high else 0)
	var $out = before
	var $n = 0.U64
	while $n < p.order.len() {
		i = p.order.get($n) ?? 0
		at = Space.point(p.to_model, vec(p.points, i))
		normal = match p.normals {
			Ok(v) => Space.point(for_normals, vec(v, i))
			Err(None) => flat_normal(p, $n)
		}
		(nx, ny) = packed_normal(normal)
		(u, v) = uv_at(p, material, i)
		colour = match p.colours {
			Err(None) => 0x00FF_FFFF + 16777216 * light_of(material, 1)
			Ok(c) => {
				one = |n| Glb.at(c, i.to_u64(), n)
				Tone.colour_of(one(0), one(1), one(2), 0) + 16777216 * light_of(material, if (c.width == 4) one(3).max(0).min(1) else 1)
			}
		}
		$out = $out
			|> Vertex.put({
				x: snorm(at.x * k),
				y: snorm(at.y * k),
				z: snorm(at.z * k),
				nx,
				ny,
				u: unorm((u - rect.u0) * ku),
				v: unorm((v - rect.v0) * kv),
				colour,
				material: p.slot,
				team: byte_at(p.team, i),
				other: byte_at(if (p.wind.is_ok()) p.wind else p.occlusion, i),
			})
		if skinned {
			all = match p.hold {
				Still => (0, 255)
				One(j) => (j, 255)
				Skin(numbers) => bind_of(p, numbers, i)?
			}
			(four, weights) = if (two) two_of(all) else all
			$out = $out |> word(four) |> word(weights)
		}
		$n = $n + 1
	}
	Ok($out)
}

# A number from 0 to 1 of a vertex as a byte, 255 without the attribute.
byte_at : Try(View, [None]), U32 -> U32
byte_at = |view, i| match view {
	Err(None) => 255
	Ok(v) => Tone.part255(Glb.at(v, i.to_u64(), 0))
}

# The numbers of `Vertex.Parts` for a normal of any length: of the four around it, those whose
# direction is nearest.
packed_normal : Vec -> (U32, U32)
packed_normal = |n| {
	one = Vertex.normal_one.to_f64()
	(ex, ey) = fold_normal(n)
	(x, y) = ((ex + 1) * one, (ey + 1) * one)
	(low_x, low_y) = (x.to_u32_wrap(), y.to_u32_wrap())
	most = 2 * Vertex.normal_one
	fit = |a, b| {
		(fx, fy) = (a.to_f64() / one - 1, b.to_f64() / one - 1)
		z = 1 - fx.abs() - fy.abs()
		t = (0 - z).max(0)
		open = |e| if (e >= 0) e - t else e + t
		v = { x: open(fx), y: open(fy), z }
		(v.x * n.x + v.y * n.y + v.z * n.z) / Space.length(v)
	}
	[(low_x + 1, low_y), (low_x, low_y + 1), (low_x + 1, low_y + 1)].fold(
		{ best: (low_x, low_y), most_fit: fit(low_x, low_y) },
		|now, (a, b)| {
			here = fit(a, b)
			if (a <= most and b <= most and here > now.most_fit) { best: (a, b), most_fit: here } else now
		},
	).best
}

# The normal of the triangle of vertex `n` of `order`, which has three vertices of its own.
flat_normal : Mesh.Part, U64 -> Vec
flat_normal = |p, n| {
	at = |c| Space.point(p.to_model, vec(p.points, p.order.get(n - n % 3 + c) ?? 0))
	(a, b, c) = (at(0), at(1), at(2))
	(ux, uy, uz) = (b.x - a.x, b.y - a.y, b.z - a.z)
	(vx, vy, vz) = (c.x - a.x, c.y - a.y, c.z - a.z)
	{ x: uy * vz - uz * vy, y: uz * vx - ux * vz, z: ux * vy - uy * vx }
}

# A normal of any length folded onto a square (octahedral), as `model.wgsl` unfolds it.
fold_normal : Vec -> (F64, F64)
fold_normal = |n| {
	size = n.x.abs() + n.y.abs() + n.z.abs()
	if !(size > 0 and size.is_finite()) {
		return (0, 0)
	}
	(x, y) = (n.x / size, n.y / size)
	sign = |v| if (v >= 0) 1.F64 else -1
	if (n.z >= 0) (x, y) else ((1 - y.abs()) * sign(x), (1 - x.abs()) * sign(y))
}

snorm : F64 -> U32
snorm = |x| {
	size = (x.abs().min(1) * 32767 + 0.5).to_u32_wrap()
	if (x < 0) (0.U32).minus_wrap(size).bitwise_and(0xFFFF) else size
}

unorm : F64 -> U32
unorm = |x| (x.max(0).min(1) * 65535 + 0.5).to_u32_wrap()

# Tests.

# The joints 4, 1, 2 and 3 with the weights 80, 15, 60 and 100: 3 and 4 stay, with 142 and 113. A
# single joint in the last place, and four equal ones.
expect two_of((0x0302_0104, 0x643C_0F50)) == (0x0403, 142 + 256 * 113)
	and two_of((0x0900_0000, 0xFF00_0000)) == (9, 255)
	and two_of((0x0403_0201, 0x4040_4040)) == (0x0201, 128 + 256 * 127)

expect [-2.F64, -1, -0.5, 0, 0.5, 1, 2].map(snorm) == [32769, 32769, 49152, 0, 16384, 32767, 32767]

expect [-1.F64, 0, 0.5, 1, 2].map(unorm) == [0, 0, 32768, 65535, 65535]

# The steps are powers of two, also for a model without a size.
expect [32767.F64, 32768, 2, 0.9].map(Mesh.extent_for) == [32767, 65534, 3.9998779296875, 0.999969482421875] and Mesh.extent_for(0) > 0

# The four neighbours of a direction: no number of 10 bits is nearer than the one that is taken.
# The first normal rounds to numbers whose direction is not the nearest.
expect {
	at = |x, y| {
		(fx, fy) = (x.to_f64() / 511 - 1, y.to_f64() / 511 - 1)
		z = 1 - fx.abs() - fy.abs()
		t = (0 - z).max(0)
		out = |e| if (e >= 0) e - t else e + t
		(out(fx), out(fy), z)
	}
	fit = |n, (x, y, z)| (x * n.x + y * n.y + z * n.z) / (x * x + y * y + z * z).sqrt()
	steps = [0.U32, 1, 2, 3, 4]
	normals = [{ x: 0.3, y: 0.52, z: -0.8 }, { x: 0.61, y: -0.2, z: 0.77 }, { x: -0.7, y: -0.7, z: 0.1 }, { x: 0.123, y: 0.456, z: 0.789 }]
	normals.all(
		|n| {
			(x, y) = packed_normal(n)
			most = fit(n, at(x, y))
			steps.all(|a| steps.all(|b| fit(n, at(x + a - 2, y + b - 2)) <= most + 0.0000000001))
		},
	)
}

expect [{ x: 0, y: 0, z: 2 }, { x: 3, y: 0, z: 0 }, { x: 0, y: -1, z: 0 }, { x: 0, y: 0, z: 0 }].map(packed_normal) == [(511, 511), (1022, 511), (511, 0), (511, 511)]

# The axes, a diagonal below, and a normal without a length.
expect [{ x: 0, y: 0, z: 2 }, { x: 3, y: 0, z: 0 }, { x: 0, y: 0, z: -1 }, { x: 1, y: -1, z: -2 }, { x: 0, y: 0, z: 0 }].map(fold_normal) == [(0, 0), (1, 0), (1, 1), (0.75, -0.75), (0, 0)]
