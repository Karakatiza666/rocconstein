import Tree

## The parts of a `.glb` file and its accessors. All sizes in the file are checked here, so the
## rest of the package can read without further checks.
Glb :: [].{

	Doc : { json : Tree, bin : List(U8) }

	Kind : [Byte, UByte, Short, UShort, UInt, Float]

	## The numbers of an accessor: `count` items of `width` numbers, the first one at byte `at` and
	## the next ones each `stride` bytes later.
	View : { bytes : List(U8), at : U64, stride : U64, count : U64, width : U64, kind : Glb.Kind, normalized : Bool }

	parse : List(U8) -> Try(Glb.Doc, [Refused(Str)])
	parse = |file| {
		if word(file, 0) != 0x4654_6C67 {
			return Err(Refused("this is not a .glb file"))
		}
		if word(file, 4) != 2 {
			return Err(Refused("the file has version ${word(file, 4).to_str()} of glTF, and only version 2 is supported"))
		}
		size = word(file, 8).to_u64()
		if size > file.len() {
			return Err(Refused("the file is cut: it has ${file.len().to_str()} of ${size.to_str()} bytes"))
		}
		json_part = chunk(file, 12, size, 0x4E4F_534A)?
		json = Tree.parse(json_part.bytes) ? |BadJson(why)| Refused(why)
		version = json.get("asset").get("version").text() ?? "missing"
		if !version.starts_with("2.") {
			return Err(Refused("the version of the asset is ${version}, and only 2 is supported"))
		}
		required = json.get("extensionsRequired").items().map(|t| t.text() ?? "?")
		match required.find_first(|name| !known_extensions.contains(name)) {
			Ok(name) => return Err(Refused("the file needs the extension ${name}, which is not supported${advice(name)}"))
			Err(_) => {}
		}
		bin = if (json_part.end + 8 <= size) chunk(file, json_part.end, size, 0x004E_4942)?.bytes else []
		Ok({ json, bin })
	}

	## Accessor `i`, whose items must have the type `type` (`VEC3`) and stay inside the file.
	accessor : Glb.Doc, U64, Str -> Try(Glb.View, [Refused(Str)])
	accessor = |doc, i, type| {
		about = "accessor ${i.to_str()}"
		a = doc.json.get("accessors").items().get(i) ? |_| Refused("${about} is missing")
		got = a.get("type").text() ?? "?"
		if got != type {
			return Err(Refused("${about} has the type ${got} and not ${type}"))
		}
		if !a.get("sparse").is_null() {
			return Err(Refused("${about} is sparse, which is not supported. Export the file with no sparse accessors"))
		}
		buffer_view = a.get("bufferView").whole() ? |_| Refused("${about} has no data. A file with Draco compression must be exported without it")
		(kind, size) = match a.get("componentType").whole() {
			Ok(5120) => (Byte, 1.U64)
			Ok(5121) => (UByte, 1)
			Ok(5122) => (Short, 2)
			Ok(5123) => (UShort, 2)
			Ok(5125) => (UInt, 4)
			Ok(5126) => (Float, 4)
			_ => return Err(Refused("${about} has an unknown component type"))
		}
		width = match type {
			"SCALAR" => 1.U64
			"VEC2" => 2
			"VEC3" => 3
			"VEC4" => 4
			_ => 16
		}
		count = a.get("count").whole() ? |_| Refused("${about} has no count")
		if count == 0 {
			return Err(Refused("${about} is empty"))
		}
		part = view(doc, buffer_view)?
		stride = match doc.json.get("bufferViews").items().get(buffer_view) {
			Ok(v) => match v.get("byteStride").whole() {
				Ok(n) if n > 0 => n
				_ => size * width
			}
			Err(_) => size * width
		}
		start = whole_or(a.get("byteOffset"), 0)
		if stride > 252 or start + stride * (count - 1) + size * width > part.len {
			return Err(Refused("${about} reaches outside of its part of the file"))
		}
		Ok({ bytes: doc.bin, at: part.start + start, stride, count, width, kind, normalized: a.get("normalized").is_true() })
	}

	## The bytes of buffer view `i`.
	bytes_of : Glb.Doc, U64 -> Try(List(U8), [Refused(Str)])
	bytes_of = |doc, i| {
		part = view(doc, i)?
		Ok(doc.bin.sublist({ start: part.start, len: part.len }))
	}

	## Number `c` of item `i`. Normalized integers become parts of 1.
	at : Glb.View, U64, U64 -> F64
	at = |v, i, c| {
		from = v.at + i * v.stride
		match v.kind {
			Float => F32.from_bits(U32.from_le_bytes(v.bytes, from + 4 * c) ?? 0).to_f64()
			UByte => part_of((v.bytes.get(from + c) ?? 0).to_f64(), 255, v.normalized)
			Byte => part_of(signed((v.bytes.get(from + c) ?? 0).to_f64(), 128), 127, v.normalized).max(if (v.normalized) -1 else -128)
			UShort => part_of((U16.from_le_bytes(v.bytes, from + 2 * c) ?? 0).to_f64(), 65535, v.normalized)
			Short => part_of(signed((U16.from_le_bytes(v.bytes, from + 2 * c) ?? 0).to_f64(), 32768), 32767, v.normalized).max(if (v.normalized) -1 else -32768)
			UInt => (U32.from_le_bytes(v.bytes, from + 4 * c) ?? 0).to_f64()
		}
	}

	## Number `c` of item `i` of unsigned integers.
	index_at : Glb.View, U64, U64 -> U32
	index_at = |v, i, c| {
		from = v.at + i * v.stride
		match v.kind {
			UByte => (v.bytes.get(from + c) ?? 0).to_u32()
			UShort => (U16.from_le_bytes(v.bytes, from + 2 * c) ?? 0).to_u32()
			UInt => U32.from_le_bytes(v.bytes, from + 4 * c) ?? 0
			_ => 0
		}
	}
}

