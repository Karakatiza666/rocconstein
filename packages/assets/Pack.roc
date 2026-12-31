## The pack index: which packs an app has, which files and assets each pack holds, and how
## large they are. The bake writes it with `write_index` and `Library` reads it with
## `read_index`. README.md states the byte format.
Pack :: [].{

	## The first word of an index: the bytes "RPAK".
	magic : U32
	magic = 0x4B41_5052

	version : U32
	version = 4

	## The path of the index under the assets of the app.
	index_path : Str
	index_path = "packs.index"

	## The names of the models of all packs, which only `boink dev` reads: `196617 Houses.v_hall` in each line.
	names_path : Str
	names_path = "packs.names"

	max_index_bytes : U64
	max_index_bytes = 16_777_216

	## The model of a `Model.sheet` that has no texture.
	no_sheet : U32
	no_sheet = 0xFFFF_FFFF

	## `Picture`: a PNG, JPEG or WebP that the host decodes. `Packed`: the codecs of the engine.
	## The first byte of the section tells which one.
	Codec : [Raw, Deflate, Picture, Packed]

	## A device loads the files of `Any` and of one texture variant. A sheet of `Any` has a role
	## as its format, and serves every device.
	Variant : [Any, Plain, Bc, Astc]

	## The fixed buffers of a `Library`. `stride` gives the bytes of one element.
	Pool : [Vertices, Skinned, Indices, Materials, Joints, Keys]

	## `EacRg11` is only for the role `Normal`, on a device with ASTC.
	Format : [Rgba8, Rgba8Srgb, Bc5, Bc7, Bc7Srgb, Astc4x4, Astc4x4Srgb, EacRg11]

	## What the texels of a sheet are: a format of the GPU, or a role. For a role, the device
	## chooses the format of the GPU and makes the mip levels. `Normal` has x and y in red and
	## green. `Pixels` is pixel art, which no step may change.
	SheetFormat : [Rgba8, Rgba8Srgb, Bc5, Bc7, Bc7Srgb, Astc4x4, Astc4x4Srgb, Colour, Normal, Mask, Pixels]

	Mode : [Memory, Stream]

	File : { variant : Pack.Variant, path : Str, size : U64 }

	## A range of the file `file` of its pack: `len` stored bytes, `size` bytes after decoding.
	Section : { file : U32, at : U64, len : U64, size : U64, codec : Pack.Codec }

	## `count` elements that go to one pool.
	Block : { pool : Pack.Pool, count : U32, section : Pack.Section }

	## One texture array of one variant: a section per layer, each with all `levels`. A sheet
	## with a role can have two sections per layer: first one for each layer with the levels from
	## `small_level` on, then one for each layer with all levels.
	SheetVariant : { variant : Pack.Variant, format : Pack.SheetFormat, levels : U32, layers : List(Pack.Section) }

	Sheet : { width : U32, height : U32, layers : U32, variants : List(Pack.SheetVariant) }

	## `error` is the size of the largest detail that this level of detail removes.
	## `hero_count`: how many of these indices are triangles of hero skin. They come last.
	Lod : { first_index : U32, index_count : U32, error : F32, hero_count : U32 }

	## Offsets are relative to the blocks of the pack. `first_vertex` counts in `Skinned` when
	## `skinned` is true, else in `Vertices`. `kind` is the material kind of `draw`.
	Model : {
		cx : F32,
		cy : F32,
		cz : F32,
		radius : F32,
		extent : F32,
		kind : U32,
		sheet : U32,
		first_vertex : U32,
		skinned : Bool,
		casts : Bool,
		first_material : U32,
		first_joint : U32,
		joints : U32,
		lods : List(Pack.Lod),
		sockets : List(Pack.Socket),
	}

	## A rectangle of one layer of a sheet of the pack.
	Image : { sheet : U32, layer : U32, x : U32, y : U32, width : U32, height : U32 }

	## `ns`: the length in nanoseconds.
	Sound : { section : Pack.Section, ns : U64, mode : Pack.Mode }

	## `samples` poses of `joints` joints, so `samples * joints` elements of `Keys`. `extent` is
	## the scale of the translations. `markers` are in the order of their times.
	Clip : { seconds : F32, loops : Bool, joints : U32, keys_per_second : F32, first_key : U32, samples : U32, extent : F32, markers : List(Pack.Marker) }

	## A named moment of a clip, such as a footstep. `at` is in seconds.
	Marker : { name : Str, at : F32 }

	## A place on a joint of a model where a game attaches another model, such as a hand. The
	## position and the rotation are in the space of the model in its rest pose.
	Socket : { joint : U32, x : F32, y : F32, z : F32, qx : F32, qy : F32, qz : F32, qw : F32 }

	## `ids`: `ids_hash` of the asset names. `needs`: numbers of the packs that load with this one.
	Entry : {
		name : Str,
		ids : U32,
		needs : List(U32),
		files : List(Pack.File),
		blocks : List(Pack.Block),
		sheets : List(Pack.Sheet),
		models : List(Pack.Model),
		images : List(Pack.Image),
		sounds : List(Pack.Sound),
		fonts : List(Pack.Section),
		clips : List(Pack.Clip),
		data : List(Pack.Section),
	}

	## Entry `i` is pack number `i + 1`.
	Index : { packs : List(Pack.Entry) }

	## The first level whose sides have at most 64 texels.
	small_level : U32, U32 -> U32
	small_level = |width, height| {
		var $side = if (width > height) width else height
		var $level = 0.U32
		while $side > 64 {
			$side = $side // 2
			$level = $level + 1
		}
		$level
	}

	stride : Pack.Pool -> U32
	stride = |pool| match pool {
		Vertices => 20
		Skinned => 28
		Indices => 4
		Materials => 64
		Joints => 64
		Keys => 16
	}

	## The place of a pool in per-pool lists, and its code in the index.
	pool_number : Pack.Pool -> U32
	pool_number = |pool| match pool {
		Vertices => 0
		Skinned => 1
		Indices => 2
		Materials => 3
		Joints => 4
		Keys => 5
	}

	## FNV-1a over the asset names of a pack in index order, a 0 byte after each name. The bake
	## writes the result into `Entry.ids` and into the `Handle.Pack` constant.
	ids_hash : List(Str) -> U32
	ids_hash = |names| names.fold(0x811C_9DC5, |hash, name| fnv32(fnv32_all(hash, name.to_utf8(), 0), 0))

	## Check the limits and write the bytes of an index.
	write_index : Pack.Index -> Try(List(U8), [BadIndex(Str)])
	write_index = |index| {
		check_index(index)?
		body = put_counted(put(put(put([], Pack.magic), Pack.version), 0), index.packs, put_entry)
		if body.len() > Pack.max_index_bytes {
			return Err(BadIndex("the index has more than 16 MiB"))
		}
		len = body.len().to_u32_wrap()
		Ok(patch(body, 8, len))
	}

	## Read an index. A cut, changed or hostile list gives `BadIndex`, never a crash.
	read_index : List(U8) -> Try(Pack.Index, [BadIndex(Str)])
	read_index = |bytes| {
		start : Cursor
		start = { bytes, at: 0 }
		if bytes.len() > Pack.max_index_bytes {
			return Err(BadIndex("the index has more than 16 MiB"))
		}
		(magic_word, c1) = u32(start)?
		(version_word, c2) = u32(c1)?
		if magic_word != Pack.magic {
			return Err(BadIndex("the file is not a pack index"))
		}
		if version_word != Pack.version {
			return Err(BadIndex("the packs have format ${version_word.to_str()}, but this game reads format ${Pack.version.to_str()}: build the game again"))
		}
		(length, c3) = u32(c2)?
		if length.to_u64() != bytes.len() {
			return Err(BadIndex("the index is cut or has extra bytes"))
		}
		(count, c4) = u32(c3)?
		if count > 65535 {
			return Err(BadIndex("the index has more than 65535 packs"))
		}
		(packs, c5) = items(c4, count, entry_min_bytes, entry)?
		if c5.at != bytes.len() {
			return Err(BadIndex("the index has extra bytes"))
		}
		index = { packs: packs }
		check_index(index)?
		Ok(index)
	}

	## The bytes of one pack record. `Library` compares them to find a changed pack.
	entry_bytes : Pack.Entry -> List(U8)
	entry_bytes = |e| put_entry([], e)
}

