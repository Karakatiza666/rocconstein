import Glb
import Tone
import Tree

## The materials of a file.
Coat :: [].{

	## `emitted` is linear light. `base` is an sRGB colour with r in the low byte. The maps are
	## numbers of images in the file. `rough_map` has roughness in g and metal in b, and
	## `shade_map` has occlusion in r. `glow_map` is an sRGB picture that `emitted` is multiplied
	## with. `uv_set` and `uv` say which texture coordinates the maps
	## use: u = a * u + b * v + c, v = d * u + e * v + f.
	Material : {
		name : Str,
		emitted : { r : F64, g : F64, b : F64 },
		base : U32,
		rough : F64,
		metal : F64,
		kind : [Solid, Mask(F64), Glass],
		two_sided : Bool,
		base_map : Try(U64, [None]),
		normal_map : Try(U64, [None]),
		rough_map : Try(U64, [None]),
		shade_map : Try(U64, [None]),
		glow_map : Try(U64, [None]),
		uv_set : U64,
		uv : { a : F64, b : F64, c : F64, d : F64, e : F64, f : F64 },
		scatter : [NoScatter, Scatter(Coat.Scatter)],
		# A page of its own.
		tile : Bool,
	}

	## The light through a surface. `weight` holds when there is no `weight_map`, the number of a grey picture.
	## `tint` is an sRGB colour with r in the low byte. The others are the numbers of through.wgsl in `stage`.
	Scatter : { kind : [Leaf, Solid, Skin, Hero], weight : F64, weight_map : Try(U64, [None]), tint : U32, reach : F64, power : F64, bend : F64 }

	## What an author says about the light through a material. A field that is left out has the value of `scattered`.
	## `Map` is the path of a grey picture: white lets the most light through. `reach` is in metres. For skin, `tint`
	## is the share of `reach` for red, green and blue.
	Scattered : [
		Leaf({ weight ?: Coat.Weight, tint ?: U32, power ?: F64, reach ?: F64 }),
		Solid({ weight ?: Coat.Weight, tint ?: U32, power ?: F64, bend ?: F64, reach ?: F64 }),
		Skin({ weight ?: Coat.Weight, tint ?: U32, reach ?: F64, hero ?: Bool }),
	]

	Weight : [Same(F64), Map(Str)]

	## The numbers of a `Scattered`. `find` gives the number of the picture with a path.
	scattered : Coat.Scattered, Str, (Str -> Try(U64, [Refused(Str)])) -> Try(Coat.Scatter, [Refused(Str)])
	scattered = |given, name, find| {
		(made, weight) = match given {
			Leaf(g) => ({ kind: Leaf, weight: 1, weight_map: Err(None), tint: g.?tint ?? 0xFF_FFFF, reach: g.?reach ?? 0.05, power: g.?power ?? 4, bend: 0 }, g.?weight ?? Same(1))
			Solid(g) => ({ kind: Solid, weight: 1, weight_map: Err(None), tint: g.?tint ?? 0xFF_FFFF, reach: g.?reach ?? 0.1, power: g.?power ?? 4, bend: g.?bend ?? 0.3 }, g.?weight ?? Same(1))
			Skin(g) => ({ kind: if (g.?hero ?? Bool.False) Hero else Skin, weight: 1, weight_map: Err(None), tint: g.?tint ?? 0xA4_C8FF, reach: g.?reach ?? 0.0015, power: 1, bend: 0 }, g.?weight ?? Same(1))
		}
		wrong = |what| Err(Refused("the material `${name}` has a `scatter` whose ${what}"))
		if !(made.reach >= 0 and made.reach <= 100) {
			return wrong("`reach` is not from 0 to 100 metres")
		}
		if !(made.power >= 1 and made.power <= 64) {
			return wrong("`power` is not from 1 to 64")
		}
		if !(made.bend >= 0 and made.bend <= 1) {
			return wrong("`bend` is not from 0 to 1")
		}
		if made.tint > 0xFF_FFFF {
			return wrong("`tint` has more than red, green and blue")
		}
		match weight {
			Same(w) => if (w >= 0 and w <= 1) Ok({ ..made, weight: w }) else wrong("`weight` is not from 0 to 1")
			Map(path) => Ok({ ..made, weight_map: Ok(find(path)?) })
		}
	}

	## The material of a primitive that names none, by the glTF specification.
	plain : Coat.Material
	plain = {
		name: "",
		emitted: { r: 0, g: 0, b: 0 },
		base: 0xFFFF_FFFF,
		rough: 1,
		metal: 1,
		kind: Solid,
		two_sided: Bool.False,
		base_map: Err(None),
		normal_map: Err(None),
		rough_map: Err(None),
		shade_map: Err(None),
		glow_map: Err(None),
		uv_set: 0,
		uv: { a: 1, b: 0, c: 0, d: 0, e: 1, f: 0 },
		scatter: NoScatter,
		tile: Bool.False,
	}

	weight_map : Coat.Material -> Try(U64, [None])
	weight_map = |m| match m.scatter {
		Scatter(s) => s.weight_map
		NoScatter => Err(None)
	}

	has_maps : Coat.Material -> Bool
	has_maps = |m| m.base_map.is_ok() or m.normal_map.is_ok() or m.rough_map.is_ok() or m.shade_map.is_ok() or m.glow_map.is_ok() or Coat.weight_map(m).is_ok()

	## The material without the maps that have one value everywhere. `same` gives the colour of such an
	## image. The numbers of the material take the value. Occlusion has no number, so a dark map stays.
	folded : Coat.Material, (U64 -> Try(U32, [None])) -> Coat.Material
	folded = |m, same| {
		value = |map| map.map_ok(same) ?? Err(None)
		part = |colour, shift| colour.shr_zf_wrap(shift).bitwise_and(255)
		based = match value(m.base_map) {
			Err(None) => m
			Ok(c) => {
				one = |shift| Tone.light_of(part(m.base, shift)) * Tone.light_of(part(c, shift))
				{ ..m, base_map: Err(None), base: Tone.colour_of(one(0), one(8), one(16), part(m.base, 24).to_f64() * part(c, 24).to_f64() / 65025) }
			}
		}
		roughened = match value(m.rough_map) {
			Err(None) => based
			Ok(c) => { ..based, rough_map: Err(None), rough: m.rough * part(c, 8).to_f64() / 255, metal: m.metal * part(c, 16).to_f64() / 255 }
		}
		shaded = if (value(m.shade_map).map_ok(|c| part(c, 0)) == Ok(255)) { ..roughened, shade_map: Err(None) } else roughened
		is_middle = |b| b == 127 or b == 128
		level = value(m.normal_map).map_ok(|c| is_middle(part(c, 0)) and is_middle(part(c, 8))) == Ok(True)
		levelled = if (level) { ..shaded, normal_map: Err(None) } else shaded
		flat = match levelled.scatter {
			Scatter(s) => match value(s.weight_map) {
				Ok(c) => { ..levelled, scatter: Scatter({ ..s, weight: part(c, 0).to_f64() / 255, weight_map: Err(None) }) }
				Err(None) => levelled
			}
			NoScatter => levelled
		}
		match value(m.glow_map) {
			Err(None) => flat
			Ok(c) => {
				one = |light, shift| light * Tone.light_of(part(c, shift))
				{ ..flat, glow_map: Err(None), emitted: { r: one(m.emitted.r, 0), g: one(m.emitted.g, 8), b: one(m.emitted.b, 16) } }
			}
		}
	}

	## Material `i`, and what of it a pack cannot show.
	read : Glb.Doc, U64 -> Try((Coat.Material, List(Str)), [Refused(Str)])
	read = |doc, i| {
		tree = doc.json.get("materials").items().get(i) ? |_| Refused("material ${i.to_str()} is missing")
		name = tree.get("name").text() ?? "material ${i.to_str()}"
		pbr = tree.get("pbrMetallicRoughness")
		base = pbr.get("baseColorFactor").items().map(|t| t.number() ?? 1)
		light = tree.get("emissiveFactor").items().map(|t| t.number() ?? 0)
		more = tree.get("extensions")
		strength = more.get("KHR_materials_emissive_strength").get("emissiveStrength").number() ?? 1
		part = |list, k, other| {
			n = list.get(k) ?? other
			if (n >= 0 and n < 1000000) n else other
		}
		bright = |k| part(light, k, 0) * part([strength], 0, 1)
		glow = if (bright(0) + bright(1) + bright(2) > 0) tree.get("emissiveTexture") else Null
		infos = [pbr.get("baseColorTexture"), tree.get("normalTexture"), pbr.get("metallicRoughnessTexture"), tree.get("occlusionTexture"), glow]
		image = |k| match infos.get(k) ?? Null {
			Null => Ok(Err(None))
			info => image_of(doc, info, name).map_ok(|n| Ok(n))
		}
		(base_map, normal_map, rough_map, shade_map, glow_map) = (image(0)?, image(1)?, image(2)?, image(3)?, image(4)?)
		used = infos.keep_if(|t| !t.is_null())
		lead = used.first() ?? Null
		kind = match tree.get("alphaMode").text() ?? "OPAQUE" {
			"MASK" => Mask(part([tree.get("alphaCutoff").number() ?? 0.5], 0, 0.5))
			"BLEND" => Glass
			_ => Solid
		}
		notes = [
			if (used.all(|t| set_of(t) == set_of(lead) and move_of(t) == move_of(lead))) "" else "the textures of the material `${name}` use different texture coordinates. All of them get those of the first one",
			if (more.get("KHR_materials_unlit").is_null()) "" else "the material `${name}` is unlit in its file and lit in the game",
		].keep_if(|t| t != "")
		material = {
			name,
			emitted: { r: bright(0), g: bright(1), b: bright(2) },
			base: Tone.colour_of(part(base, 0, 1), part(base, 1, 1), part(base, 2, 1), part(base, 3, 1)),
			rough: part([pbr.get("roughnessFactor").number() ?? 1], 0, 1).min(1),
			metal: part([pbr.get("metallicFactor").number() ?? 1], 0, 1).min(1),
			kind,
			two_sided: tree.get("doubleSided").is_true(),
			base_map,
			normal_map,
			rough_map,
			shade_map,
			glow_map,
			uv_set: set_of(lead),
			uv: move_of(lead),
			scatter: NoScatter,
			tile: Bool.False,
		}
		Ok((material, notes))
	}
}

