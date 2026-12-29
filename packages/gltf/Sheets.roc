import assets.Pack
import Coat
import Files
import Png exposing [Pixels]

## The textures of the models of a pack as sheets: array textures in groups of a base colour
## sheet, its normal map and its map of occlusion, roughness and metal (the README of `draw`).
## A model uses one group, so all its textures of one role get the same size.
Sheets :: { groups : List(Group), made : List(Made) }.{

	## A picture of a file. `id` is `Files.id_of(bytes)`.
	Image : { number : U64, bytes : List(U8), id : Str }

	new : Sheets
	new = { groups: [], made: [] }

	## The bit of the word `maps` for a map of emitted light, which is the base colour of the
	## next layer.
	has_glow : U32
	has_glow = 0x100000

	## Add the textures of a model. For each material: its layer with the bits for its maps, for
	## the word `maps` of a row. `group` is for `Sheets.finish`.
	add : Sheets, List(Coat.Material), List(Sheets.Image) -> Try({ sheets : Sheets, group : Try(U64, [None]), maps : List(U32), notes : List(Str) }, [Refused(Str)])
	add = |sheets, coats, images| {
		var $made = sheets.made
		var $sets = []
		var $notes = []
		var $work = 0.U64
		for coat in coats {
			before = $made.len()
			(set, shaded, made, notes) = set_of(coat, images, $made)?
			if made.len() > before {
				$work = $work + pixels_in(set.orm)
				enough($work)?
			}
			glow = found(images, coat.glow_map)?
			$sets = $sets.append({ trio: set, shaded, glow })
			$made = made
			$notes = $notes.concat(notes)
		}
		bases = largest($sets, |s| s.trio.base)
		base = if (bases == (0, 0)) largest($sets, |s| s.glow) else bases
		sets = $sets.map(|s| { ..s, glow: if (can_be(s.glow, base)) s.glow else NoMap })
		if sets != $sets {
			$notes = $notes.append("a texture for emitted light is a JPEG of another size than the base colours and is left out. Its material does not glow. Save the texture as PNG")
		}
		if sets.all(|s| run_of(s).is_empty()) {
			return Ok({ sheets: { groups: sheets.groups, made: $made }, group: Err(None), maps: coats.map(|_| 0), notes: $notes })
		}
		(normal, orm) = (largest(sets, |s| s.trio.normal), largest(sets, |s| s.trio.orm))
		resizes = [(base, |s| s.trio.base), (base, |s| s.glow), (normal, |s| s.trio.normal), (orm, |s| s.trio.orm)].map(|(to, role)| sets.count_if(|s| pixels_in(role(s)) > 0 and pixels_in(role(s)) != to.0 * to.1) * to.0 * to.1)
		enough($work + resizes.sum())?
		even = sets.map_try(
			|{ trio, shaded, glow }| Ok({ trio: { base: resized(trio.base, base)?, normal: resized(trio.normal, normal)?, orm: resized(trio.orm, orm)? }, shaded, glow: resized(glow, base)? }),
		)?
		key = { base, normal, orm }
		runs = even.map(run_of)
		at = sheets.groups.find_first_index(|g| g.key == key and with_layers(g.layers, runs).len() <= 256) ?? sheets.groups.len()
		old = sheets.groups.get(at) ?? { key, layers: [] }
		layers = with_layers(old.layers, runs)
		if layers.len() > 256 {
			return Err(Refused("the model has more than 256 different sets of textures"))
		}
		group = { key, layers }
		groups = if (at == sheets.groups.len()) sheets.groups.append(group) else sheets.groups.set(at, group) ?? []
		maps = even.map(
			|s| {
				bit = |map, b| if (map == NoMap) 0.U32 else b
				(place_of(layers, run_of(s)) ?? 0).to_u32_wrap() + bit(s.trio.base, 0x10000) + bit(s.trio.normal, 0x20000) + bit(s.trio.orm, 0x40000) + (if (s.shaded) 0x80000 else 0) + bit(s.glow, Sheets.has_glow)
			},
		)
		Ok({ sheets: { groups, made: $made }, group: Ok(at), maps, notes: $notes })
	}

	## The sheets of all groups, and the first sheet of each group.
	finish : Sheets, Files -> { files : Files, sheets : List(Pack.Sheet), firsts : List(U32) }
	finish = |{ groups, made: _ }, files| groups.fold(
		{ files, sheets: [], firsts: [] },
		|acc, { key, layers }| {
			(f1, base) = sheet_of(acc.files, layers.map(|l| l.base), key.base, Rgba8Srgb, white)
			# A linear sheet behind the base is the normal map, so a group with only the other map
			# needs one that changes nothing.
			has_normal = key.normal != (0, 0) or key.orm != (0, 0)
			(f2, normals) = if (has_normal) sheet_of(f1, layers.map(|l| l.normal), key.normal, Rgba8, level) else (f1, [])
			(f3, orms) = if (key.orm != (0, 0)) sheet_of(f2, layers.map(|l| l.orm), key.orm, Rgba8, white) else (f2, [])
			{ files: f3, sheets: acc.sheets.concat(base).concat(normals).concat(orms), firsts: acc.firsts.append(acc.sheets.len().to_u32_wrap()) }
		},
	)

	## Mip levels down to one pixel.
	levels_of : U64, U64 -> U32
	levels_of = |width, height| {
		var $side = width.max(height)
		var $levels = 1.U32
		while $side > 1 {
			$side = $side // 2
			$levels = $levels + 1
		}
		$levels
	}
}