fnv32 : U32, U8 -> U32
fnv32 = |hash, byte| hash.bitwise_xor(byte.to_u32()).times_wrap(0x0100_0193)

fnv32_all : U32, List(U8), U64 -> U32
fnv32_all = |hash, bytes, i|
	match bytes.get(i) {
		Ok(byte) => fnv32_all(fnv32(hash, byte), bytes, i + 1)
		Err(_) => hash
	}

# Writing.

put : List(U8), U32 -> List(U8)
put = |bytes, word|
	bytes
		.append(word.to_u8_wrap())
		.append(word.shr_zf_wrap(8).to_u8_wrap())
		.append(word.shr_zf_wrap(16).to_u8_wrap())
		.append(word.shr_zf_wrap(24).to_u8_wrap())

patch : List(U8), U64, U32 -> List(U8)
patch = |bytes, at, word|
	put([], word).fold({ out: bytes, at }, |acc, byte| { out: acc.out.set(acc.at, byte) ?? acc.out, at: acc.at + 1 }).out

put64 : List(U8), U64 -> List(U8)
put64 = |bytes, n| put(put(bytes, n.to_u32_wrap()), n.shr_zf_wrap(32).to_u32_wrap())

putf : List(U8), F32 -> List(U8)
putf = |bytes, x| put(bytes, x.to_bits())

put_flag : List(U8), Bool -> List(U8)
put_flag = |bytes, flag| put(bytes, if (flag) 1 else 0)

put_str : List(U8), Str -> List(U8)
put_str = |bytes, text| {
	utf8 = text.to_utf8()
	var $out = put(bytes, utf8.len().to_u32_wrap()).concat(utf8)
	var $pad = (4 - utf8.len() % 4) % 4
	while $pad > 0 {
		$out = $out.append(0)
		$pad = $pad - 1
	}
	$out
}

put_counted : List(U8), List(a), (List(U8), a -> List(U8)) -> List(U8)
put_counted = |bytes, list, one| list.fold(put(bytes, list.len().to_u32_wrap()), one)

put_entry : List(U8), Pack.Entry -> List(U8)
put_entry = |b, e| {
	b1 = put(put_str(b, e.name), e.ids)
	b2 = put_counted(b1, e.needs, put)
	b3 = put_counted(b2, e.files, put_file)
	b4 = put_counted(b3, e.blocks, put_block)
	b5 = put_counted(b4, e.sheets, put_sheet)
	b6 = put_counted(b5, e.models, put_model)
	b7 = put_counted(b6, e.images, put_image)
	b8 = put_counted(b7, e.sounds, put_sound)
	b9 = put_counted(b8, e.fonts, put_section)
	b10 = put_counted(b9, e.clips, put_clip)
	put_counted(b10, e.data, put_section)
}

