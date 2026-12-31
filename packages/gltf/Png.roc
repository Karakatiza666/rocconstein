import Flate

## PNG and JPEG files: the size of both, and the pixels of a PNG.
Png :: [].{

	## Pixels of 4 bytes, r, g, b and a with straight alpha, the top row first.
	Pixels : { width : U64, height : U64, rgba : List(U8) }

	Size : { width : U64, height : U64, kind : [Png, Jpeg] }

	## The largest side of a picture, the same as that of a sheet.
	max_side : U64
	max_side = 8192

	## The size of a PNG or a JPEG from its header.
	size : List(U8) -> Try(Png.Size, [Refused(Str)])
	size = |bytes| {
		(width, height, kind) = if is_png(bytes) {
			if bytes.sublist({ start: 12, len: 4 }) != "IHDR".to_utf8() {
				return Err(Refused("the PNG file is broken"))
			}
			(long(bytes, 16), long(bytes, 20), Png)
		} else if bytes.starts_with([0xFF, 0xD8]) {
			(w, h) = jpeg_size(bytes, 2)?
			(w, h, Jpeg)
		} else {
			return Err(Refused("the picture is not a PNG or a JPEG"))
		}
		if width == 0 or height == 0 or width > Png.max_side or height > Png.max_side {
			return Err(Refused("the picture has ${width.to_str()} x ${height.to_str()} pixels. The limit is 8192 x 8192"))
		}
		Ok({ width, height, kind })
	}

	## Whether a picture that is stored as it is has no damage that is easy to see: the parts of a
	## PNG and their checksums, or the end of a JPEG.
	check : List(U8) -> Try({}, [Refused(Str)])
	check = |bytes|
		if is_png(bytes) {
			chunks(bytes).map_ok(|_| {})
		} else {
			# Some programs write zeros after the end.
			var $end = bytes.len()
			while $end > 0 and byte(bytes, $end - 1) == 0 {
				$end = $end - 1
			}
			if (bytes.sublist({ start: $end.minus_saturated(2), len: 2 }) == [0xFF, 0xD9]) Ok({}) else Err(Refused("the JPEG file is cut"))
		}

	## The most pixels that `decode` takes, for the memory of a plugin.
	max_pixels : U64
	max_pixels = 33_554_432

	## The pixels of a PNG with any colour type and depth. 16 bits become 8.
	decode : List(U8) -> Try(Png.Pixels, [Refused(Str)])
	decode = |bytes| {
		{ width, height, kind } = Png.size(bytes)?
		if kind != Png {
			return Err(Refused("the picture is not a PNG"))
		}
		if width * height > Png.max_pixels {
			return Err(Refused("the picture has ${width.to_str()} x ${height.to_str()} pixels, and the bake must change it. The limit for that is 8192 x 4096"))
		}
		depth = byte(bytes, 24).to_u64()
		colour = byte(bytes, 25)
		if byte(bytes, 28) != 0 {
			return Err(Refused("the PNG file is interlaced. Save it without interlacing"))
		}
		channels = match colour {
			0 => 1.U64
			2 => 3
			3 => 1
			4 => 2
			6 => 4
			_ => return Err(Refused("the PNG file is broken"))
		}
		fits = match depth {
			8 => Bool.True
			16 => colour != 3
			1 | 2 | 4 => channels == 1
			_ => Bool.False
		}
		if !fits {
			return Err(Refused("the PNG file is broken"))
		}
		parts = chunks(bytes)?
		row = (width * channels * depth + 7) // 8
		# Two bytes for the head of the zlib format around the stream.
		lines = Flate.inflate(parts.pixels.drop_first(2), (row + 1) * height) ? |_| Refused("the pixels of the PNG file are broken")
		raw = unfilter(lines, row, height, (channels * depth + 7) // 8) ? |_| Refused("the pixels of the PNG file are broken")
		if colour == 6 and depth == 8 {
			Ok({ width, height, rgba: raw })
		} else {
			Ok({ width, height, rgba: to_rgba(raw, { width, height, row, depth, colour, palette: parts.palette, clear: parts.clear }) })
		}
	}

	## The colour of a PNG whose pixels are all equal, with r in the low byte. Such a file is small for
	## its size, so other files are not decoded. `None` also for a JPEG.
	one_colour : List(U8) -> Try(U32, [None])
	one_colour = |bytes| {
		{ width, height, kind } = Png.size(bytes).map_err(|_| None)?
		if kind == Jpeg or bytes.len() > 400 + width * height // 125 {
			return Err(None)
		}
		{ rgba, .. } = Png.decode(bytes).map_err(|_| None)?
		var $at = 4.U64
		while $at < rgba.len() {
			if byte(rgba, $at) != byte(rgba, $at - 4) {
				return Err(None)
			}
			$at = $at + 1
		}
		U32.from_le_bytes(rgba, 0).map_err(|_| None)
	}

	## A PNG file with 8 bits for each channel and alpha.
	encode : Png.Pixels -> List(U8)
	encode = |{ width, height, rgba }| {
		lines = filter(rgba, 4 * width, height)
		packed = Flate.deflate(lines)
		pixels = List.with_capacity(packed.len() + 6).append(0x78).append(0x01).concat(packed) |> put_long(adler(lines))
		head = [] |> put_long(width.to_u32_wrap()) |> put_long(height.to_u32_wrap())
		List.with_capacity(pixels.len() + 60)
			.append(0x89)
			.concat(signature.drop_first(1))
			|> put_chunk("IHDR", head.concat([8, 6, 0, 0, 0]))
			|> put_chunk("IDAT", pixels)
			|> put_chunk("IEND", [])
	}
}