Picture : { id : Str, bytes : List(U8), width : U64, height : U64, kind : [Png, Jpeg] }

Map : [NoMap, Map(Picture)]

Trio : { base : Map, normal : Map, orm : Map }

# (0, 0) for a role that no material has.
Key : { base : (U64, U64), normal : (U64, U64), orm : (U64, U64) }

Group : { key : Key, layers : List(Trio) }

# A joined picture, or the roughness map alone when the two cannot be joined.
Made : { id : Str, picture : Picture, shaded : Bool }

# The maps of one material. `shaded`: red of `orm` is occlusion.
Maps : { trio : Trio, shaded : Bool, glow : Map }

no_maps : Trio
no_maps = { base: NoMap, normal: NoMap, orm: NoMap }

pixels_in : Map -> U64
pixels_in = |map| match map {
	Map(p) => p.width * p.height
	NoMap => 0
}

# To decode, change and pack a picture takes about a quarter of a second for a million pixels.
enough : U64 -> Try({}, [Refused(Str)])
enough = |work| if (work <= 67_108_864) Ok({}) else Err(Refused("the bake must change too many textures. Give all textures of the model one size, and put occlusion, roughness and metal into the channels of one picture"))

picture_of : List(U8), Str -> Try(Picture, [Refused(Str)])
picture_of = |bytes, id| {
	{ width, height, kind } = Png.size(bytes)?
	Ok({ id, bytes, width, height, kind })
}

png_of : Pixels -> Picture
png_of = |p| {
	bytes = Png.encode(p)
	{ id: Files.id_of(bytes), bytes, width: p.width, height: p.height, kind: Png }
}

# One pixel that changes nothing: white, and a normal that points straight out.
white : Picture
white = png_of({ width: 1, height: 1, rgba: [255, 255, 255, 255] })

level : Picture
level = png_of({ width: 1, height: 1, rgba: [128, 128, 255, 255] })

found : List(Sheets.Image), Try(U64, [None]) -> Try(Map, [Refused(Str)])
found = |images, map| match map {
	Err(None) => Ok(NoMap)
	Ok(number) => {
		image = images.find_first(|i| i.number == number) ? |_| Refused("a picture is missing")
		Ok(Map(picture_of(image.bytes, image.id)?))
	}
}

can_be : Map, (U64, U64) -> Bool
can_be = |map, (width, height)| match map {
	Map(p) => p.kind == Png or (p.width == width and p.height == height)
	NoMap => True
}