put_file : List(U8), Pack.File -> List(U8)
put_file = |b, f| put64(put_str(put(b, variant_code(f.variant)), f.path), f.size)

put_section : List(U8), Pack.Section -> List(U8)
put_section = |b, s| put(put64(put64(put64(put(b, s.file), s.at), s.len), s.size), codec_code(s.codec))

put_block : List(U8), Pack.Block -> List(U8)
put_block = |b, s| put_section(put(put(b, Pack.pool_number(s.pool)), s.count), s.section)

put_sheet : List(U8), Pack.Sheet -> List(U8)
put_sheet = |b, s|
	put_counted(put(put(put(b, s.width), s.height), s.layers), s.variants, put_sheet_variant)

put_sheet_variant : List(U8), Pack.SheetVariant -> List(U8)
put_sheet_variant = |b, v|
	put_counted(put(put(put(b, variant_code(v.variant)), format_code(v.format)), v.levels), v.layers, put_section)

put_model : List(U8), Pack.Model -> List(U8)
put_model = |b, m| {
	b1 = putf(putf(putf(putf(putf(b, m.cx), m.cy), m.cz), m.radius), m.extent)
	b2 = put(put(put(b1, m.kind), m.sheet), m.first_vertex)
	b3 = put_flag(put_flag(b2, m.skinned), m.casts)
	b4 = put_counted(put(put(put(b3, m.first_material), m.first_joint), m.joints), m.lods, put_lod)
	put_counted(b4, m.sockets, put_socket)
}

put_lod : List(U8), Pack.Lod -> List(U8)
put_lod = |b, l| put(putf(put(put(b, l.first_index), l.index_count), l.error), l.hero_count)

put_image : List(U8), Pack.Image -> List(U8)
put_image = |b, i| put(put(put(put(put(put(b, i.sheet), i.layer), i.x), i.y), i.width), i.height)

put_sound : List(U8), Pack.Sound -> List(U8)
put_sound = |b, s| put(put64(put_section(b, s.section), s.ns), if (s.mode == Stream) 1 else 0)

put_clip : List(U8), Pack.Clip -> List(U8)
put_clip = |b, c| {
	b1 = put(put_flag(putf(b, c.seconds), c.loops), c.joints)
	b2 = putf(put(put(putf(b1, c.keys_per_second), c.first_key), c.samples), c.extent)
	put_counted(b2, c.markers, put_marker)
}

put_marker : List(U8), Pack.Marker -> List(U8)
put_marker = |b, m| putf(put_str(b, m.name), m.at)

put_socket : List(U8), Pack.Socket -> List(U8)
put_socket = |b, s| {
	b1 = putf(putf(putf(put(b, s.joint), s.x), s.y), s.z)
	putf(putf(putf(putf(b1, s.qx), s.qy), s.qz), s.qw)
}

variant_code : Pack.Variant -> U32
variant_code = |v| match v {
	Any => 0
	Plain => 1
	Bc => 2
	Astc => 3
}

codec_code : Pack.Codec -> U32
codec_code = |c| match c {
	Raw => 0
	Deflate => 1
	Picture => 2
	Packed => 3
}

format_code : Pack.SheetFormat -> U32
format_code = |f| match f {
	Rgba8 => 0
	Rgba8Srgb => 1
	Bc5 => 2
	Bc7 => 3
	Bc7Srgb => 4
	Astc4x4 => 5
	Astc4x4Srgb => 6
	Colour => 7
	Normal => 8
	Mask => 9
	Pixels => 10
}

# Reading. Each reader gives the value and the cursor behind it.

Cursor : { bytes : List(U8), at : U64 }

# The smallest record of each list. `items` refuses a count that cannot fit in the bytes that
# are left, before it reserves a list of that length.
entry_min_bytes : U64
entry_min_bytes = 48

u32 : Cursor -> Try((U32, Cursor), [BadIndex(Str)])
u32 = |{ bytes, at }| {
	if bytes.len() < at + 4 {
		return Err(BadIndex("the index is cut"))
	}
	byte = |i| (bytes.get(at + i) ?? 0).to_u32()
	word = byte(0).bitwise_or(byte(1).shl_wrap(8)).bitwise_or(byte(2).shl_wrap(16)).bitwise_or(byte(3).shl_wrap(24))
	Ok((word, { bytes, at: at + 4 }))
}

u64 : Cursor -> Try((U64, Cursor), [BadIndex(Str)])
u64 = |c| {
	(low, c1) = u32(c)?
	(high, c2) = u32(c1)?
	Ok((low.to_u64().bitwise_or(high.to_u64().shl_wrap(32)), c2))
}

f32 : Cursor -> Try((F32, Cursor), [BadIndex(Str)])
f32 = |c| {
	(word, c1) = u32(c)?
	Ok((F32.from_bits(word), c1))
}

read_flag : Cursor -> Try((Bool, Cursor), [BadIndex(Str)])
read_flag = |c| {
	(word, c1) = u32(c)?
	if word > 1 {
		return Err(BadIndex("a flag is not 0 or 1"))
	}
	Ok((word == 1, c1))
}

