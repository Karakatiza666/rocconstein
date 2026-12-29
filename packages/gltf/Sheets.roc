import assets.Pack
import Coat
import Files
import Png
import Texture

## The textures of the models of a pack as sheets: array textures in groups of a base colour
## sheet, its normal map and its map of occlusion, roughness and metal (the README of `draw`).
## A model uses one group, so all its textures of one role get the same size.
Sheets :: { groups : List(Group) }.{

	## A picture of a file. `id` is `Files.id_of(bytes)`.
	Image : { number : U64, bytes : List(U8), id : Str }

	new : Sheets
	new = { groups: [] }

	## The bit of the word `maps` for a map of emitted light, which is the base colour of the
	## next layer.
	has_glow : U32
	has_glow = 0x100000

	## Add the textures of a model. For each material: its layer with the bits for its maps, for
	## the word `maps` of a row. `group` is for `Sheets.finish`.
	add : Sheets, List(Coat.Material), List(Sheets.Image) -> Try({ sheets : Sheets, group : Try(U64, [None]), maps : List(U32) }, [Refused(Str)])
	add = |sheets, coats, images| {
		sets = coats.map_try(|coat| set_of(coat, images))?
		runs = sets.map(run_of)
		if runs.all(|r| r.is_empty()) {
			return Ok({ sheets, group: Err(None), maps: coats.map(|_| 0) })
		}
		bases = largest(sets, |s| s.trio.base)
		key = { base: if (bases == (0, 0)) largest(sets, |s| s.glow) else bases, normal: largest(sets, |s| s.trio.normal), orm: largest(sets, |s| s.trio.orm) }
		at = sheets.groups.find_first_index(|g| g.key == key and with_layers(g.layers, runs).len() <= 256) ?? sheets.groups.len()
		old = sheets.groups.get(at) ?? { key, layers: [] }
		layers = with_layers(old.layers, runs)
		if layers.len() > 256 {
			return Err(Refused("the model has more than 256 different sets of textures"))
		}
		group = { key, layers }
		groups = if (at == sheets.groups.len()) sheets.groups.append(group) else sheets.groups.set(at, group) ?? []
		maps = sets.map(
			|s| {
				bit = |map, b| if (map == NoMap) 0.U32 else b
				(place_of(layers, run_of(s)) ?? 0).to_u32_wrap() + bit(s.trio.base, 0x10000) + bit(s.trio.normal, 0x20000) + bit(s.trio.orm, 0x40000) + (if (s.shaded) 0x80000 else 0) + bit(s.glow, Sheets.has_glow)
			},
		)
		Ok({ sheets: { groups }, group: Ok(at), maps })
	}

	## The textures of all sheets for the encoder. `finish` needs a run of each.
	textures : Sheets -> List(Texture.Spec)
	textures = |{ groups }| Texture.unique(groups.join_map(|g| plans_of(g).join_map(|p| p.layers)))

	## The sheets of all groups, and the first sheet of each group. `encoded` has the output for
	## each of `textures`. What a game needs before it starts goes into `first`, the other levels
	## into `later`.
	finish : Sheets, List(List(U8)), { first : Files, later : Files } -> Try({ files : { first : Files, later : Files }, sheets : List(Pack.Sheet), firsts : List(U32) }, [Damaged(Str)])
	finish = |sheets, encoded, files| {
		(stored, places) = store_all(Sheets.textures(sheets), encoded, files)?
		Ok(
			sheets.groups.fold(
				{ files: stored, sheets: [], firsts: [] },
				|acc, group| { ..acc, sheets: acc.sheets.concat(plans_of(group).map(|p| sheet_of(p, places))), firsts: acc.firsts.append(acc.sheets.len().to_u32_wrap()) },
			),
		)
	}
}

# The slices of a texture in the file of the pack.
Place : { key : Str, small : List(Pack.Section), whole : Pack.Section }

# The files whose channels make the picture, and the size of the largest one.
Picture : { width : U64, height : U64, from : List({ channels : U32, id : Str, bytes : List(U8) }) }

Map : [NoMap, Map(Picture)]

Trio : { base : Map, normal : Map, orm : Map }

# (0, 0) for a role that no material has.
Key : { base : (U64, U64), normal : (U64, U64), orm : (U64, U64) }