transform_of : Tree -> Tree
transform_of = |info| info.get("extensions").get("KHR_texture_transform")

set_of : Tree -> U64
set_of = |info| transform_of(info).get("texCoord").whole() ?? (info.get("texCoord").whole() ?? 0)

move_of : Tree -> { a : F64, b : F64, c : F64, d : F64, e : F64, f : F64 }
move_of = |info| {
	t = transform_of(info)
	pair = |name, other| {
		list = t.get(name).items().map(|n| n.number() ?? other)
		(list.get(0) ?? other, list.get(1) ?? other)
	}
	(x, y) = pair("offset", 0)
	(sx, sy) = pair("scale", 1)
	angle = t.get("rotation").number() ?? 0
	(s, c) = if (angle == 0) (0, 1) else (angle.sin(), angle.cos())
	{ a: c * sx, b: s * sy, c: x, d: 0 - s * sx, e: c * sy, f: y }
}

image_of : Glb.Doc, Tree, Str -> Try(U64, [Refused(Str)])
image_of = |doc, info, name| {
	texture = doc.json.get("textures").items().get(info.get("index").whole() ?? U64.highest) ?? Null
	image = texture.get("source").whole() ? |_| Refused("the material `${name}` has a texture that is not a PNG or a JPEG")
	tree = doc.json.get("images").items().get(image) ? |_| Refused("the material `${name}` has a texture without a picture")
	if tree.get("bufferView").is_null() {
		Err(Refused("the material `${name}` has a picture in another file. Export the file with its pictures inside"))
	} else {
		Ok(image)
	}
}

# Tests.

# Each map with one value goes into the numbers of the material. A dark occlusion, a tilted normal and a map with more
# values stay.
expect {
	maps = { ..Coat.plain, base: 0x80FF_FFFF, emitted: { r: 2, g: 2, b: 2 }, base_map: Ok(0), normal_map: Ok(1), rough_map: Ok(2), shade_map: Ok(2), glow_map: Ok(3) }
	colours = |list| |i| list.get(i) ?? Err(None)
	all = Coat.folded(maps, colours([Ok(0xFF10_2030), Ok(0xFFFF_8080), Ok(0xFF00_FFFF), Ok(0xFF00_00FF)]))
	some = Coat.folded(maps, colours([Err(None), Ok(0xFFFF_8090), Ok(0xFFFF_0010), Err(None)]))
	!Coat.has_maps(all) and all.base == 0x8010_2030 and (all.rough, all.metal) == (1, 0) and all.emitted == { r: 2, g: 0, b: 0 }
		and (some.base_map, some.normal_map, some.rough_map, some.shade_map, some.glow_map) == (Ok(0), Ok(1), Err(None), Ok(2), Ok(3)) and (some.rough, some.metal) == (0, 1)
}