str : Cursor -> Try((Str, Cursor), [BadIndex(Str)])
str = |c| {
	(len, { bytes, at }) = u32(c)?
	if len > 1024 {
		return Err(BadIndex("a string has more than 1024 bytes"))
	}
	padded = (len.to_u64() + 3) // 4 * 4
	if bytes.len() < at + padded {
		return Err(BadIndex("the index is cut"))
	}
	match Str.from_utf8(bytes.sublist({ start: at, len: len.to_u64() })) {
		Ok(text) => Ok((text, { bytes, at: at + padded }))
		Err(_) => Err(BadIndex("a string is not UTF-8"))
	}
}

items : Cursor, U32, U64, (Cursor -> Try((a, Cursor), [BadIndex(Str)])) -> Try((List(a), Cursor), [BadIndex(Str)])
items = |c, count, min_bytes, one| {
	if count.to_u64() * min_bytes > c.bytes.len() - c.at {
		return Err(BadIndex("a list is longer than the index"))
	}
	var $cursor = c
	var $list = List.with_capacity(count.to_u64())
	var $i = 0.U32
	while $i < count {
		(value, next) = one($cursor)?
		$list = $list.append(value)
		$cursor = next
		$i = $i + 1
	}
	Ok(($list, $cursor))
}

counted : Cursor, U64, (Cursor -> Try((a, Cursor), [BadIndex(Str)])) -> Try((List(a), Cursor), [BadIndex(Str)])
counted = |c, min_bytes, one| {
	(count, c1) = u32(c)?
	if count > 65536 {
		return Err(BadIndex("a list has more than 65536 items"))
	}
	items(c1, count, min_bytes, one)
}

entry : Cursor -> Try((Pack.Entry, Cursor), [BadIndex(Str)])
entry = |c| {
	(name, c1) = str(c)?
	(ids, c2) = u32(c1)?
	(needs, c3) = counted(c2, 4, u32)?
	(files, c4) = counted(c3, 16, file)?
	(blocks, c5) = counted(c4, 40, block)?
	(sheets, c6) = counted(c5, 16, sheet)?
	(models, c7) = counted(c6, 60, model)?
	(images, c8) = counted(c7, 24, image)?
	(sounds, c9) = counted(c8, 44, sound)?
	(fonts, c10) = counted(c9, 32, section)?
	(clips, c11) = counted(c10, 32, clip)?
	(data, c12) = counted(c11, 32, section)?
	Ok(({ name, ids, needs, files, blocks, sheets, models, images, sounds, fonts, clips, data }, c12))
}

file : Cursor -> Try((Pack.File, Cursor), [BadIndex(Str)])
file = |c| {
	(variant_word, c1) = u32(c)?
	variant = variant_of(variant_word)?
	(path, c2) = str(c1)?
	(size, c3) = u64(c2)?
	Ok(({ variant, path, size }, c3))
}

section : Cursor -> Try((Pack.Section, Cursor), [BadIndex(Str)])
section = |c| {
	(file_at, c1) = u32(c)?
	(at, c2) = u64(c1)?
	(len, c3) = u64(c2)?
	(size, c4) = u64(c3)?
	(codec_word, c5) = u32(c4)?
	codec = match codec_word {
		0 => Raw
		1 => Deflate
		2 => Picture
		3 => Packed
		_ => return Err(BadIndex("unknown codec ${codec_word.to_str()}"))
	}
	Ok(({ file: file_at, at, len, size, codec }, c5))
}

block : Cursor -> Try((Pack.Block, Cursor), [BadIndex(Str)])
block = |c| {
	(pool_word, c1) = u32(c)?
	pool = match pool_word {
		0 => Vertices
		1 => Skinned
		2 => Indices
		3 => Materials
		4 => Joints
		5 => Keys
		_ => return Err(BadIndex("unknown pool ${pool_word.to_str()}"))
	}
	(count, c2) = u32(c1)?
	(part, c3) = section(c2)?
	Ok(({ pool, count, section: part }, c3))
}

sheet : Cursor -> Try((Pack.Sheet, Cursor), [BadIndex(Str)])
sheet = |c| {
	(width, c1) = u32(c)?
	(height, c2) = u32(c1)?
	(layers, c3) = u32(c2)?
	(variants, c4) = counted(c3, 16, sheet_variant)?
	Ok(({ width, height, layers, variants }, c4))
}

sheet_variant : Cursor -> Try((Pack.SheetVariant, Cursor), [BadIndex(Str)])
sheet_variant = |c| {
	(variant_word, c1) = u32(c)?
	variant = variant_of(variant_word)?
	(format_word, c2) = u32(c1)?
	format = match format_word {
		0 => Rgba8
		1 => Rgba8Srgb
		2 => Bc5
		3 => Bc7
		4 => Bc7Srgb
		5 => Astc4x4
		6 => Astc4x4Srgb
		7 => Colour
		8 => Normal
		9 => Mask
		10 => Pixels
		_ => return Err(BadIndex("unknown format ${format_word.to_str()}"))
	}
	(levels, c3) = u32(c2)?
	(layers, c4) = counted(c3, 32, section)?
	Ok(({ variant, format, levels, layers }, c4))
}

variant_of : U32 -> Try(Pack.Variant, [BadIndex(Str)])
variant_of = |word| match word {
	0 => Ok(Any)
	1 => Ok(Plain)
	2 => Ok(Bc)
	3 => Ok(Astc)
	_ => Err(BadIndex("unknown variant ${word.to_str()}"))
}

