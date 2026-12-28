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
	}

	## The material of a primitive that names none, by the glTF specification.
	plain : Coat.Material
	plain = {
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
	}

	has_maps : Coat.Material -> Bool
	has_maps = |m| m.base_map.is_ok() or m.normal_map.is_ok() or m.rough_map.is_ok() or m.shade_map.is_ok() or m.glow_map.is_ok()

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
