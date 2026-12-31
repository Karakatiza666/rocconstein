## Linear light as the sRGB bytes of a pack. The curve is exact to a byte and uses only +, -, x
## and /, because `pow` can differ between machines.
Tone :: [].{

	## The sRGB byte that is nearest to a linear value.
	byte_of : F64 -> U32
	byte_of = |linear| {
		var $low = 0.U64
		var $high = 256.U64
		while $high - $low > 1 {
			middle = ($low + $high) // 2
			if linear >= (starts.get(middle) ?? 0) {
				$low = middle
			} else {
				$high = middle
			}
		}
		$low.to_u32_wrap()
	}

	## A colour with r in the low byte. Its alpha is not on the curve.
	colour_of : F64, F64, F64, F64 -> U32
	colour_of = |r, g, b, a| Tone.byte_of(r) + 256 * Tone.byte_of(g) + 65536 * Tone.byte_of(b) + 16777216 * Tone.part255(a)

	## The linear value of an sRGB byte.
	light_of : U32 -> F64
	light_of = |b| linear_of(b.to_f64() / 255)

	## A part of 1 as a byte.
	part255 : F64 -> U32
	part255 = |x| (x.max(0).min(1) * 255 + 0.5).to_u32_wrap()
}

# The least linear value of each byte.
starts : List(F64)
starts = List.repeat(0.F64, 256).map_with_index(|_, b| if (b == 0) -1000000000 else linear_of((b.to_f64() - 0.5) / 255))

# x ^ 2.4 is x^2 times the fifth root of x^2.
linear_of : F64 -> F64
linear_of = |c|
	if c <= 0.04045 {
		c / 12.92
	} else {
		x = (c + 0.055) / 1.055
		x * x * fifth_root(x * x, 1, 60)
	}

fifth_root : F64, F64, U64 -> F64
fifth_root = |v, guess, left|
	if left == 0 {
		guess
	} else {
		fourth = guess * guess * guess * guess
		fifth_root(v, guess - (guess * fourth - v) / (5 * fourth), left - 1)
	}

# Tests.

expect [0.F64, 1, 0.5, 0.2140411, 0.0021, -3, 7].map(Tone.byte_of) == [0, 255, 188, 127, 7, 0, 255]

expect Tone.colour_of(1, 0, 0.5, 0.5) == 0x80BC_00FF

# Every byte comes back from its own linear value.
expect List.repeat(0.U32, 256).map_with_index(|_, b| Tone.byte_of(linear_of(b.to_f64() / 255))) == List.repeat(0.U32, 256).map_with_index(|_, b| b.to_u32_wrap())