# The base map, the normal map and the map with roughness, whether that has occlusion, the
# pictures made so far, and warnings.
set_of : Coat.Material, List(Sheets.Image), List(Made) -> Try((Trio, Bool, List(Made), List(Str)), [Refused(Str)])
set_of = |coat, images, made| {
	find = |map| found(images, map)
	(base, normal, rough, shade) = (find(coat.base_map)?, find(coat.normal_map)?, find(coat.rough_map)?, find(coat.shade_map)?)
	id = |map| match map {
		Map(p) => p.id
		NoMap => "none"
	}
	if id(rough) == id(shade) or shade == NoMap {
		return Ok(({ base, normal, orm: rough }, shade != NoMap, made, []))
	}
	key = "${id(shade)} ${id(rough)}"
	match made.find_first(|m| m.id == key) {
		Ok(m) => Ok(({ base, normal, orm: Map(m.picture) }, m.shaded, made, []))
		Err(_) => {
			(orm, note) = joined(rough, shade)?
			shaded = note == ""
			next = match orm {
				Map(picture) => made.append({ id: key, picture, shaded })
				NoMap => made
			}
			Ok(({ base, normal, orm }, shaded, next, if (shaded) [] else [note]))
		}
	}
}

# One picture with occlusion in r, roughness in g and metal in b from two of the file. With a
# warning, the occlusion is left out.
joined : Map, Map -> Try((Map, Str), [Refused(Str)])
joined = |rough, shade| match (rough, shade) {
	(Map(r), Map(s)) if r.kind == Png and s.kind == Png => {
		(width, height) = (r.width.max(s.width), r.height.max(s.height))
		a = scaled(Png.decode(r.bytes)?, width, height)
		b = scaled(Png.decode(s.bytes)?, width, height)
		Ok((Map(png_of({ width, height, rgba: mixed(a.rgba, |i, own| if (i % 4 == 0) b.rgba.get(i) ?? 255 else own) })), ""))
	}
	(NoMap, Map(s)) if s.kind == Png => {
		p = Png.decode(s.bytes)?
		Ok((Map(png_of({ ..p, rgba: mixed(p.rgba, |i, own| if (i % 4 == 0) own else 255) })), ""))
	}
	(NoMap, Map(_)) => Ok((NoMap, "a map of occlusion is a JPEG of its own and is left out. Save it as PNG, or put it into the red channel of the roughness map"))
	_ => Ok((rough, "a map of occlusion is left out, because it or the roughness map is a JPEG. Save both as PNG"))
}

mixed : List(U8), (U64, U8 -> U8) -> List(U8)
mixed = |rgba, f| {
	var $out = List.with_capacity(rgba.len())
	var $i = 0.U64
	while $i < rgba.len() {
		$out = $out.append(f($i, rgba.get($i) ?? 0))
		$i = $i + 1
	}
	$out
}

largest : List(Maps), (Maps -> Map) -> (U64, U64)
largest = |sets, role| sets.fold(
	(0.U64, 0.U64),
	|(w, h), s| match role(s) {
		Map(p) => (w.max(p.width), h.max(p.height))
		NoMap => (w, h)
	},
)

resized : Map, (U64, U64) -> Try(Map, [Refused(Str)])
resized = |map, (width, height)| match map {
	Map(p) if p.width != width or p.height != height =>
		if p.kind == Jpeg {
			Err(Refused("the textures of the model have different sizes, and the one with ${p.width.to_str()} x ${p.height.to_str()} pixels is a JPEG. Save it as PNG, or make it ${width.to_str()} x ${height.to_str()}"))
		} else {
			Ok(Map(png_of(scaled(Png.decode(p.bytes)?, width, height))))
		}
	_ => Ok(map)
}