model : Cursor -> Try((Pack.Model, Cursor), [BadIndex(Str)])
model = |c| {
	(cx, c1) = f32(c)?
	(cy, c2) = f32(c1)?
	(cz, c3) = f32(c2)?
	(radius, c4) = f32(c3)?
	(extent, c5) = f32(c4)?
	(kind, c6) = u32(c5)?
	(sheet_at, c7) = u32(c6)?
	(first_vertex, c8) = u32(c7)?
	(skinned, c9) = read_flag(c8)?
	(casts, c10) = read_flag(c9)?
	(first_material, c11) = u32(c10)?
	(first_joint, c12) = u32(c11)?
	(joints, c13) = u32(c12)?
	(lods, c14) = counted(c13, 16, lod)?
	(sockets, c15) = counted(c14, 32, socket)?
	Ok(({ cx, cy, cz, radius, extent, kind, sheet: sheet_at, first_vertex, skinned, casts, first_material, first_joint, joints, lods, sockets }, c15))
}

lod : Cursor -> Try((Pack.Lod, Cursor), [BadIndex(Str)])
lod = |c| {
	(first_index, c1) = u32(c)?
	(index_count, c2) = u32(c1)?
	(error, c3) = f32(c2)?
	(hero_count, c4) = u32(c3)?
	Ok(({ first_index, index_count, error, hero_count }, c4))
}

image : Cursor -> Try((Pack.Image, Cursor), [BadIndex(Str)])
image = |c| {
	(sheet_at, c1) = u32(c)?
	(layer, c2) = u32(c1)?
	(x, c3) = u32(c2)?
	(y, c4) = u32(c3)?
	(width, c5) = u32(c4)?
	(height, c6) = u32(c5)?
	Ok(({ sheet: sheet_at, layer, x, y, width, height }, c6))
}

sound : Cursor -> Try((Pack.Sound, Cursor), [BadIndex(Str)])
sound = |c| {
	(part, c1) = section(c)?
	(ns, c2) = u64(c1)?
	(streamed, c3) = read_flag(c2)?
	Ok(({ section: part, ns, mode: if (streamed) Stream else Memory }, c3))
}

clip : Cursor -> Try((Pack.Clip, Cursor), [BadIndex(Str)])
clip = |c| {
	(seconds, c1) = f32(c)?
	(loops, c2) = read_flag(c1)?
	(joints, c3) = u32(c2)?
	(keys_per_second, c4) = f32(c3)?
	(first_key, c5) = u32(c4)?
	(samples, c6) = u32(c5)?
	(extent, c7) = f32(c6)?
	(markers, c8) = counted(c7, 8, marker)?
	Ok(({ seconds, loops, joints, keys_per_second, first_key, samples, extent, markers }, c8))
}

marker : Cursor -> Try((Pack.Marker, Cursor), [BadIndex(Str)])
marker = |c| {
	(name, c1) = str(c)?
	(at, c2) = f32(c1)?
	Ok(({ name, at }, c2))
}

socket : Cursor -> Try((Pack.Socket, Cursor), [BadIndex(Str)])
socket = |c| {
	(joint, c1) = u32(c)?
	(x, c2) = f32(c1)?
	(y, c3) = f32(c2)?
	(z, c4) = f32(c3)?
	(qx, c5) = f32(c4)?
	(qy, c6) = f32(c5)?
	(qz, c7) = f32(c6)?
	(qw, c8) = f32(c7)?
	Ok(({ joint, x, y, z, qx, qy, qz, qw }, c8))
}

# Limits. `write_index` and `read_index` run the same checks, so the bake reports what a game
# would refuse, and `Library` can use an index without further checks.

require : Bool, Str -> Try({}, [BadIndex(Str)])
require = |holds, problem| if (holds) Ok({}) else Err(BadIndex(problem))

check_index : Pack.Index -> Try({}, [BadIndex(Str)])
check_index = |index| {
	require(index.packs.len() <= 65535, "the index has more than 65535 packs")?
	var $number = 1.U32
	for e in index.packs {
		match check_entry(e, $number, index.packs.len()) {
			Ok({}) => {}
			Err(BadIndex(problem)) => return Err(BadIndex("pack ${e.name}: ${problem}"))
		}
		$number = $number + 1
	}
	Ok({})
}

