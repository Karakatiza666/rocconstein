import assets.Pack
import Flate

## A file of a pack while the bake fills it. Equal pictures are stored once.
Files :: { file : U32, bytes : List(U8), seen : List({ id : Str, section : Pack.Section }) }.{

	## `file` is the place of the file in the pack.
	new : U32 -> Files
	new = |file| { file, bytes: [], seen: [] }

	bytes : Files -> List(U8)
	bytes = |f| f.bytes

	## Store bytes as they are.
	raw : Files, List(U8) -> (Files, Pack.Section)
	raw = |f, part| store(f, part, part.len(), Raw)

	## Store bytes compressed, if that saves a twentieth of them.
	small : Files, List(U8) -> (Files, Pack.Section)
	small = |f, part| {
		packed = Flate.deflate(part)
		if (packed.len() + part.len() // 20 < part.len()) store(f, packed, part.len(), Deflate) else store(f, part, part.len(), Raw)
	}

	## Store a slice of the encoders (`Encode`), which gives `size` bytes.
	encoded : Files, List(U8), U64 -> (Files, Pack.Section)
	encoded = |f, part, size| store(f, part, size, Packed)

	## Store a PNG or a JPEG with `size` bytes of pixels.
	picture : Files, List(U8), U64 -> (Files, Pack.Section)
	picture = |f, part, size| {
		id = Files.id_of(part)
		match f.seen.find_first(|s| s.id == id) {
			Ok(s) => (f, s.section)
			Err(_) => {
				(next, section) = store(f, part, size, Picture)
				({ ..next, seen: next.seen.append({ id, section }) }, section)
			}
		}
	}

	## A name for a content: the first 128 bits of its SHA-256.
	id_of : List(U8) -> Str
	id_of = |part| Str.from_utf8(Crypto.SHA256.hash(part).to_hex().to_utf8().take_first(32)) ?? ""
}

# Sections start at a multiple of 4.
store : Files, List(U8), U64, Pack.Codec -> (Files, Pack.Section)
store = |{ file, bytes, seen }, part, size, codec| {
	at = bytes.len()
	padded = bytes.concat(part).concat(List.repeat(0, (4 - part.len() % 4) % 4))
	({ file, bytes: padded, seen }, { file, at, len: part.len(), size, codec })
}

expect {
	(f1, a) = Files.new(2).raw([1, 2, 3])
	(f2, b) = f1.picture([9, 9], 16)
	(f3, c) = f2.picture([9, 9], 16)
	(f4, d) = f3.small(List.repeat(5, 1000))
	(f5, e) = f4.small([1, 2, 3, 4])
	a == { file: 2, at: 0, len: 3, size: 3, codec: Raw }
		and b == { file: 2, at: 4, len: 2, size: 16, codec: Picture }
		and c == b
		and d.codec == Deflate and d.at == 8 and Flate.inflate(f5.bytes().sublist({ start: d.at, len: d.len }), 1000) == Ok(List.repeat(5, 1000))
		and e.codec == Raw and f5.bytes().sublist({ start: e.at, len: 4 }) == [1, 2, 3, 4]
}

expect Files.id_of([]) == "e3b0c44298fc1c149afbf4c8996fb924"
