## The lengths of sound files.
Sounds :: [].{

	## Whether a file looks like a sound that the encoder reads. The encoder finds the other mistakes.
	check : List(U8) -> Try({}, [Refused(Str)])
	check = |bytes| {
		is_known = ["RIFF", "OggS", "fLaC"].any(|head| bytes.starts_with(head.to_utf8()))
		if (is_known) Ok({}) else mp3(bytes).map_ok(|_| {})
	}

	## The length of a WAV, an MP3 or an Ogg Vorbis file in nanoseconds. Each host plays these files, and no
	## other ones without the encoder.
	length_ns : List(U8) -> Try(U64, [Refused(Str)])
	length_ns = |bytes| {
		(frames, rate) = if bytes.starts_with("RIFF".to_utf8()) and bytes.sublist({ start: 8, len: 4 }) == "WAVE".to_utf8() {
			wav(bytes)?
		} else if bytes.starts_with("OggS".to_utf8()) {
			ogg(bytes)?
		} else if bytes.starts_with("fLaC".to_utf8()) {
			return Err(Refused("a FLAC file needs the encoder of sounds"))
		} else {
			mp3(bytes)?
		}
		if frames == 0 or rate == 0 or frames > 4_294_967_296 {
			return Err(Refused("the sound is empty or broken"))
		}
		Ok(frames * 1_000_000_000 // rate)
	}
}

long : List(U8), U64 -> U64
long = |bytes, at| (U32.from_le_bytes(bytes, at) ?? 0).to_u64()

short : List(U8), U64 -> U64
short = |bytes, at| (U16.from_le_bytes(bytes, at) ?? 0).to_u64()

# The frames and the frames of each second.
wav : List(U8) -> Try((U64, U64), [Refused(Str)])
wav = |bytes| {
	var $at = 12.U64
	var $rate = 0.U64
	var $frame = 0.U64
	while $at + 8 <= bytes.len() {
		len = long(bytes, $at + 4)
		name = bytes.sublist({ start: $at, len: 4 })
		if name == "fmt ".to_utf8() {
			$rate = long(bytes, $at + 12)
			$frame = short(bytes, $at + 20)
		} else if name == "data".to_utf8() {
			# A file that was written as a stream can have a length that is too large.
			have = len.min(bytes.len() - $at - 8)
			return if ($frame == 0) Err(Refused("the WAV file is broken")) else Ok((have // $frame, $rate))
		}
		$at = $at + 8 + len + len % 2
	}
	Err(Refused("the WAV file has no sound"))
}

# The place of the last sample is in the head of the last page.
ogg : List(U8) -> Try((U64, U64), [Refused(Str)])
ogg = |bytes| {
	head = 27 + (bytes.get(26) ?? 0).to_u64()
	if bytes.sublist({ start: head, len: 7 }) != [1, 'v', 'o', 'r', 'b', 'i', 's'] {
		return Err(Refused("the Ogg file has no Vorbis sound. Save it as Ogg Vorbis, MP3 or WAV"))
	}
	var $at = bytes.len()
	while $at > 0 {
		$at = $at - 1
		if bytes.get($at) == Ok('O') and bytes.sublist({ start: $at, len: 4 }) == "OggS".to_utf8() and long(bytes, $at + 10) == 0 {
			return Ok((long(bytes, $at + 6), long(bytes, head + 12)))
		}
	}
	Err(Refused("the Ogg file is broken"))
}

mp3 : List(U8) -> Try((U64, U64), [Refused(Str)])
mp3 = |bytes| {
	digit = |i| (bytes.get(i) ?? 0).to_u64().bitwise_and(127)
	tag = if (bytes.starts_with("ID3".to_utf8())) 10 + digit(6) * 2097152 + digit(7) * 16384 + digit(8) * 128 + digit(9) else 0
	var $at = tag
	var $frames = 0.U64
	var $rate = 0.U64
	while $at + 4 <= bytes.len() {
		match mp3_frame(bytes, $at) {
			Ok({ size, samples, rate }) => {
				$frames = $frames + samples
				$rate = if ($rate == 0) rate else $rate
				$at = $at + size
			}
			# Other bytes can stand behind the last frame, and a few in front of the first one.
			Err(_) => {
				if $rate == 0 and $at > tag + 65536 {
					return Err(Refused("the file is not a WAV, a FLAC, an MP3 or an Ogg file"))
				}
				$at = $at + 1
			}
		}
	}
	if ($rate == 0) Err(Refused("the file is not a WAV, a FLAC, an MP3 or an Ogg file")) else Ok(($frames, $rate))
}

mp3_frame : List(U8), U64 -> Try({ size : U64, samples : U64, rate : U64 }, [None])
mp3_frame = |bytes, at| {
	byte = |i| (bytes.get(at + i) ?? 0).to_u64()
	# 3 is MPEG 1, 2 is MPEG 2 and 0 is MPEG 2.5. Layer 3 has the code 1.
	version = byte(1) // 8 % 4
	if byte(0) != 255 or byte(1) // 32 != 7 or version == 1 or byte(1) // 2 % 4 != 1 {
		return Err(None)
	}
	table = if (version == 3) [0.U64, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320] else [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
	bits = table.get(byte(2) // 16) ?? 0
	top = [44100.U64, 48000, 32000].get(byte(2) // 4 % 4) ?? 0
	rate = top // (if (version == 3) 1 else if (version == 2) 2 else 4)
	if bits == 0 or rate == 0 {
		return Err(None)
	}
	samples = if (version == 3) 1152 else 576
	Ok({ size: samples * 125 * bits // rate + byte(2) // 2 % 2, samples, rate })
}

# Tests.

put : List(U8), U64, U64 -> List(U8)
put = |out, n, bytes| if (bytes == 0) out else put(out.append((n % 256).to_u8_wrap()), n // 256, bytes - 1)

test_wav : U64, U64 -> List(U8)
test_wav = |data, said| "RIFF....WAVE".to_utf8().concat("LIST".to_utf8() |> put(3, 4)).concat([1, 2, 3, 0]).concat("fmt ".to_utf8() |> put(16, 4) |> put(1, 2) |> put(2, 2) |> put(8000, 4) |> put(32000, 4) |> put(4, 2) |> put(16, 2)).concat("data".to_utf8() |> put(said, 4)).concat(List.repeat(0, data))

expect Sounds.length_ns(test_wav(16000, 16000)) == Ok(500_000_000) and Sounds.length_ns(test_wav(16000, 0xFFFF_FFFF)) == Ok(500_000_000)

expect {
	page = |granule, body| ("OggS".to_utf8().concat([0, 0]) |> put(granule, 8)).concat(List.repeat(0, 12)).concat([1, 30]).concat(body)
	head = ([1, 'v', 'o', 'r', 'b', 'i', 's', 0, 0, 0, 0, 2] |> put(48000, 4)).concat(List.repeat(0, 14))
	Sounds.length_ns(page(0, head).concat(page(96000, List.repeat(1, 30)))) == Ok(2_000_000_000)
		and Sounds.length_ns(page(0, "OpusHead".to_utf8().concat(head))).is_err()
}

# Two frames of 128 kbit/s at 44.1 kHz behind a tag, then 5 other bytes.
expect {
	frame = [0xFF, 0xFB, 0x90, 0].concat(List.repeat(0, 413))
	Sounds.length_ns(['I', 'D', '3', 3, 0, 0, 0, 0, 0, 5, 9, 9, 9, 9, 9].concat(frame).concat(frame).concat([1, 2, 3, 4, 5])) == Ok(2304 * 1_000_000_000 // 44100)
}

expect [[], [1, 2, 3], List.repeat(0, 100000), List.repeat(255, 1000), "RIFF....WAVE".to_utf8(), "OggS".to_utf8(), test_wav(0, 0)].all(|b| Sounds.length_ns(b).is_err())

expect ["RIFF", "OggS", "fLaC"].all(|head| Sounds.check(head.to_utf8()).is_ok()) and Sounds.check([0]).is_err() and Sounds.length_ns("fLaC".to_utf8()).is_err()