check_entry : Pack.Entry, U32, U64 -> Try({}, [BadIndex(Str)])
check_entry = |e, number, pack_count| {
	require(e.name.to_utf8().len() <= 1024, "a name has more than 1024 bytes")?
	require(e.needs.len() <= 256, "more than 256 needed packs")?
	require(e.files.len() <= 64, "more than 64 files")?
	require(e.blocks.len() <= 6, "more than one block for a pool")?
	require(e.sheets.len() <= 64, "more than 64 sheets")?
	require(e.models.len() <= 65536 and e.images.len() <= 65536 and e.sounds.len() <= 65536, "more than 65536 assets of one kind")?
	require(e.fonts.len() <= 65536 and e.clips.len() <= 65536 and e.data.len() <= 65536, "more than 65536 assets of one kind")?
	for need in e.needs {
		require(need >= 1 and need.to_u64() <= pack_count and need != number, "a needed pack does not exist")?
	}
	for f in e.files {
		require(safe_path(f.path), "a path is not a plain relative path")?
		require(f.size <= 0xFFFF_FFFF, "a file has 4 GiB or more")?
	}
	var $counts = [0.U32, 0, 0, 0, 0, 0]
	var $seen = [False, False, False, False, False, False]
	for s in e.blocks {
		at = Pack.pool_number(s.pool).to_u64()
		require(!($seen.get(at) ?? True), "two blocks for one pool")?
		$seen = $seen.set(at, True) ?? $seen
		$counts = $counts.set(at, s.count) ?? $counts
		check_section(e.files, s.section, Any)?
		require(s.section.codec != Picture and s.section.size == s.count.to_u64() * Pack.stride(s.pool).to_u64(), "the size of a block is not count times stride")?
	}
	counts = $counts
	count_of = |pool| counts.get(Pack.pool_number(pool).to_u64()) ?? 0
	inside = |first, count, total| count <= total and first <= total - count
	for m in e.models {
		require(m.lods.len() >= 1 and m.lods.len() <= 4, "a model needs 1 to 4 levels of detail")?
		require(m.sheet == Pack.no_sheet or m.sheet.to_u64() < e.sheets.len(), "a model names a missing sheet")?
		vertex_count = count_of(if (m.skinned) Skinned else Vertices)
		require(m.first_vertex <= vertex_count and m.first_vertex <= 0x7FFF_FFFF, "a model starts behind its vertices")?
		require(m.first_material <= count_of(Materials), "a model starts behind its materials")?
		require(inside(m.first_joint, m.joints, count_of(Joints)), "a model reads joints outside the pack")?
		require(m.joints <= 256, "a model has more than 256 joints")?
		require(m.sockets.len() <= 64, "a model has more than 64 sockets")?
		for s in m.sockets {
			require(s.joint < m.joints, "a socket names a missing joint")?
		}
		for l in m.lods {
			require(inside(l.first_index, l.index_count, count_of(Indices)), "a level of detail reads indices outside the pack")?
			require(l.hero_count <= l.index_count and l.hero_count % 3 == 0, "a level of detail has more hero skin than triangles")?
		}
	}
	for s in e.sheets {
		check_sheet(e.files, s)?
	}
	for i in e.images {
		match e.sheets.get(i.sheet.to_u64()) {
			Ok(s) => require(i.layer < s.layers and inside(i.x, i.width, s.width) and inside(i.y, i.height, s.height), "an image lies outside its sheet")?
			Err(_) => return Err(BadIndex("an image names a missing sheet"))
		}
	}
	for s in e.sounds {
		check_plain_section(e.files, s.section)?
	}
	for s in e.fonts {
		check_plain_section(e.files, s)?
	}
	for s in e.data {
		check_plain_section(e.files, s)?
	}
	for c in e.clips {
		keys = count_of(Keys).to_u64()
		len = c.samples.to_u64() * c.joints.to_u64()
		require(len <= keys and c.first_key.to_u64() <= keys - len, "a clip reads keys outside the pack")?
		require(c.samples >= 1 and c.joints >= 1, "a clip has no pose")?
		check_markers(c)?
	}
	Ok({})
}

check_markers : Pack.Clip -> Try({}, [BadIndex(Str)])
check_markers = |c| {
	require(c.markers.len() <= 256, "a clip has more than 256 markers")?
	var $last = 0.F32
	for m in c.markers {
		require(m.name.to_utf8().len() <= 1024, "a name has more than 1024 bytes")?
		require(m.at >= $last and m.at <= c.seconds, "the markers of a clip are not in the order of their times, or lie outside of it")?
		$last = m.at
	}
	Ok({})
}

# `variant`: the variant of the reader. A file of `Any` serves every reader.
check_section : List(Pack.File), Pack.Section, Pack.Variant -> Try({}, [BadIndex(Str)])
check_section = |files, s, variant| {
	match files.get(s.file.to_u64()) {
		Ok(f) => {
			require(f.variant == Any or f.variant == variant, "a section lies in a file of another variant")?
			require(s.len <= f.size and s.at <= f.size - s.len, "a section lies outside its file")?
			require(s.size <= 0xFFFF_FFFF, "a section decodes to 4 GiB or more")?
			require(s.codec != Raw or s.len == s.size, "a raw section has two different lengths")
		}
		Err(_) => Err(BadIndex("a section names a missing file"))
	}
}

check_plain_section : List(Pack.File), Pack.Section -> Try({}, [BadIndex(Str)])
check_plain_section = |files, s| {
	require(s.codec != Picture, "only a texture layer can be a picture")?
	check_section(files, s, Any)
}

check_sheet : List(Pack.File), Pack.Sheet -> Try({}, [BadIndex(Str)])
check_sheet = |files, s| {
	require(s.width >= 1 and s.width <= 8192 and s.height >= 1 and s.height <= 8192, "a sheet is larger than 8192")?
	require(s.layers >= 1 and s.layers <= 256, "a sheet needs 1 to 256 layers")?
	require(s.variants.len() >= 1 and s.variants.len() <= 3, "a sheet needs 1 to 3 variants")?
	for v in s.variants {
		wanted : Pack.Variant
		wanted = match v.format {
			Rgba8 | Rgba8Srgb => Plain
			Bc5 | Bc7 | Bc7Srgb => Bc
			Astc4x4 | Astc4x4Srgb => Astc
			Colour | Normal | Mask | Pixels => Any
		}
		require(v.variant == wanted, "a format does not belong to its variant")?
		require(v.levels >= 1 and v.levels <= 14, "a sheet needs 1 to 14 mip levels")?
		if v.variant == Any {
			check_role(files, s, v)?
		} else {
			require(v.layers.len() == s.layers.to_u64(), "a variant needs one section per layer")?
			for layer in v.layers {
				require(layer.codec != Picture or v.variant == Plain, "only a plain layer can be a picture")?
				check_section(files, layer, v.variant)?
			}
		}
	}
	Ok({})
}