signature : List(U8)
signature = [0x89, 'P', 'N', 'G', 13, 10, 26, 10]

is_png : List(U8) -> Bool
is_png = |bytes| bytes.starts_with(signature)

byte : List(U8), U64 -> U8
byte = |bytes, at| bytes.get(at) ?? 0

# A number with its highest byte first.
long : List(U8), U64 -> U64
long = |bytes, at| byte(bytes, at).to_u64() * 16777216 + byte(bytes, at + 1).to_u64() * 65536 + short(bytes, at + 2)

short : List(U8), U64 -> U64
short = |bytes, at| byte(bytes, at).to_u64() * 256 + byte(bytes, at + 1).to_u64()

# The size of a JPEG is in the segment that starts a frame.
jpeg_size : List(U8), U64 -> Try((U64, U64), [Refused(Str)])
jpeg_size = |bytes, start| {
	var $at = start
	while $at + 9 <= bytes.len() and byte(bytes, $at) == 0xFF {
		marker = byte(bytes, $at + 1)
		is_frame = marker >= 0xC0 and marker <= 0xCF and marker != 0xC4 and marker != 0xC8 and marker != 0xCC
		if is_frame {
			return Ok((short(bytes, $at + 7), short(bytes, $at + 5)))
		}
		# A byte 0xFF more in front of a marker is allowed.
		$at = if (marker == 0xFF) $at + 1 else $at + 2 + short(bytes, $at + 2)
	}
	Err(Refused("the JPEG file is broken"))
}

Parts : { pixels : List(U8), palette : List(U8), clear : List(U8) }

chunks : List(U8) -> Try(Parts, [Refused(Str)])
chunks = |bytes| {
	var $pixels = List.with_capacity(bytes.len())
	var $palette = []
	var $clear = []
	var $at = 8.U64
	var $is_whole = Bool.False
	while !$is_whole and $at + 12 <= bytes.len() {
		len = long(bytes, $at)
		if $at + 12 + len > bytes.len() {
			return Err(Refused("the PNG file is cut"))
		}
		# A name with a small first letter can be ignored, and so can its damage.
		is_needed = byte(bytes, $at + 4) < 'a'
		if is_needed and crc(0xFFFF_FFFF, bytes.sublist({ start: $at + 4, len: len + 4 })).bitwise_xor(0xFFFF_FFFF).to_u64() != long(bytes, $at + 8 + len) {
			return Err(Refused("the PNG file is damaged: a checksum is wrong"))
		}
		body = bytes.sublist({ start: $at + 8, len })
		match Str.from_utf8(bytes.sublist({ start: $at + 4, len: 4 })) ?? "" {
			"IDAT" => {
				$pixels = $pixels.append_sublist(body, { start: 0, len })
			}
			"PLTE" => {
				$palette = body
			}
			"tRNS" => {
				$clear = body
			}
			"IEND" => {
				$is_whole = Bool.True
			}
			_ => {}
		}
		$at = $at + 12 + len
	}
	if (!$is_whole) Err(Refused("the PNG file is cut")) else if ($pixels.is_empty()) Err(Refused("the PNG file has no pixels")) else Ok({ pixels: $pixels, palette: $palette, clear: $clear })
}

