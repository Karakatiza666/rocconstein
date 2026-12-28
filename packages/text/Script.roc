## Cuts a text into the units that a font draws one by one, and finds the texts that the text
## engine of the host must shape as a whole.
Script :: [].{

	## A character, or an emoji of several code points.
	Unit : { text : Str, kind : [Plain, Emoji] }

	units : Str -> List(Script.Unit)
	units = |text| {
		points = Script.code_points(text)
		var $out = List.with_capacity(points.len())
		var $at = 0.U64
		while $at < points.len() {
			n = emoji_len(points, $at)
			$out = $out.append({ text: Script.str_of(points.sublist({ start: $at, len: n.max(1) })), kind: if (n > 0) Emoji else Plain })
			$at = $at + n.max(1)
		}
		$out
	}

	## Whether a character needs its neighbours: combining marks, and the scripts that join or
	## reorder letters.
	is_shaped : Str -> Bool
	is_shaped = |text| {
		points = Script.code_points(text)
		var $at = 0.U64
		var $found = False
		while $at < points.len() and !$found {
			n = emoji_len(points, $at)
			$found = n == 0 and within(shaped, points.get($at) ?? 0)
			$at = $at + n.max(1)
		}
		$found
	}

	## Whether the first letter of the text belongs to a script from right to left.
	is_right_to_left : Str -> Bool
	is_right_to_left = |text|
		match Script.code_points(text).find_first(|p| within(right_to_left, p) or is_left_letter(p)) {
			Ok(p) => within(right_to_left, p)
			Err(_) => False
		}

	## The code points of a text.
	code_points : Str -> List(U32)
	code_points = |text| {
		bytes = text.to_utf8()
		tail = |i| (bytes.get(i) ?? 0).to_u32().bitwise_and(63)
		var $out = List.with_capacity(bytes.len())
		var $i = 0.U64
		while $i < bytes.len() {
			b = (bytes.get($i) ?? 0).to_u32()
			if b < 0x80 {
				$out = $out.append(b)
				$i = $i + 1
			} else if b < 0xE0 {
				$out = $out.append((b - 0xC0) * 64 + tail($i + 1))
				$i = $i + 2
			} else if b < 0xF0 {
				$out = $out.append((b - 0xE0) * 4096 + tail($i + 1) * 64 + tail($i + 2))
				$i = $i + 3
			} else {
				$out = $out.append((b - 0xF0) * 262144 + tail($i + 1) * 4096 + tail($i + 2) * 64 + tail($i + 3))
				$i = $i + 4
			}
		}
		$out
	}

	str_of : List(U32) -> Str
	str_of = |points| Str.from_utf32_le_lossy(points.fold([], |b, p| p.to_u64().append_le_bytes_to(b, 4) ?? []))
}

within : List((U32, U32)), U32 -> Bool
within = |ranges, p| ranges.any(|(first, last)| p >= first and p <= last)

is_left_letter : U32 -> Bool
is_left_letter = |p| (p >= 65 and p <= 90) or (p >= 97 and p <= 122) or (p >= 0xC0 and p < 0x2000) or (p >= 0x2C00 and p < 0x1F000)

# Checked before `is_left_letter`.
right_to_left : List((U32, U32))
right_to_left = [(0x590, 0x8FF), (0xFB1D, 0xFDFF), (0xFE70, 0xFEFE), (0x10800, 0x10FFF), (0x1E800, 0x1EFFF)]

# Combining marks, controls of direction and joining, and scripts whose letters join, stack or
# change their order.
shaped : List((U32, U32))
shaped = [
	(0x300, 0x36F),
	(0x483, 0x489),
	(0x590, 0x109F),
	(0x1100, 0x11FF),
	(0x1400, 0x1CFF),
	(0x1DC0, 0x1DFF),
	(0x200B, 0x200F),
	(0x202A, 0x202E),
	(0x2060, 0x206F),
	(0x20D0, 0x20FF),
	(0x302A, 0x302F),
	(0x3099, 0x309A),
	(0xA800, 0xABFF),
	(0xD7B0, 0xD7FF),
	(0xFB1D, 0xFE2F),
	(0xFE70, 0xFEFF),
	(0x10000, 0x1EFFF),
	(0xE0000, 0xE0FFF),
]