# The sections of a sheet with a role are `Packed`, and `size` counts 4 bytes a texel.
check_role : List(Pack.File), Pack.Sheet, Pack.SheetVariant -> Try({}, [BadIndex(Str)])
check_role = |files, s, v| {
	layers = s.layers.to_u64()
	small = Pack.small_level(s.width, s.height)
	has_small = v.layers.len() == 2 * layers
	require(v.layers.len() == layers or has_small, "a sheet with a role needs one or two sections per layer")?
	require(!has_small or (small >= 1 and small < v.levels), "a sheet has small levels and does not need them")?
	var $i = 0.U64
	for layer in v.layers {
		first = if (has_small and $i < layers) small else 0
		require(layer.codec == Packed, "a layer of a sheet with a role is not packed")?
		require(layer.size == texel_bytes(s, first, v.levels), "the size of a packed layer is not the size of its levels")?
		check_section(files, layer, Any)?
		$i = $i + 1
	}
	Ok({})
}

# 4 bytes for each texel of the levels from `first` up to `levels`, without it.
texel_bytes : Pack.Sheet, U32, U32 -> U64
texel_bytes = |s, first, levels| {
	side = |full, level| {
		smaller = full.shr_zf_wrap(level.to_u8_wrap())
		if (smaller == 0) 1.U64 else smaller.to_u64()
	}
	var $bytes = 0.U64
	var $level = first
	while $level < levels {
		$bytes = $bytes + side(s.width, $level) * side(s.height, $level) * 4
		$level = $level + 1
	}
	$bytes
}

# Whether a host accepts `path`. Hosts separate fields of a request with TAB, and a path must
# not leave the assets folder.
safe_path : Str -> Bool
safe_path = |path| {
	bytes = path.to_utf8()
	plain = bytes.fold(True, |ok, b| ok and b >= 32 and b != '\\' and b != ':')
	bytes.len() >= 1 and bytes.len() <= 1024 and plain and path.split_on("/").fold(True, |ok, part| ok and part != "" and part != "." and part != "..")
}

# Tests.

test_pack : Pack.Entry
test_pack = {
	name: "hero",
	ids: 7,
	needs: [],
	files: [{ variant: Any, path: "hero.0a.pack", size: 4096 }, { variant: Bc, path: "hero.0b.bc", size: 4096 }, { variant: Plain, path: "hero.0c.plain", size: 4096 }],
	blocks: [{ pool: Skinned, count: 3, section: { file: 0, at: 0, len: 84, size: 84, codec: Raw } }, { pool: Indices, count: 3, section: { file: 0, at: 84, len: 9, size: 12, codec: Deflate } }, { pool: Joints, count: 1, section: { file: 0, at: 96, len: 64, size: 64, codec: Raw } }, { pool: Keys, count: 2, section: { file: 0, at: 160, len: 32, size: 32, codec: Raw } }],
	sheets: [{ width: 8, height: 8, layers: 1, variants: [{ variant: Bc, format: Bc7Srgb, levels: 2, layers: [{ file: 1, at: 0, len: 80, size: 80, codec: Raw }] }, { variant: Plain, format: Rgba8Srgb, levels: 4, layers: [{ file: 2, at: 0, len: 99, size: 256, codec: Picture }] }] }],
	models: [{ cx: 0.5, cy: -1, cz: 0, radius: 2, extent: 1.5, kind: 1, sheet: 0, first_vertex: 0, skinned: True, casts: False, first_material: 0, first_joint: 0, joints: 1, lods: [{ first_index: 0, index_count: 3, error: 0.25, hero_count: 3 }], sockets: [{ joint: 0, x: 1, y: 2, z: 3, qx: 0.1, qy: 0.2, qz: 0.3, qw: 0.4 }] }],
	images: [{ sheet: 0, layer: 0, x: 0, y: 0, width: 8, height: 8 }],
	sounds: [{ section: { file: 0, at: 200, len: 10, size: 10, codec: Raw }, ns: 5_000_000_000, mode: Stream }],
	fonts: [{ file: 0, at: 0, len: 4, size: 4, codec: Raw }],
	clips: [{ seconds: 1.5, loops: True, joints: 1, keys_per_second: 30, first_key: 1, samples: 1, extent: 0.75, markers: [{ name: "left", at: 0 }, { name: "right", at: 1.5 }] }],
	data: [{ file: 0, at: 4092, len: 4, size: 4, codec: Raw }],
}

test_index : List(U8)
test_index = Pack.write_index({ packs: [test_pack] }) ?? []

# Whether the index with this entry is refused.
refused : Pack.Entry -> Bool
refused = |e| Pack.write_index({ packs: [e] }).is_err()

# What was written is what is read.
expect {
	match Pack.read_index(test_index) {
		Ok(index) => index.packs.map(Pack.entry_bytes) == [Pack.entry_bytes(test_pack)]
		Err(_) => False
	}
}

# Every cut of an index is an error, also when the length word agrees with the cut.
expect {
	var $all = test_index.len() > 0
	var $len = 0.U64
	while $len < test_index.len() {
		cut = test_index.take_first($len)
		$all = $all and Pack.read_index(cut).is_err() and ($len < 12 or Pack.read_index(patch(cut, 8, $len.to_u32_wrap())).is_err())
		$len = $len + 1
	}
	$all
}