Group : { key : Key, layers : List(Trio) }

# The maps of one material. `shaded`: red of `orm` is occlusion.
Maps : { trio : Trio, shaded : Bool, glow : Map }

no_maps : Trio
no_maps = { base: NoMap, normal: NoMap, orm: NoMap }

all_channels : U32
all_channels = 15

picture_of : List(U8), Str -> Try(Picture, [Refused(Str)])
picture_of = |bytes, id| {
	{ width, height, .. } = Png.size(bytes)?
	Ok({ width, height, from: [{ channels: all_channels, id, bytes }] })
}

# No file, so the texture has only its `fill`.
empty : Picture
empty = { width: 1, height: 1, from: [] }

found : List(Sheets.Image), Try(U64, [None]) -> Try(Map, [Refused(Str)])
found = |images, map| match map {
	Err(None) => Ok(NoMap)
	Ok(number) => {
		image = images.find_first(|i| i.number == number) ? |_| Refused("a picture is missing")
		Ok(Map(picture_of(image.bytes, image.id)?))
	}
}

set_of : Coat.Material, List(Sheets.Image) -> Try(Maps, [Refused(Str)])
set_of = |coat, images| {
	find = |map| found(images, map)
	(rough, shade) = (find(coat.rough_map)?, find(coat.shade_map)?)
	Ok({ trio: { base: find(coat.base_map)?, normal: find(coat.normal_map)?, orm: joined(rough, shade) }, shaded: shade != NoMap, glow: find(coat.glow_map)? })
}

# One picture with occlusion in r, roughness in g and metal in b from two of the file.
joined : Map, Map -> Map
joined = |rough, shade| {
	only = |p, channels| p.from.map(|f| { ..f, channels })
	match (rough, shade) {
		(Map(r), Map(s)) if r != s => Map({ width: r.width.max(s.width), height: r.height.max(s.height), from: only(s, 1).concat(only(r, 14)) })
		(NoMap, Map(s)) => Map({ ..s, from: only(s, 1) })
		_ => rough
	}
}

largest : List(Maps), (Maps -> Map) -> (U64, U64)
largest = |sets, role| sets.fold(
	(0.U64, 0.U64),
	|(w, h), s| match role(s) {
		Map(p) => (w.max(p.width), h.max(p.height))
		NoMap => (w, h)
	},
)

# The layers of a material: one, and one more for a map of emitted light.
run_of : Maps -> List(Trio)
run_of = |{ trio, glow, .. }| if glow != NoMap {
	[trio, { ..no_maps, base: glow }]
} else if trio == no_maps {
	[]
} else {
	[trio]
}

place_of : List(Trio), List(Trio) -> Try(U64, [NotFound])
place_of = |layers, run| layers.map_with_index(|_, i| i).find_first(|i| layers.sublist({ start: i, len: run.len() }) == run)

with_layers : List(Trio), List(List(Trio)) -> List(Trio)
with_layers = |layers, runs| runs.fold(layers, |list, run| if (run.is_empty() or place_of(list, run).is_ok()) list else list.concat(run))

# A sheet before its textures are encoded.
Plan : { format : Pack.SheetFormat, layers : List(Texture.Spec) }

# The sheets of a group: the base colours, the normals, and occlusion, roughness and metal.
plans_of : Group -> List(Plan)
plans_of = |{ key, layers }| {
	base = [{ format: Colour, layers: specs_of(layers.map(|l| l.base), key.base, Colour, white) }]
	# A linear sheet behind the base is the normal map, so a group with only the other map needs
	# one that changes nothing.
	normal = if (key.normal == (0, 0) and key.orm == (0, 0)) [] else [{ format: Normal, layers: specs_of(layers.map(|l| l.normal), key.normal, Normal, level) }]
	orm = if (key.orm == (0, 0)) [] else [{ format: Mask, layers: specs_of(layers.map(|l| l.orm), key.orm, Mask, white) }]
	base.concat(normal).concat(orm)
}

# Texels that change nothing: white, and a normal that points straight out.
white : U32
white = 0xFFFF_FFFF

level : U32
level = 0xFFFF_8080