# Characters that are drawn in colour without a variation selector.
emoji : List((U32, U32))
emoji = [
	(0x231A, 0x231B),
	(0x23E9, 0x23EC),
	(0x23F0, 0x23F0),
	(0x23F3, 0x23F3),
	(0x25FD, 0x25FE),
	(0x2614, 0x2615),
	(0x2648, 0x2653),
	(0x267F, 0x267F),
	(0x2693, 0x2693),
	(0x26A1, 0x26A1),
	(0x26AA, 0x26AB),
	(0x26BD, 0x26BE),
	(0x26C4, 0x26C5),
	(0x26CE, 0x26CE),
	(0x26D4, 0x26D4),
	(0x26EA, 0x26EA),
	(0x26F2, 0x26F3),
	(0x26F5, 0x26F5),
	(0x26FA, 0x26FA),
	(0x26FD, 0x26FD),
	(0x2705, 0x2705),
	(0x270A, 0x270B),
	(0x2728, 0x2728),
	(0x274C, 0x274C),
	(0x274E, 0x274E),
	(0x2753, 0x2755),
	(0x2757, 0x2757),
	(0x2795, 0x2797),
	(0x27B0, 0x27B0),
	(0x27BF, 0x27BF),
	(0x2B1B, 0x2B1C),
	(0x2B50, 0x2B50),
	(0x2B55, 0x2B55),
	(0x1F000, 0x1FAFF),
]

variation : U32
variation = 0xFE0F

joiner : U32
joiner = 0x200D

is_flag_half : U32 -> Bool
is_flag_half = |p| p >= 0x1F1E6 and p <= 0x1F1FF

# The code points of the emoji at `at`, 0 when there is none.
emoji_len : List(U32), U64 -> U64
emoji_len = |points, at| {
	point = |i| points.get(i) ?? 0
	first = point(at)
	if is_flag_half(first) and is_flag_half(point(at + 1)) {
		2
	} else if point(at + 1) == variation or within(emoji, first) {
		var $end = at + 1
		# A variation selector, a keycap, a skin colour, or the tags of a flag.
		while point($end) == variation or point($end) == 0x20E3 or within([(0x1F3FB, 0x1F3FF), (0xE0020, 0xE007F)], point($end)) {
			$end = $end + 1
		}
		if (point($end) == joiner and $end + 1 < points.len()) $end + 1 - at + emoji_len(points, $end + 1).max(1) else $end - at
	} else {
		0
	}
}

# ------------------------------------------------------------ tests

expect Script.code_points("aé日😀") == [0x61, 0xE9, 0x65E5, 0x1F600] and Script.code_points("") == []

expect Script.str_of([0x61, 0xE9, 0x65E5, 0x1F600]) == "aé日😀"

expect Script.units("a日") == [{ text: "a", kind: Plain }, { text: "日", kind: Plain }] and Script.units("").is_empty()

# A plain emoji, a selector, a keycap, a skin colour, a flag and a family are one unit each.
expect ["⭐", "❤️", "1️⃣", "👍🏽", "🇫🇷", "👩‍👩‍👧"].all(|t| Script.units(t) == [{ text: t, kind: Emoji }])

expect Script.units("❤").map(|u| u.kind) == [Plain] and Script.units("🇫🇷🇩🇪⭐x").map(|u| u.kind) == [Emoji, Emoji, Emoji, Plain]

# A joiner at the end does not take a character that is not there.
expect Script.units("👩‍").len() == 2

expect ["", "Gold 12", "Ünïçø", "Ωμέγα", "Привет", "漢字かなカナ", "한국어", "👩‍👩‍👧 ❤️"].all(|t| !Script.is_shaped(t))

expect ["ذهب", "זהב", "सोना", "ทอง", "e\u(301)", "a\u(200D)b", "か\u(3099)"].all(|t| Script.is_shaped(t))

expect ["ذهب", "12 זהב", "+ ذهب gold"].all(|t| Script.is_right_to_left(t))

expect ["", "123", "gold ذهب", "सोना", "漢 ذ"].all(|t| !Script.is_right_to_left(t))