# No changed word makes the reader crash, with small and with large values.
expect {
	var $reads = 0.U64
	var $at = 0.U64
	while $at < test_index.len() {
		for word in [0.U32, 1, 3, 0x7FFF_FFFF, 0xFFFF_FFFF] {
			$reads = $reads + (if (Pack.read_index(patch(test_index, $at, word)).is_ok()) 1 else 1)
		}
		$at = $at + 4
	}
	$reads == test_index.len() // 4 * 5
}

expect Pack.read_index(test_index.take_first(test_index.len() - 4)) == Err(BadIndex("the index is cut or has extra bytes"))

expect Pack.read_index(patch(test_index, 4, 3)) == Err(BadIndex("the packs have format 3, but this game reads format 4: build the game again"))

# Paths must stay in the assets folder.
expect ["/a", "a/../b", "a\\b", "http://a", "a\tb", "", "a//b", "."].fold(True, |all, path| all and refused({ ..test_pack, files: test_pack.files.set(0, { variant: Any, path, size: 4096 }) ?? [] }))

# A section past the end of its file, a section in a file of another variant, and a block with
# a wrong size are refused.
expect {
	at = |part| { ..test_pack, data: [part] }
	refused(at({ file: 0, at: 4093, len: 4, size: 4, codec: Raw }))
		and refused(at({ file: 1, at: 0, len: 4, size: 4, codec: Raw }))
		and refused(at({ file: 3, at: 0, len: 4, size: 4, codec: Raw }))
		and refused(at({ file: 0, at: 0, len: 4, size: 5, codec: Raw }))
		and refused(at({ file: 0, at: 0, len: 4, size: 4, codec: Picture }))
		and refused({ ..test_pack, blocks: [{ pool: Keys, count: 3, section: { file: 0, at: 0, len: 32, size: 32, codec: Raw } }] })
}

# A model, an image, a clip and a need must stay inside what the pack has.
expect {
	with_model = |change| { ..test_pack, models: test_pack.models.map(change) }
	refused(with_model(|m| { ..m, lods: [{ first_index: 1, index_count: 3, error: 0, hero_count: 0 }] }))
		and refused(with_model(|m| { ..m, lods: [{ first_index: 0, index_count: 3, error: 0, hero_count: 6 }] }))
		and refused(with_model(|m| { ..m, lods: [] }))
		and refused(with_model(|m| { ..m, sheet: 1 }))
		and refused(with_model(|m| { ..m, first_vertex: 4 }))
		and refused(with_model(|m| { ..m, joints: 2 }))
		and refused(with_model(|m| { ..m, first_material: 1 }))
		and refused({ ..test_pack, images: [{ sheet: 0, layer: 0, x: 1, y: 0, width: 8, height: 8 }] })
		and refused({ ..test_pack, clips: test_pack.clips.map(|c| { ..c, first_key: 2 }) })
		and refused({ ..test_pack, clips: test_pack.clips.map(|c| { ..c, samples: 0 }) })
		and refused(with_model(|m| { ..m, sockets: m.sockets.map(|s| { ..s, joint: 1 }) }))
		and refused({ ..test_pack, needs: [1] })
		and refused({ ..test_pack, needs: [2] })
}

# The markers lie inside of the clip, in the order of their times.
expect {
	at = |times| refused({ ..test_pack, clips: test_pack.clips.map(|c| { ..c, markers: times.map(|t| { name: "m", at: t }) }) })
	at([1, 0.5]) and at([1.75]) and at([-0.5]) and !at([0.5, 0.5]) and !at([])
}

# A skeleton has at most 256 joints.
expect {
	with_joints = |n| {
		blocks = test_pack.blocks.map(|b| if (b.pool == Joints) { ..b, count: n, section: { file: 0, at: 0, len: 64, size: 64 * n.to_u64(), codec: Deflate } } else b)
		refused({ ..test_pack, blocks, models: test_pack.models.map(|m| { ..m, joints: n }) })
	}
	!with_joints(256) and with_joints(257)
}

# The hash of the asset names tells names apart that only differ in where one ends.
expect Pack.ids_hash(["ab", "c"]) != Pack.ids_hash(["a", "bc"]) and Pack.ids_hash([]) == 0x811C_9DC5

# A sheet with a role: 128 x 64 with small levels from level 1, in a file for every device.
role_pack : List(Pack.Section) -> Pack.Entry
role_pack = |layers| { ..test_pack, sheets: [{ width: 128, height: 64, layers: 1, variants: [{ variant: Any, format: Normal, levels: 3, layers }] }] }

role_part : U64 -> Pack.Section
role_part = |size| { file: 0, at: 0, len: 9, size, codec: Packed }

expect {
	full = (128 * 64 + 64 * 32 + 32 * 16) * 4
	small = (64 * 32 + 32 * 16) * 4
	!refused(role_pack([role_part(full)]))
		and !refused(role_pack([role_part(small), role_part(full)]))
		and refused(role_pack([role_part(full), role_part(small)]))
		and refused(role_pack([role_part(full - 4)]))
		and refused(role_pack([]))
		and refused(role_pack([{ ..role_part(full), codec: Deflate }]))
		and refused(role_pack([{ ..role_part(full), file: 1 }]))
}

expect [Pack.small_level(64, 64), Pack.small_level(65, 1), Pack.small_level(1024, 512), Pack.small_level(1, 8192)] == [0, 1, 4, 7]