# One texture for each layer. A layer without a map gets that of another layer, which takes no
# room in the file.
specs_of : List(Map), (U64, U64), Texture.Role, U32 -> List(Texture.Spec)
specs_of = |maps, (w, h), role, fill| {
	(width, height) = if (w == 0) (1, 1) else (w, h)
	spare = maps.keep_oks(
		|m| match m {
			Map(p) => Ok(p)
			NoMap => Err({})
		},
	).first() ?? empty
	maps.map(
		|map| {
			{ from, .. } = match map {
				Map(p) => p
				NoMap => spare
			}
			{ role, width, height, levels: All, fill, parts: from.map(|{ channels, id, bytes }| { channels, left: 0, top: 0, width, height, id, bytes }) }
		},
	)
}

store_all : List(Texture.Spec), List(List(U8)), { first : Files, later : Files } -> Try(({ first : Files, later : Files }, List(Place)), [Damaged(Str)])
store_all = |specs, encoded, files| {
	var $first = files.first
	var $later = files.later
	var $places = []
	for (spec, output) in specs.map2(encoded, |spec, output| (spec, output)) {
		{ small, whole } = Texture.slices(spec, output).map_err(|Unreadable(n)| Damaged(spec.parts.get(n).map_ok(|p| p.id) ?? ""))?
		(next, small_ones) = small.fold(
			($first, []),
			|(f, list), s| {
				(g, section) = f.encoded(s.bytes, s.size)
				(g, list.append(section))
			},
		)
		# A texture without small levels is small itself.
		(first, later, section) = if small.is_empty() {
			(f, place) = next.encoded(whole.bytes, whole.size)
			(f, $later, place)
		} else {
			(f, place) = $later.encoded(whole.bytes, whole.size)
			(next, f, place)
		}
		$first = first
		$later = later
		$places = $places.append({ key: Texture.key_of(spec), small: small_ones, whole: section })
	}
	Ok(({ first: $first, later: $later }, $places))
}

# First the small levels of all layers, then all levels.
sheet_of : Plan, List(Place) -> Pack.Sheet
sheet_of = |{ format, layers }, places| {
	own = layers.keep_oks(|spec| places.find_first(|p| p.key == Texture.key_of(spec)))
	{ width, height, levels } = match layers {
		[spec, ..] => { width: spec.width.to_u32_wrap(), height: spec.height.to_u32_wrap(), levels: Texture.levels_of(spec) }
		[] => { width: 1, height: 1, levels: 1 }
	}
	{ width, height, layers: layers.len().to_u32_wrap(), variants: [{ variant: Any, format, levels, layers: own.join_map(|p| p.small).concat(own.map(|p| p.whole)) }] }
}

# Tests.

test_image : U64, U64, U8 -> Sheets.Image
test_image = |number, side, shade| {
	bytes = Png.encode({ width: side, height: side, rgba: List.repeat(shade, 4 * side * side) })
	{ number, bytes, id: Files.id_of(bytes) }
}

# A JPEG of a size, of which only the head is read.
test_jpeg : U64, U8 -> Sheets.Image
test_jpeg = |number, side| {
	bytes = [0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0, side, 0, side, 3, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0]
	{ number, bytes, id: Files.id_of(bytes) }
}

# The sheets with their sizes, and for each layer the images and the channels that it takes from them.
test_plans : Sheets, List(Sheets.Image) -> List((Pack.SheetFormat, (U64, U64), List(List((U64, U32)))))
test_plans = |{ groups }, images| groups.join_map(plans_of).map(
	|{ format, layers }| {
		size = layers.first().map_ok(|l| (l.width, l.height)) ?? (0, 0)
		number = |id| images.find_first(|i| i.id == id).map_ok(|i| i.number) ?? 99
		(format, size, layers.map(|l| l.parts.map(|p| (number(p.id), p.channels))))
	},
)

# Equal materials share a layer, and a small texture grows to the size of the largest one.
expect {
	images = [test_image(0, 1, 7), test_image(1, 2, 9)]
	coat = |n| { ..Coat.plain, base_map: Ok(n) }
	added = Sheets.new.add([coat(0), coat(1), coat(0), Coat.plain], images)?
	added.maps == [0x10000, 0x10001, 0x10000, 0] and test_plans(added.sheets, images) == [(Colour, (2, 2), [[(0, 15)], [(1, 15)]])]
}