# The extensions that a file can require: those that change how a file is read, and those that
# only add what a pack does not have.
known_extensions : List(Str)
known_extensions = ["KHR_mesh_quantization", "KHR_texture_transform", "KHR_materials_emissive_strength", "KHR_materials_unlit", "KHR_lights_punctual"]

advice : Str -> Str
advice = |name|
	if name == "KHR_draco_mesh_compression" or name == "EXT_meshopt_compression" or name == "KHR_meshopt_compression" {
		". Export the file without compression"
	} else if name == "KHR_texture_basisu" or name == "EXT_texture_webp" {
		". Export the textures as PNG or JPEG"
	} else {
		""
	}

word : List(U8), U64 -> U32
word = |bytes, at| U32.from_le_bytes(bytes, at) ?? 0

whole_or : Tree, U64 -> U64
whole_or = |tree, other| tree.whole() ?? other

part_of : F64, F64, Bool -> F64
part_of = |n, most, normalized| if (normalized) n / most else n

signed : F64, F64 -> F64
signed = |n, half| if (n >= half) n - 2 * half else n

chunk : List(U8), U64, U64, U32 -> Try({ bytes : List(U8), end : U64 }, [Refused(Str)])
chunk = |file, at, size, type| {
	len = word(file, at).to_u64()
	if at + 8 + len > size {
		return Err(Refused("the file is cut: a part of it reaches behind its end"))
	}
	if word(file, at + 4) != type {
		return Err(Refused("the parts of the file are not JSON and then binary data"))
	}
	Ok({ bytes: file.sublist({ start: at + 8, len }), end: at + 8 + len })
}

# Where buffer view `i` lies in the binary part.
view : Glb.Doc, U64 -> Try({ start : U64, len : U64 }, [Refused(Str)])
view = |doc, i| {
	about = "buffer view ${i.to_str()}"
	v = doc.json.get("bufferViews").items().get(i) ? |_| Refused("${about} is missing")
	buffer = whole_or(v.get("buffer"), 0)
	if buffer != 0 or !(doc.json.get("buffers").items().get(0) ?? Null).get("uri").is_null() {
		return Err(Refused("the data of the file lies in another file. Export it as one .glb file"))
	}
	start = whole_or(v.get("byteOffset"), 0)
	len = v.get("byteLength").whole() ? |_| Refused("${about} has no length")
	if (start + len > doc.bin.len()) Err(Refused("${about} reaches behind the end of the file")) else Ok({ start, len })
}

# Tests.
expect {
	one = |kind, bytes, normalized| { bytes, at: 0, stride: 4, count: 1, width: 1, kind, normalized }
	Glb.at(one(Short, [0xFF, 0xFF], Bool.False), 0, 0) == -1
		and Glb.at(one(Short, [0, 0x80], Bool.True), 0, 0) == -1
		and Glb.at(one(Byte, [0x80], Bool.True), 0, 0) == -1
		and Glb.at(one(Byte, [0x80], Bool.False), 0, 0) == -128
		and Glb.at(one(UByte, [51], Bool.True), 0, 0) == 0.2
		and Glb.at(one(UShort, [0xFF, 0xFF], Bool.True), 0, 0) == 1
		and Glb.index_at(one(UInt, [1, 2, 0, 0], Bool.False), 0, 0) == 513
}