# The picture in another size, with straight lines between the pixels.
scaled : Pixels, U64, U64 -> Pixels
scaled = |p, width, height|
	if p.width == width and p.height == height {
		p
	} else {
		var $out = List.with_capacity(4 * width * height)
		var $y = 0.U64
		while $y < height {
			(y0, y1, fy) = source(p.height, height, $y)
			var $x = 0.U64
			while $x < width {
				(x0, x1, fx) = source(p.width, width, $x)
				var $c = 0.U64
				while $c < 4 {
					c = $c
					at = |x, y| (p.rgba.get(4 * (y * p.width + x) + c) ?? 0).to_u64()
					top = at(x0, y0) * (256 - fx) + at(x1, y0) * fx
					low = at(x0, y1) * (256 - fx) + at(x1, y1) * fx
					$out = $out.append(((top * (256 - fy) + low * fy + 32768) // 65536).to_u8_wrap())
					$c = $c + 1
				}
				$x = $x + 1
			}
			$y = $y + 1
		}
		{ width, height, rgba: $out }
	}

# The two pixels of `from` around pixel `i` of `to`, and the part of the second one in 1 / 256.
source : U64, U64, U64 -> (U64, U64, U64)
source = |from, to, i| {
	# The middle of the pixel in 1 / 256 of a pixel of `from`, half a pixel lower.
	middle = ((2 * i + 1) * from * 128 // to).minus_saturated(128)
	first = middle // 256
	(first, (first + 1).min(from - 1), middle % 256)
}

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

# A sheet with one picture for each layer. A layer without one gets that of another layer, which
# takes no room in the file, or `other` when no layer has one.
sheet_of : Files, List(Map), (U64, U64), Pack.SheetFormat, Picture -> (Files, List(Pack.Sheet))
sheet_of = |files, maps, (w, h), format, other| {
	(width, height) = if (w == 0) (1, 1) else (w, h)
	pictures = maps.keep_oks(
		|m| match m {
			Map(p) => Ok(p)
			NoMap => Err({})
		},
	)
	spare = pictures.first() ?? other
	(after, sections) = maps.fold(
		(files, []),
		|(f, list), map| {
			picture = match map {
				Map(p) => p
				NoMap => spare
			}
			(next, section) = f.picture(picture.bytes, 4 * width * height)
			(next, list.append(section))
		},
	)
	sheet = {
		width: width.to_u32_wrap(),
		height: height.to_u32_wrap(),
		layers: maps.len().to_u32_wrap(),
		variants: [{ variant: Plain, format, levels: Sheets.levels_of(width, height), layers: sections }],
	}
	(after, [sheet])
}

# Tests.

expect [Sheets.levels_of(1, 1), Sheets.levels_of(1024, 16), Sheets.levels_of(5, 8192)] == [1, 11, 14]

expect scaled({ width: 1, height: 1, rgba: [1, 2, 3, 4] }, 2, 2).rgba == [1, 2, 3, 4, 1, 2, 3, 4, 1, 2, 3, 4, 1, 2, 3, 4]

expect scaled({ width: 2, height: 1, rgba: [0, 0, 0, 0, 200, 200, 200, 200] }, 4, 1).rgba.map_with_index(|b, i| (b, i)).keep_if(|(_, i)| i % 4 == 0).map(|(b, _)| b) == [0, 50, 150, 200]

test_image : U64, U64, U8 -> Sheets.Image
test_image = |number, side, shade| {
	p = png_of({ width: side, height: side, rgba: List.repeat(shade, 4 * side * side) })
	{ number, bytes: p.bytes, id: p.id }
}

# The pixels of the layers of a sheet.
test_layers : Files, Pack.Sheet -> List(List(U8))
test_layers = |files, sheet| sheet.variants.join_map(|v| v.layers.map(|s| (Png.decode(files.bytes().sublist({ start: s.at, len: s.len })) ?? { width: 0, height: 0, rgba: [] }).rgba))

# Equal materials share a layer, and a small texture grows to the size of the largest one.
expect {
	coat = |n| { ..Coat.plain, base_map: Ok(n) }
	added = Sheets.new.add([coat(0), coat(1), coat(0), Coat.plain], [test_image(0, 1, 7), test_image(1, 2, 9)])?
	done = added.sheets.finish(Files.new(0))
	added.maps == [0x10000, 0x10001, 0x10000, 0] and done.sheets.map(|s| (s.width, s.height, s.layers)) == [(2, 2, 2)]
		and done.sheets.map(|s| test_layers(done.files, s)) == [[List.repeat(7, 16), List.repeat(9, 16)]]
}

# Occlusion goes into red. A roughness map without occlusion stays as it is, without the bit for
# occlusion. The normal sheet in front of it changes nothing.
expect {
	coat = |shade| { ..Coat.plain, rough_map: Ok(0), shade_map: shade }
	images = [test_image(0, 1, 7), test_image(1, 1, 9)]
	orm = |shade| {
		added = Sheets.new.add([coat(shade)], images)?
		done = added.sheets.finish(Files.new(0))
		Ok((added.maps, done.sheets.map(|s| test_layers(done.files, s)).drop_first(1)))
	}
	orm(Ok(1)) == Ok(([0xC0000], [[[128, 128, 255, 255]], [[9, 7, 7, 7]]]))
		and orm(Ok(0)) == Ok(([0xC0000], [[[128, 128, 255, 255]], [[7, 7, 7, 7]]]))
		and orm(Err(None)) == Ok(([0x40000], [[[128, 128, 255, 255]], [[7, 7, 7, 7]]]))
}

# A JPEG of a size, of which only the head is read.
test_jpeg : U64, U8 -> Sheets.Image
test_jpeg = |number, side| {
	bytes = [0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0, side, 0, side, 3, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0]
	{ number, bytes, id: Files.id_of(bytes) }
}

# A roughness map in JPEG has no occlusion, and one of its own next to it is left out each time.
expect {
	images = [test_jpeg(0, 4), test_image(1, 4, 9)]
	coat = { ..Coat.plain, rough_map: Ok(0) }
	alone = Sheets.new.add([coat], images)?
	both = Sheets.new.add([{ ..coat, shade_map: Ok(1) }, { ..coat, shade_map: Ok(1), base: 0 }], images)?
	(alone.maps, alone.notes) == ([0x40000], []) and both.maps == [0x40000, 0x40000] and both.notes.len() == 1
}

# Emitted light is the base colour of the layer behind the one of the material, in the size of
# the base colours. A material without a base map and one with only a base map have their own.
expect {
	coat = |base_map, glow_map| { ..Coat.plain, base_map, glow_map }
	added = Sheets.new.add([coat(Ok(0), Ok(1)), coat(Err(None), Ok(1)), coat(Ok(0), Ok(1)), coat(Ok(0), Err(None))], [test_image(0, 1, 7), test_image(1, 2, 9)])?
	done = added.sheets.finish(Files.new(0))
	added.maps == [0x110000, 0x100002, 0x110000, 0x10000]
		and done.sheets.map(|s| test_layers(done.files, s)) == [[[7, 7, 7, 7], [9, 9, 9, 9], [7, 7, 7, 7], [9, 9, 9, 9]]]
}

# A JPEG of another size than the base colours cannot be the map of emitted light. Alone, it can.
expect {
	images = [test_image(0, 1, 7), test_jpeg(1, 4)]
	maps_of = |base_map| Sheets.new.add([{ ..Coat.plain, base_map, glow_map: Ok(1) }], images).map_ok(|a| (a.maps, a.notes.len()))
	maps_of(Ok(0)) == Ok(([0x10000], 1)) and maps_of(Err(None)) == Ok(([0x100000], 0))
}

# Only the heads of the pictures are read before the work is refused. The sizes are 8192 and
# 4096 by 4096.
expect {
	one = png_of({ width: 1, height: 1, rgba: [0, 0, 0, 0] }).bytes
	head = |number, wide| { number, id: number.to_str(), bytes: one.take_first(16).concat([0, 0, wide, 0, 0, 0, 16, 0]).concat(one.drop_first(24)) }
	images = [head(0, 32), head(1, 16), head(2, 16), head(3, 16)]
	match Sheets.new.add(images.map(|i| { ..Coat.plain, base_map: Ok(i.number) }), images) {
		Err(Refused(why)) => why.contains("too many textures")
		Ok(_) => Bool.False
	}
}