# Occlusion goes into red. A roughness map without occlusion stays as it is, without the bit for
# occlusion. The normal sheet in front of it changes nothing. A JPEG works as a PNG does.
expect {
	images = [test_image(0, 1, 7), test_image(1, 2, 9), test_jpeg(2, 4)]
	orm = |rough, shade| {
		added = Sheets.new.add([{ ..Coat.plain, rough_map: rough, shade_map: shade }], images)?
		Ok((added.maps, test_plans(added.sheets, images).drop_first(1)))
	}
	level_sheet = (Normal, (1, 1), [[]])
	orm(Ok(0), Ok(1)) == Ok(([0xC0000], [level_sheet, (Mask, (2, 2), [[(1, 1), (0, 14)]])]))
		and orm(Ok(0), Ok(0)) == Ok(([0xC0000], [level_sheet, (Mask, (1, 1), [[(0, 15)]])]))
		and orm(Ok(0), Err(None)) == Ok(([0x40000], [level_sheet, (Mask, (1, 1), [[(0, 15)]])]))
		and orm(Err(None), Ok(1)) == Ok(([0xC0000], [level_sheet, (Mask, (2, 2), [[(1, 1)]])]))
		and orm(Ok(2), Ok(1)) == Ok(([0xC0000], [level_sheet, (Mask, (4, 4), [[(1, 1), (2, 14)]])]))
}

# Each file fills its texture, also a smaller one.
expect {
	images = [test_image(0, 1, 7), test_image(1, 2, 9)]
	added = Sheets.new.add([{ ..Coat.plain, base_map: Ok(0) }, { ..Coat.plain, base_map: Ok(1), rough_map: Ok(0), shade_map: Ok(1) }], images)?
	specs = Sheets.textures(added.sheets)
	specs.len() == 4 and specs.all(|s| s.parts.all(|p| (p.left, p.top, p.width, p.height) == (0, 0, s.width, s.height)))
}

# Emitted light is the base colour of the layer behind the one of the material, in the size of
# the base colours. A material without a base map and one with only a base map have their own.
expect {
	images = [test_image(0, 1, 7), test_image(1, 2, 9)]
	coat = |base_map, glow_map| { ..Coat.plain, base_map, glow_map }
	added = Sheets.new.add([coat(Ok(0), Ok(1)), coat(Err(None), Ok(1)), coat(Ok(0), Ok(1)), coat(Ok(0), Err(None))], images)?
	alone = Sheets.new.add([coat(Err(None), Ok(1))], images)?
	added.maps == [0x110000, 0x100002, 0x110000, 0x10000]
		and test_plans(added.sheets, images) == [(Colour, (1, 1), [[(0, 15)], [(1, 15)], [(0, 15)], [(1, 15)]])]
		and alone.maps == [0x100000] and test_plans(alone.sheets, images) == [(Colour, (2, 2), [[(1, 15)], [(1, 15)]])]
}

# The layers with the same texture have the same sections. The small levels come first.
expect {
	images = [test_image(0, 128, 7), test_image(1, 1, 9)]
	coat = |base_map, normal_map| { ..Coat.plain, base_map, normal_map }
	added = Sheets.new.add([coat(Ok(0), Err(None)), coat(Ok(1), Ok(1)), coat(Ok(0), Ok(1))], images)?
	specs = Sheets.textures(added.sheets)
	outputs = specs.map_with_index(|_, i| [if (i == 2) 0 else 2, 0, 0, 0].concat(List.repeat(i.to_u8_wrap(), 3)))
	done = added.sheets.finish(outputs, { first: Files.new(0), later: Files.new(1) })?
	parts = done.sheets.map(|s| s.variants.join_map(|v| v.layers.map(|l| (l.file, (if (l.file == 0) done.files.first else done.files.later).bytes().get(l.at) ?? 9, l.len, l.codec))))
	specs.map(|s| s.role) == [Colour, Colour, Normal] and done.firsts == [0]
		and parts == [[(0, 0, 2, Packed), (0, 1, 2, Packed), (0, 0, 2, Packed), (1, 0, 1, Packed), (1, 1, 1, Packed), (1, 0, 1, Packed)], [(0, 2, 3, Packed), (0, 2, 3, Packed), (0, 2, 3, Packed)]]
		and added.sheets.finish([[0, 0, 0, 0]], done.files).map_ok(|_| {}) == Err(Damaged(images.first()?.id))
}