# The bytes of the rows without the byte for the filter in front of each row. `back` is the
# distance to the same channel of the pixel before.
unfilter : List(U8), U64, U64, U64 -> Try(List(U8), [Broken])
unfilter = |lines, row, height, back| {
	var $out = List.with_capacity(row * height)
	var $y = 0.U64
	while $y < height {
		from = $y * (row + 1)
		kind = byte(lines, from)
		start = $y * row
		if kind == 0 {
			$out = $out.append_sublist(lines, { start: from + 1, len: row })
		} else if kind > 4 {
			return Err(Broken)
		} else {
			var $x = 0.U64
			while $x < row {
				here = start + $x
				left = if ($x >= back) byte($out, here - back) else 0
				up = if ($y > 0) byte($out, here - row) else 0
				guess = match kind {
					1 => left
					2 => up
					3 => ((left.to_u32() + up.to_u32()) // 2).to_u8_wrap()
					_ => paeth(left, up, if ($x >= back and $y > 0) byte($out, here - row - back) else 0)
				}
				$out = $out.append(byte(lines, from + 1 + $x).plus_wrap(guess))
				$x = $x + 1
			}
		}
		$y = $y + 1
	}
	Ok($out)
}

paeth : U8, U8, U8 -> U8
paeth = |left, up, corner| {
	(a, b, c) = (left.to_i32(), up.to_i32(), corner.to_i32())
	(pa, pb, pc) = ((b - c).abs(), (a - c).abs(), (a + b - 2 * c).abs())
	if (pa <= pb and pa <= pc) left else if (pb <= pc) up else corner
}

Form : { width : U64, height : U64, row : U64, depth : U64, colour : U8, palette : List(U8), clear : List(U8) }

to_rgba : List(U8), Form -> List(U8)
to_rgba = |raw, form| {
	var $out = List.with_capacity(4 * form.width * form.height)
	var $y = 0.U64
	while $y < form.height {
		start = $y * form.row
		var $x = 0.U64
		while $x < form.width {
			(r, g, b, a) = pixel(raw, form, start, $x)
			$out = $out.append(r).append(g).append(b).append(a)
			$x = $x + 1
		}
		$y = $y + 1
	}
	$out
}

pixel : List(U8), Form, U64, U64 -> (U8, U8, U8, U8)
pixel = |raw, { depth, colour, palette, clear, width: _, height: _, row: _ }, start, x| {
	wide = depth // 8
	match colour {
		0 => {
			v = sample(raw, start, x, depth)
			most = if (depth == 16) 65535 else (1.U64).shl_wrap(depth.to_u8_wrap()) - 1
			grey = if (depth == 16) (v // 256).to_u8_wrap() else (v * 255 // most).to_u8_wrap()
			(grey, grey, grey, if (clear.len() >= 2 and short(clear, 0) == v) 0 else 255)
		}
		2 => {
			at = start + 3 * wide * x
			is_clear = clear.len() >= 6 and (
				if wide == 1 {
					short(clear, 0) == byte(raw, at).to_u64() and short(clear, 2) == byte(raw, at + 1).to_u64() and short(clear, 4) == byte(raw, at + 2).to_u64()
				} else {
					clear.take_first(6) == raw.sublist({ start: at, len: 6 })
				}
			)
			(byte(raw, at), byte(raw, at + wide), byte(raw, at + 2 * wide), if (is_clear) 0 else 255)
		}
		3 => {
			i = sample(raw, start, x, depth)
			(byte(palette, 3 * i), byte(palette, 3 * i + 1), byte(palette, 3 * i + 2), clear.get(i) ?? 255)
		}
		4 => {
			at = start + 2 * wide * x
			grey = byte(raw, at)
			(grey, grey, grey, byte(raw, at + wide))
		}
		_ => {
			at = start + 4 * wide * x
			(byte(raw, at), byte(raw, at + wide), byte(raw, at + 2 * wide), byte(raw, at + 3 * wide))
		}
	}
}

# Number `x` of a row with one number for each pixel.
sample : List(U8), U64, U64, U64 -> U64
sample = |raw, start, x, depth|
	if depth == 16 {
		short(raw, start + 2 * x)
	} else {
		bit = x * depth
		shift = 8 - depth - bit % 8
		byte(raw, start + bit // 8).to_u64().shr_zf_wrap(shift.to_u8_wrap()).bitwise_and((1.U64).shl_wrap(depth.to_u8_wrap()) - 1)
	}

# Each row with the filter whose results are nearest to 0, which compress best.
filter : List(U8), U64, U64 -> List(U8)
filter = |rgba, row, height| {
	var $out = List.with_capacity((row + 1) * height)
	var $y = 0.U64
	while $y < height {
		start = $y * row
		var $best = 0.U8
		var $least = U64.highest
		for kind in [0.U8, 1, 2, 4] {
			cost = cost_of(rgba, start, row, kind)
			if cost < $least {
				$least = cost
				$best = kind
			}
		}
		$out = $out.append($best)
		var $x = 0.U64
		while $x < row {
			$out = $out.append(filtered(rgba, start, row, $x, $best))
			$x = $x + 1
		}
		$y = $y + 1
	}
	$out
}

cost_of : List(U8), U64, U64, U8 -> U64
cost_of = |rgba, start, row, kind| {
	var $sum = 0.U64
	var $x = 0.U64
	while $x < row {
		d = filtered(rgba, start, row, $x, kind)
		$sum = $sum + (if (d < 128) d.to_u64() else 256 - d.to_u64())
		$x = $x + 1
	}
	$sum
}

filtered : List(U8), U64, U64, U64, U8 -> U8
filtered = |rgba, start, row, x, kind| {
	at = start + x
	own = byte(rgba, at)
	left = if (x >= 4) byte(rgba, at - 4) else 0
	match kind {
		0 => own
		1 => own.minus_wrap(left)
		2 => own.minus_wrap(if (start > 0) byte(rgba, at - row) else 0)
		_ => own.minus_wrap(paeth(left, if (start > 0) byte(rgba, at - row) else 0, if (start > 0 and x >= 4) byte(rgba, at - row - 4) else 0))
	}
}

put_long : List(U8), U32 -> List(U8)
put_long = |out, n| out.append(n.shr_zf_wrap(24).to_u8_wrap()).append(n.shr_zf_wrap(16).to_u8_wrap()).append(n.shr_zf_wrap(8).to_u8_wrap()).append(n.to_u8_wrap())

put_chunk : List(U8), Str, List(U8) -> List(U8)
put_chunk = |out, name, body| {
	named = name.to_utf8()
	check = crc(crc(0xFFFF_FFFF, named), body).bitwise_xor(0xFFFF_FFFF)
	(out |> put_long(body.len().to_u32_wrap())).concat(named).concat(body) |> put_long(check)
}

adler : List(U8) -> U32
adler = |bytes| {
	var $a = 1.U32
	var $b = 0.U32
	for one in bytes {
		$a = ($a + one.to_u32()) % 65521
		$b = ($b + $a) % 65521
	}
	$b * 65536 + $a
}

crc : U32, List(U8) -> U32
crc = |start, bytes| {
	var $crc = start
	for one in bytes {
		slot = $crc.bitwise_xor(one.to_u32()).bitwise_and(255)
		$crc = $crc.shr_zf_wrap(8).bitwise_xor(crc_table.get(slot.to_u64()) ?? 0)
	}
	$crc
}

crc_table : List(U32)
crc_table = List.repeat(0.U32, 256).map_with_index(|_, i| crc_bits(i.to_u32_wrap(), 8))

crc_bits : U32, U64 -> U32
crc_bits = |c, left|
	if left == 0 {
		c
	} else {
		half = c.shr_zf_wrap(1)
		crc_bits(if (c.bitwise_and(1) == 1) half.bitwise_xor(0xEDB8_8320) else half, left - 1)
	}

# Tests.

test_pixels : Png.Pixels
test_pixels = {
	width: 9,
	height: 7,
	rgba: List.repeat(0.U8, 9 * 7 * 4).map_with_index(|_, i| (i * i // 5 + i // 36 * 11).to_u8_wrap()),
}

expect Png.decode(Png.encode(test_pixels)) == Ok(test_pixels)

expect crc(0xFFFF_FFFF, "123456789".to_utf8()).bitwise_xor(0xFFFF_FFFF) == 0xCBF4_3926 and adler("Wikipedia".to_utf8()) == 0x11E6_0398

# A PNG of 3 x 2 pixels from the raw rows, each with its filter byte in front.
raw_png : U8, U8, List(U8), List((Str, List(U8))) -> List(U8)
raw_png = |depth, colour, lines, more| {
	head = [] |> put_long(3) |> put_long(2)
	start = signature |> put_chunk("IHDR", head.concat([depth, colour, 0, 0, 0]))
	mid = more.fold(start, |out, (name, body)| put_chunk(out, name, body))
	mid |> put_chunk("IDAT", [0x78, 1].concat(Flate.deflate(lines)).concat([0, 0, 0, 0])) |> put_chunk("IEND", [])
}

rgba_of : List(U8) -> List(U8)
rgba_of = |file| (Png.decode(file) ?? { width: 0, height: 0, rgba: [] }).rgba

# Each colour type: grey with 2 and 16 bits, colours with a clear one, a palette, grey with alpha.
expect rgba_of(raw_png(2, 0, [0, 0b00011000, 0, 0b11000000], [("tRNS", [0, 1])])) == [0, 0, 0, 255, 85, 85, 85, 0, 170, 170, 170, 255, 255, 255, 255, 255, 0, 0, 0, 255, 0, 0, 0, 255]

expect rgba_of(raw_png(16, 0, [0, 1, 2, 3, 4, 5, 6, 0, 7, 8, 9, 10, 11, 12], [])) == [1, 1, 1, 255, 3, 3, 3, 255, 5, 5, 5, 255, 7, 7, 7, 255, 9, 9, 9, 255, 11, 11, 11, 255]

expect rgba_of(raw_png(8, 2, [1, 1, 2, 3, 0, 0, 0, 1, 1, 1, 0, 9, 9, 9, 1, 2, 3, 0, 0, 0], [("tRNS", [0, 1, 0, 2, 0, 3])])) == [1, 2, 3, 0, 1, 2, 3, 0, 2, 3, 4, 255, 9, 9, 9, 255, 1, 2, 3, 0, 0, 0, 0, 255]

expect rgba_of(raw_png(1, 3, [0, 0b01000000, 2, 0b11000000], [("PLTE", [1, 2, 3, 4, 5, 6]), ("tRNS", [128])])) == [1, 2, 3, 128, 4, 5, 6, 255, 1, 2, 3, 128, 1, 2, 3, 128, 1, 2, 3, 128, 1, 2, 3, 128]

expect rgba_of(raw_png(8, 4, [0, 1, 2, 3, 4, 5, 6, 3, 1, 2, 3, 4, 5, 6], [])).drop_first(12) == [1, 1, 1, 3, 5, 5, 5, 7, 10, 10, 10, 12]

# Broken files: a cut, another filter, a wrong depth, no pixels, interlaced.
expect {
	file = Png.encode(test_pixels)
	cuts = [0, 7, 20, 40, 60, file.len() - 30].all(|n| Png.decode(file.take_first(n)).is_err())
	interlaced = file.set(28, 1) ?? []
	cuts and Png.decode(interlaced).is_err() and Png.decode(raw_png(8, 0, [5, 0, 0, 0, 0, 0, 0, 0], [])).is_err() and Png.decode(raw_png(4, 2, [0], [])).is_err() and Png.decode(raw_png(8, 0, [0, 1], [])).is_err()
}

# A JPEG with a comment and a progressive frame of 600 x 300.
expect Png.size([0xFF, 0xD8, 0xFF, 0xFE, 0, 4, 1, 2, 0xFF, 0xFF, 0xC2, 0, 11, 8, 1, 0x2C, 2, 0x58, 1, 1, 0x11, 0]) == Ok({ width: 600, height: 300, kind: Jpeg })

expect [[], [0xFF, 0xD8], [0xFF, 0xD8, 0xFF, 0xDA, 0, 0, 0, 0, 0, 0, 0, 0], List.repeat(0, 50)].all(|b| Png.size(b).is_err())

expect {
	whole = Png.encode({ width: 2, height: 2, rgba: List.repeat(9, 16) })
	Png.check(whole).is_ok() and is_refused_cut(whole) and Png.check([0xFF, 0xD8, 1, 0xFF, 0xD9, 0]).is_ok() and Png.check([0xFF, 0xD8, 1]).is_err()
}

# No cut PNG passes.
is_refused_cut : List(U8) -> Bool
is_refused_cut = |whole| whole.map_with_index(|_, n| Png.check(whole.take_first(n)).is_err()).all(|is_refused| is_refused)

# A picture of one colour, one with another last pixel, and a file that is too large to be one.
expect {
	flat = |last| Png.encode({ width: 9, height: 5, rgba: List.repeat([1, 2, 3, 4], 44).join().concat([1, 2, 3, last]) })
	Png.one_colour(flat(4)) == Ok(0x0403_0201) and Png.one_colour(flat(5)) == Err(None)
		and Png.one_colour(flat(4).concat(List.repeat(0, 400))) == Err(None) and Png.one_colour([0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0, 1, 0, 1, 3]) == Err(None)
}
